#!/usr/bin/env bash
# Canonical local PostgreSQL for this harness: Postgres 18.7 running inside the
# proot workspace via a file-backed SysV IPC shim (this container returns ENOSYS
# for shmget/semget and cannot create /dev/shm). Durable locations only - never
# /tmp, which gets wiped between sessions.
#
#   status  : is the cluster ACCEPTING connections? (pg_isready - not merely a listening port)
#   init    : build shim + initdb cluster (idempotent)
#   ensure  : init if needed, start if down, wait for ACCEPTING (bounded), then create the scratch
#             role/db and name any provisioning failure  <- keepalive entry point
#   run     : run the postmaster in the foreground (use with a persistent background task)
#   stop    : stop the cluster
#   dsn     : print the standard scratch DSN
#   sql     : run SQL against the scratch database
#
# Two readiness states, and only the second one may gate SQL (CRITIC-TOOLS-GATE4 finding 1):
#   listening - the TCP socket takes a connect. Postgres opens this BEFORE recovery is finished.
#   accepting - pg_isready rc 0: the postmaster answers startup packets, so psql statements can run.
# On this host the gap is 2.7-15.9 s (Postgres's own log), and every statement made inside it is rejected
# with FATAL 57P03 "the database system is starting up". Provisioning on the first signal is provisioning
# that never happened, so `ensure` gates on ACCEPTING and never prints "PG UP" over a failed provision.
# ("listening is not the same as accepting" - tools/bootstrap-tdd.sh:454, tools/fixtures/db_existence.sh:22.)
#
# Standard scratch DSN: postgres://clinic@127.0.0.1:5433/clinic_test  (trust auth)
# Port 5432 belongs to the phone's Termux Postgres; test suites use 5433.

set -uo pipefail
ROOT=/workspace/.tools/sysvshm
PGDATA=/workspace/.local/pgdata
PGBIN=/usr/lib/postgresql/18/bin
PGPORT=5433
PGADMIN_ROLE=pgtest          # initdb superuser of this cluster (Postgres refuses uid 0)
PGSCRATCH_ROLE=clinic        # the harness scratch identity, same literals as the DSN below
PGSCRATCH_DB=clinic_test
# Bounded readiness (TOOLS-GATE4, CRITIC-TOOLS-GATE3 finding 1): readiness is POLLED, never guessed by a
# fixed sleep. Both knobs are env-overridable (stdlib-only) so the wait can be tested against dummy ports
# without touching the scratch cluster.
PG_READY_TIMEOUT_S="${PG_READY_TIMEOUT_S:-60}"   # whole seconds: ONE shared budget for both readiness polls
PG_READY_POLL_S="${PG_READY_POLL_S:-0.5}"        # seconds between probes (fractional allowed)
# The budget must END inside the gate's own per-attempt timeout (tools/check.sh WARM_TIMEOUT_S=90), otherwise
# `timeout 90` kills `ensure` before `ensure` can name its own failure (CRITIC-TOOLS-GATE4 finding 2, which
# also covered PG_READY_TIMEOUT_S=90 == WARM_TIMEOUT_S=90 and a PG_READY_POLL_S=10 sleep overshooting a 3 s
# bound). A knob above the cap is clamped AND the clamp is announced, never applied silently.
GATE_WARM_TIMEOUT_S="${GATE_WARM_TIMEOUT_S:-90}"   # mirrors tools/check.sh:91
PG_READY_HEADROOM_S="${PG_READY_HEADROOM_S:-10}"   # the budget has to finish this far inside the gate's kill
# Magnitude ceiling for the gate-mirror knobs (TOOLS-GATE4F): the cap is computed by subtraction, so both
# operands stay small. 999999 s is already ~11.6 days - anything larger is named-rejected, never silently
# wrapped by bash arithmetic. PG_READY_TIMEOUT_S itself is NOT ceiling-rejected: absurd values are
# announced-clamped to the cap by digits_exceed (see ready_budget).
PG_KNOB_MAX=999999
export LD_PRELOAD="$ROOT/shim.so"

port_alive() {
  python3 -c "import socket,sys
try:
    socket.create_connection(('127.0.0.1',$PGPORT),3).close()
except OSError:
    sys.exit(1)" 2>/dev/null
}

pg_accepting() {  # the strong predicate: pg_isready rc 0 == the postmaster ACCEPTS connections.
  # rc 1 (rejecting, e.g. FATAL 57P03 during recovery) and rc 2 (no response, e.g. a TCP listener that is
  # not Postgres at all) both mean NOT ready. pg_isready is installed here and is already the repo's own
  # liveness convention (tools/bootstrap-tdd.sh:454 and :471, tools/fixtures/db_existence.sh:22).
  pg_isready -q -t 2 -h 127.0.0.1 -p "$PGPORT" -U "$PGADMIN_ROLE" -d postgres >/dev/null 2>&1
}

ready_budget() {  # validate + clamp the two wait knobs (CRITIC-TOOLS-GATE4 findings 2 and 5, closed for
  # absurd magnitudes by TOOLS-GATE4F/CRITIC-TOOLS-GATE4R finding 2). Every bad knob is a NAMED failure,
  # not a bare `set -u` crash, and the wait budget is capped inside the gate's timeout. No clamp comparison
  # performs an integer conversion a huge knob could overflow: clamping uses digits_exceed.
  is_whole_number "$PG_READY_TIMEOUT_S" || fail "PG_READY_TIMEOUT_S='$PG_READY_TIMEOUT_S' is not a whole number of seconds"
  is_whole_number "$GATE_WARM_TIMEOUT_S" || fail "GATE_WARM_TIMEOUT_S='$GATE_WARM_TIMEOUT_S' is not a whole number of seconds"
  is_whole_number "$PG_READY_HEADROOM_S" || fail "PG_READY_HEADROOM_S='$PG_READY_HEADROOM_S' is not a whole number of seconds"
  is_positive_number "$PG_READY_POLL_S" || fail "PG_READY_POLL_S='$PG_READY_POLL_S' is not a positive number of seconds (0 would spin)"
  digits_exceed "$GATE_WARM_TIMEOUT_S" "$PG_KNOB_MAX" && fail "GATE_WARM_TIMEOUT_S='$GATE_WARM_TIMEOUT_S' is above ${PG_KNOB_MAX}s: no plausible gate timeout, and the readiness cap could not be computed safely"
  digits_exceed "$PG_READY_HEADROOM_S" "$PG_KNOB_MAX" && fail "PG_READY_HEADROOM_S='$PG_READY_HEADROOM_S' is above ${PG_KNOB_MAX}s: no plausible headroom, and the readiness cap could not be computed safely"
  local cap=$(( GATE_WARM_TIMEOUT_S - PG_READY_HEADROOM_S ))
  [ "$cap" -ge 1 ] || fail "the readiness cap is ${cap}s: GATE_WARM_TIMEOUT_S=$GATE_WARM_TIMEOUT_S minus PG_READY_HEADROOM_S=$PG_READY_HEADROOM_S must leave at least 1s"
  if digits_exceed "$PG_READY_TIMEOUT_S" "$cap"; then  # overflow-safe: announced clamp of ANY value above
    echo "PG NOTE: PG_READY_TIMEOUT_S=$PG_READY_TIMEOUT_S clamped to ${cap}s (gate warm timeout ${GATE_WARM_TIMEOUT_S}s minus ${PG_READY_HEADROOM_S}s headroom)"
    PG_READY_TIMEOUT_S="$cap"                           # the cap, whether 300 or 10^24 - no integer test
  fi
  PG_READY_POLL_WHOLE="${PG_READY_POLL_S%%.*}"   # integer part, for the sleep clamp below
  if digits_exceed "$PG_READY_POLL_WHOLE" "$cap"; then
    echo "PG NOTE: PG_READY_POLL_S=$PG_READY_POLL_S clamped to ${cap}s (a poll interval above the readiness cap would break the sleep clamp's whole-part comparison the same way)"
    PG_READY_POLL_S="$cap"
    PG_READY_POLL_WHOLE="$cap"
  fi
  READY_DEADLINE=$(( SECONDS + PG_READY_TIMEOUT_S ))  # safe: PG_READY_TIMEOUT_S <= cap <= PG_KNOB_MAX here
}

poll_sleep() {  # the clamp: sleep min(PG_READY_POLL_S, time left), never past READY_DEADLINE.
  # Returns 1 when the budget is spent, so a bound of 3 s can no longer overshoot to 4 s (finding 2).
  # A fractional interval needs no float arithmetic here: if its whole-second part is already >= the time
  # left, sleeping the time left is the smaller wait; otherwise the interval cannot overshoot.
  local nap=$(( READY_DEADLINE - SECONDS ))
  [ "$nap" -le 0 ] && return 1
  if [ "$PG_READY_POLL_WHOLE" -ge "$nap" ]; then sleep "$nap"; else sleep "$PG_READY_POLL_S"; fi
  return 0
}

wait_port_alive() {  # stage 1 of the bounded wait: the listen socket answers. Shares READY_DEADLINE with stage 2.
  while ! port_alive; do poll_sleep || return 1; done
  return 0
}

wait_pg_accepting() {  # stage 2: the postmaster answers startup packets, so the provisioning SQL can run.
  while ! pg_accepting; do poll_sleep || return 1; done
  return 0
}

is_whole_number() {  # one arg: 0 when the value is digits only.
  case "$1" in ''|*[!0-9]*) return 1 ;; esac
  return 0
}

is_positive_number() {  # one arg: 0 when the value is a positive decimal number (integer or fractional, > 0).
  local v="$1"
  case "$v" in ''|*[!0-9.]*) return 1 ;; esac
  case "$v" in
    *.*) case "${v%%.*}" in ''|*[!0-9]*) return 1 ;; esac
         case "${v#*.}"  in ''|*[!0-9]*) return 1 ;; esac ;;
  esac
  case "${v%%.*}" in *[1-9]*) return 0 ;; esac  # integer part >= 1, decided from digits only: a knob
                                                # like 10^24 must never reach a numeric test here either
  case "$v" in *[1-9]*) return 0 ;; esac        # 0.xxx counts only if it actually carries a non-zero digit
  return 1
}

# Digits-only comparator (TOOLS-GATE4F, CRITIC-TOOLS-GATE4R finding 2): 0 when value > ceiling.
# Decided by digit count and, at equal digit counts, plain string order - the value is NEVER converted
# to an integer. `[ 999999999999999999999999 -gt 80 ]` errors ("integer expression expected"), the clamp
# branch is skipped, and bash 5.2 then SILENTLY WRAPS the huge literal in $(( ... ))
# (999999999999999999999999 -> 2003764205206896639): an effectively infinite READY_DEADLINE bounded only
# by the gate's external timeout. No integer comparison ever sees a knob that could overflow.
digits_exceed() {  # two digit-strings: 0 when $1 > $2, without numeric conversion
  local v="$1" n="$2"
  while [ -n "$v" ] && [ "${v#0}" != "$v" ]; do v="${v#0}"; done
  while [ -n "$n" ] && [ "${n#0}" != "$n" ]; do n="${n#0}"; done
  [ -z "$v" ] && v=0
  [ -z "$n" ] && n=0
  [ "${#v}" -gt "${#n}" ] && return 0
  [ "${#v}" -lt "${#n}" ] && return 1
  [ "$v" \> "$n" ] && return 0
  return 1
}

fail() {  # one arg: the reason. Every failure of this script is named the same way, on stdout, exit 1.
  echo "PG FAILED: $*"
  exit 1
}

build_shim() {
  [ -f "$ROOT/shim.so" ] || gcc -shared -fPIC -O2 -o "$ROOT/shim.so" "$ROOT/shim.c"
}

init_cluster() {
  [ -f "$PGDATA/PG_VERSION" ] && return 0
  id pgtest >/dev/null 2>&1 || useradd -m -s /bin/bash pgtest
  mkdir -p "$PGDATA" && chown -R pgtest:pgtest "$PGDATA" && chmod 700 "$PGDATA"
  runuser -u pgtest -- "$PGBIN/initdb" -D "$PGDATA" -U pgtest --auth=trust --no-locale >/dev/null
}

admin_sql() {  # one arg: exactly ONE statement, in its own psql call. The rc is reported, never discarded.
  local sql="$1" out rc
  out="$(runuser -u "$PGADMIN_ROLE" -- "$PGBIN/psql" -h 127.0.0.1 -p "$PGPORT" -d postgres -q -c "$sql" 2>&1)"
  rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "  provision statement failed (psql rc=$rc): $sql"
    printf '%s\n' "$out" | sed 's/^/    psql| /'
  fi
  return "$rc"
}

pg_object_exists() {  # one arg: a -tAc guard query. 0 when the object is already there.
  runuser -u "$PGADMIN_ROLE" -- "$PGBIN/psql" -h 127.0.0.1 -p "$PGPORT" -d postgres -tAc "$1" 2>/dev/null | grep -q 1
}

ensure_role() {
  pg_object_exists "SELECT 1 FROM pg_roles WHERE rolname='$PGSCRATCH_ROLE'" && return 0
  admin_sql "CREATE ROLE $PGSCRATCH_ROLE LOGIN;"
}

ensure_database() {
  pg_object_exists "SELECT 1 FROM pg_database WHERE datname='$PGSCRATCH_DB'" && return 0
  admin_sql "CREATE DATABASE $PGSCRATCH_DB OWNER $PGSCRATCH_ROLE;"
}

ensure_db() {  # provision the scratch identity. Any statement that fails fails the function (gate 4):
  # a rejected CREATE is NOT benign idempotency, it is provisioning that did not happen.
  ensure_role || return 1
  ensure_database || return 1
}

start_detached() {
  nohup setsid runuser -u pgtest -- "$PGBIN/postgres" -D "$PGDATA" -p "$PGPORT" \
    -c listen_addresses=127.0.0.1 -c dynamic_shared_memory_type=sysv \
    -c max_wal_senders=0 -c max_parallel_workers=0 -c shared_buffers=32MB \
    >> "$PGDATA/pg.log" 2>&1 &
  # No fixed sleep here (TOOLS-GATE4): launching is this function's only job. Readiness is polled with one
  # stated bound by wait_port_alive then wait_pg_accepting in the ensure path.
}

case "${1:-status}" in
  status)
    # Accepting, not merely listening: a port that answers while the postmaster is still in recovery is
    # NOT usable, and check.sh's warm stage confirms readiness with this line.
    if pg_accepting; then
      echo "PG UP 127.0.0.1:$PGPORT"
    elif port_alive; then
      echo "PG STARTING 127.0.0.1:$PGPORT (listen socket open, pg_isready: not accepting connections)"
    else
      echo "PG DOWN 127.0.0.1:$PGPORT"
    fi ;;
  init)
    build_shim && init_cluster && echo "INIT OK ($PGDATA)" ;;
  ensure)
    # TOOLS-GATE4R (CRITIC-TOOLS-GATE4 finding 1): the wait is TWO stages on ONE bounded budget, and the
    # provisioning SQL runs only after stage 2 - pg_isready accepting - because statements issued in the
    # listening-but-not-accepting gap are all rejected with FATAL 57P03 and provisioning would silently
    # not happen. ensure_db's rc is acted on: no "PG UP" over a failed provision.
    ready_budget
    build_shim && init_cluster || fail "cannot build the SysV shim or initialise $PGDATA (see $PGDATA/pg.log)"
    if ! pg_accepting; then                 # already accepting = ONE probe, no sleep, no second postmaster
      port_alive || start_detached
      wait_port_alive   || fail "127.0.0.1:$PGPORT never opened its listen socket within ${PG_READY_TIMEOUT_S}s (see $PGDATA/pg.log)"
      wait_pg_accepting || fail "127.0.0.1:$PGPORT listens but pg_isready never reported accepting connections within ${PG_READY_TIMEOUT_S}s: the cluster is not usable for SQL (see $PGDATA/pg.log)"
    fi
    ensure_db || fail "127.0.0.1:$PGPORT is accepting but role '$PGSCRATCH_ROLE' / database '$PGSCRATCH_DB' provisioning FAILED above - scratch identity not created (see $PGDATA/pg.log)"
    echo "PG UP 127.0.0.1:$PGPORT" ;;
  run)
    build_shim && init_cluster
    exec runuser -u pgtest -- "$PGBIN/postgres" -D "$PGDATA" -p "$PGPORT" \
      -c listen_addresses=127.0.0.1 -c dynamic_shared_memory_type=sysv \
      -c max_wal_senders=0 -c max_parallel_workers=0 -c shared_buffers=32MB ;;
  stop)
    runuser -u pgtest -- "$PGBIN/pg_ctl" -D "$PGDATA" stop -m fast ;;
  dsn)
    echo "postgres://${PGSCRATCH_ROLE}@127.0.0.1:${PGPORT}/${PGSCRATCH_DB}" ;;
  sql)
    shift; runuser -u "$PGADMIN_ROLE" -- "$PGBIN/psql" -h 127.0.0.1 -p "$PGPORT" -d "$PGSCRATCH_DB" -c "$*" ;;
  *)
    echo "usage: pg-local.sh {status|init|ensure|run|stop|dsn|sql}" ; exit 2 ;;
esac
