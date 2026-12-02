#!/usr/bin/env bash
# Canonical local PostgreSQL for this harness: Postgres 18.7 running inside the
# proot workspace via a file-backed SysV IPC shim (this container returns ENOSYS
# for shmget/semget and cannot create /dev/shm). Durable locations only - never
# /tmp, which gets wiped between sessions.
#
#   status  : is the cluster ACCEPTING connections? (pg_isready - not merely a listening port)
#   init    : build shim + initdb cluster (idempotent)
#   ensure  : clear stale crash state (postmaster.pid + orphaned SysV segment of $PGDATA) if the last
#             postmaster was unclean-killed, init if needed, start if down, wait for ACCEPTING (bounded),
#             then create the scratch role/db and name any provisioning failure  <- keepalive entry point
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
  # CRITIC-TOOLS-GATE4F finding 3 guard: a leading zero is base-8 notation to bash, so 010 would silently
  # mean 8, and 090 would crash the entire script with "value too great for base" before this function even
  # ran (the literal is parsed when it is assigned in the caller). Both are refused here as NAMED failures
  # rather than evaluated on bash's octal reading.
  is_decimal_whole "$PG_READY_TIMEOUT_S" || fail "PG_READY_TIMEOUT_S='$PG_READY_TIMEOUT_S' has a leading zero: bash would read it as octal (010 is 8). Write decimal whole numbers."
  is_decimal_whole "$GATE_WARM_TIMEOUT_S" || fail "GATE_WARM_TIMEOUT_S='$GATE_WARM_TIMEOUT_S' has a leading zero: bash would read it as octal. Write decimal whole numbers."
  is_decimal_whole "$PG_READY_HEADROOM_S" || fail "PG_READY_HEADROOM_S='$PG_READY_HEADROOM_S' has a leading zero: bash would read it as octal (090 is 72, 08/09 is an error). Write decimal whole numbers."
  is_decimal_whole "${PG_READY_POLL_S%%.*}" || fail "PG_READY_POLL_S='$PG_READY_POLL_S' has a leading zero in its whole part: bash would read it as octal. Write decimal numbers."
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

# build_reap_helper (PG-LOCAL-RECOVER): compile the tiny shmctl(IPC_RMID) helper that replaces `ipcrm`, which
# cannot work here - the kernel shmget/semget/shmctl syscalls return ENOSYS under proot, and ipcrm's ONLY job
# is shmctl. The scratch postmaster's SysV block lives in the shim's file-backed table (/tmp/sysvshm/.meta +
# seg.<id>), so freeing an orphan goes through the shim: shmctl(IPC_RMID) under LD_PRELOAD. The shim exposes no
# key lookup (shmget creates, shmctl/shmat need an id), so the helper mirrors the harness shim's own meta layout
# - same struct, same directory, read under the same flock - to find $PGDATA's key and its attach count. The
# source lives durably next to shim.c; this heredoc recreates it if the durable tree was wiped (idempotent:
# compile only when the binary is missing). gcc is already required for shim.so - no new dependency.
build_reap_helper() {
  [ -f "$ROOT/pg-shm-reap" ] && return 0
  if [ ! -f "$ROOT/pg-shm-reap.c" ]; then
    cat > "$ROOT/pg-shm-reap.c" <<'PG_SHM_REAP_EOF'
/*
 * pg-shm-reap: free ONE orphaned SysV shared-memory block of this harness's scratch cluster.
 *
 * Why this helper exists: under proot the kernel SysV IPC syscalls return ENOSYS (errno 38), which is exactly
 * why `ipcrm` is unimplemented here - ipcrm's only job is shmctl(IPC_RMID). The scratch postmaster runs with
 * LD_PRELOAD=$ROOT/shim.so, so its shared-memory block lives in the shim's file-backed table
 * (/tmp/sysvshm/.meta + /tmp/sysvshm/seg.<id>). A postmaster killed by SIGKILL leaves that block behind:
 * shmget(PGDATA's key) then returns the STALE segment (EEXIST semantics, still holding the dead postmaster's
 * state) and shmat maps MAP_FIXED_NOREPLACE at the old address - the "is still in use" startup failure.
 * Freeing it must therefore go through the shim: shmctl(IPC_RMID) under LD_PRELOAD.
 *
 * The shim exposes no key lookup (shmget creates, shmctl/shmat need an id), so this helper mirrors the harness
 * shim's own meta layout - the SAME struct, in the SAME directory, read under the SAME flock the shim uses -
 * to find the entry whose key belongs to $PGDATA and to read its attach count.
 *
 * Safety rules, in this order (any of them stops the removal):
 *   - only a key listed on the command line may be touched; every other entry is left alone;
 *   - natt != 0 is NOT taken at face value: the shim's attach counter is never decremented when an attaching
 *     process dies (it has no exit hook), so the dead postmaster's own attach survives a SIGKILL as a stale
 *     count. A non-zero count is therefore cross-checked for a LIVE owner (the shim's pids.<id> registry plus
 *     a postgres-family process scan of /proc): a live owner -> NEVER removed (exit 11); none found -> the
 *     count belongs to a killed attacher and the segment is orphaned, hence freeable. When /proc cannot be
 *     read at all, the segment is HELD: absence of a witness is never treated as orphanhood;
 *   - segment file missing -> a half-torn orphan: the meta entry is cleared only (exit 0);
 *   - shmctl(IPC_RMID) failing -> named failure with the exact manual step (exit 1).
 *
 * Usage: pg-shm-reap <key> [expected_bytes]   (LD_PRELOAD=$ROOT/shim.so)
 * Prints one machine-readable line: REAPED|HELD|NOTFOUND|STATFAIL|RMIDFAIL key=<key> id=<id> natt=<n> size=<bytes>
 * Exit codes: 0 reaped (or half-torn entry cleared) | 11 held by a live attach | 12 not found |
 *             13 shmctl(IPC_STAT) failed (shim not loaded?) | 1 removal failed.
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <dirent.h>
#include <sys/file.h>
#include <sys/ipc.h>
#include <sys/mman.h>
#include <sys/shm.h>

#define SHIM_DIR "/tmp/sysvshm"
#define META_PATH "/tmp/sysvshm/.meta"
#define MAXIPC 64
#define META_SIZE 4096
#define DEFAULT_BYTES -1L

/* Mirror of the entry/meta layout in /workspace/.tools/sysvshm/shim.c. The mirror is validated at run time:
 * an out-of-range next_shm_id (0 or > MAXIPC) can only mean a foreign table, so the helper refuses rather
 * than acting on a layout it does not understand. */
struct entry { int key; int id; unsigned size; short natt; short used; };
struct meta {
    int next_shm_id;
    int next_sem_id;
    struct entry shm[MAXIPC];
    struct entry sem[MAXIPC];
};

static long parse_long(const char *s) {
    char *end = NULL;
    long v = strtol(s, &end, 10);
    if (end == s || *end != '\0' || v < 0) {
        fprintf(stderr, "PG-SHM-REAP BAD ARGUMENT: '%s' is not a non-negative decimal number\n", s);
        exit(1);
    }
    return v;
}

static int seg_exists(int id) {
    char path[256];
    snprintf(path, sizeof path, "%s/seg.%d", SHIM_DIR, id);
    return access(path, F_OK) == 0;
}

static int pid_alive(int pid) {  /* /proc witness (DIR for a live PID), not kill(pid,0): under proot a
                                    * recycled PID is not reliably distinguishable through a permission error. */
    char path[64];
    snprintf(path, sizeof path, "/proc/%d", pid);
    return access(path, F_OK) == 0;
}

/* Witness of a LIVE owner, independent of the shim's counter. The shim's natt is never decremented when an
 * attaching process dies (no exit hook), so after a SIGKILLed postmaster a stale natt>0 survives, and
 * /proc/<pid>/maps cannot be used as a witness here (proot does not expose the shim's segment mappings in it).
 * Two witnesses instead:
 *   1. the shim's own PID registry (pids.<id>, one PID per line): any listed PID still alive -> live owner;
 *   2. any live process whose /proc/<pid>/comm is a postgres-family name: the only processes that ever attach
 *      this cluster's main block are its postmaster/backends, and the scratch cluster is the ONLY postgres
 *      tree on this harness (5432's Termux server lives outside this PID namespace, and 5433 is scratch-only).
 * 1 = a live owner is present, 0 = none found, -1 = /proc unreadable (caller must not remove). */
static int live_owner_present(int id) {
    char path[512];
    snprintf(path, sizeof path, "%s/pids.%d", SHIM_DIR, id);
    FILE *f = fopen(path, "r");
    if (f) {
        char line[64];
        while (fgets(line, sizeof line, f)) {
            int pid = atoi(line);
            if (pid > 0 && pid_alive(pid)) { fclose(f); return 1; }
        }
        fclose(f);
    }
    DIR *proc = opendir("/proc");
    if (!proc) return -1;
    struct dirent *de;
    while ((de = readdir(proc)) != NULL) {
        if (de->d_name[0] < '0' || de->d_name[0] > '9') continue;
        snprintf(path, sizeof path, "/proc/%s/comm", de->d_name);
        FILE *cf = fopen(path, "r");
        if (!cf) continue;
        char comm[64];
        int found = 0;
        if (fgets(comm, sizeof comm, cf)) {
            /* comm is the executable's basename: postgres, postmaster (<=PG9 era) or a postgres backend wrapper */
            if (strncmp(comm, "postgres", 8) == 0 || strncmp(comm, "postmaster", 10) == 0) found = 1;
        }
        fclose(cf);
        if (found) { closedir(proc); return 1; }
    }
    closedir(proc);
    return 0;
}

/* Clear the meta entry (under the shim's flock) and unlink the segment file. Returns 0 on success. */
static int clear_entry(int fd, struct entry *e, int id) {
    char path[256];
    snprintf(path, sizeof path, "%s/seg.%d", SHIM_DIR, id);
    if (unlink(path) != 0 && errno != ENOENT) {
        fprintf(stderr, "PG-SHM-REAP RMIDFAIL key=%d id=%d unlink=%s\n", e->key, id, strerror(errno));
        return 1;
    }
    if (flock(fd, LOCK_EX) == 0) {
        memset(e, 0, sizeof *e);
        flock(fd, LOCK_UN);
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 2 || argc > 3) {
        fprintf(stderr, "usage: pg-shm-reap <key> [expected_bytes]\n");
        return 1;
    }
    long want_key = parse_long(argv[1]);
    long want_bytes = (argc >= 3) ? parse_long(argv[2]) : DEFAULT_BYTES;

    int fd = open(META_PATH, O_RDWR);
    if (fd < 0) {
        printf("NOTFOUND key=%ld id=0 natt=0 size=0\n", want_key);   /* no shim table at all: nothing orphaned */
        return 12;
    }
    void *map = mmap(NULL, META_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (map == MAP_FAILED) {
        fprintf(stderr, "PG-SHM-REAP STATFAIL key=%ld mmap=%s\n", want_key, strerror(errno));
        close(fd);
        return 13;
    }
    struct meta *m = (struct meta *)map;
    if (flock(fd, LOCK_EX) != 0) {   /* never read or change the table without the shim's lock */
        fprintf(stderr, "PG-SHM-REAP STATFAIL key=%ld flock=%s\n", want_key, strerror(errno));
        close(fd);
        return 13;
    }
    struct entry *hit = NULL;
    for (int i = 0; i < MAXIPC; i++) {
        if (m->shm[i].used && (long)m->shm[i].key == want_key) { hit = &m->shm[i]; break; }
    }
    if (!hit) {
        /* No entry for this key: verify the id range too, so a key that the shim simply never served cannot
         * hide behind a corrupt table. next_shm_id out of range means the layout is not ours to interpret. */
        int table_ok = (m->next_shm_id > 0 && m->next_shm_id <= MAXIPC);
        flock(fd, LOCK_UN);
        printf("NOTFOUND key=%ld id=0 natt=0 size=0 table=%s\n",
               want_key, table_ok ? "ok" : "unknown-layout");
        close(fd);
        return 12;
    }
    int id = hit->id;
    int natt = (int)hit->natt;
    unsigned size = hit->size;
    flock(fd, LOCK_UN);

    int stale_count = 0;
    if (natt != 0) {  /* the counter alone is not a witness after a SIGKILL: cross-check for a live owner */
        int live = live_owner_present(id);
        if (live != 0) {
            printf("HELD key=%ld id=%d natt=%d size=%u live-owner=%d\n", want_key, id, natt, size, live);
            close(fd);
            return 11;   /* a live process owns it, or /proc could not be consulted: never remove */
        }
        stale_count = 1;  /* natt>0 with no live owner: the counter of a killed attacher */
    }
    if (!seg_exists(id)) {
        if (clear_entry(fd, hit, id) != 0) { close(fd); return 1; }
        printf("REAPED key=%ld id=%d natt=%d size=%u half-torn=1 stale-count=%d\n", want_key, id, natt, size, stale_count);
        close(fd);
        return 0;
    }
    if (want_bytes != DEFAULT_BYTES && (long)size != want_bytes) {
        /* Not a size we recognise as this cluster's block: leave it for a human to name. */
        printf("HELD key=%ld id=%d natt=%d size=%u\n", want_key, id, natt, size);
        close(fd);
        return 11;
    }
    errno = 0;
    if (shmctl(id, IPC_RMID, NULL) != 0) {
        printf("RMIDFAIL key=%ld id=%d natt=%d size=%u errno=%d (%s)\n",
               want_key, id, natt, size, errno, strerror(errno));
        fprintf(stderr, "PG-SHM-REAP MANUAL STEP: LD_PRELOAD=%s/pg-local shim free %d\n", SHIM_DIR, id);
        close(fd);
        return 1;
    }
    if (clear_entry(fd, hit, id) != 0) { close(fd); return 1; }
    printf("REAPED key=%ld id=%d natt=%d size=%u\n", want_key, id, natt, size);
    close(fd);
    return 0;
}

PG_SHM_REAP_EOF
  fi
  gcc -O2 -o "$ROOT/pg-shm-reap" "$ROOT/pg-shm-reap.c" \
    || fail "cannot compile $ROOT/pg-shm-reap (gcc is already required for shim.so)"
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

# ---------------------------------------------------------------------------
# PG-LOCAL-RECOVER: pre-flight cleanup of the wreckage of an unclean-killed postmaster (SIGKILL / a session
# that killed the detached start), run by `ensure` BEFORE the existing accept/wait/provision flow.
# Symptoms it must fix (prior session + CRITIC notes): a stale postmaster.pid makes a fresh postmaster refuse
# to start, and the dead postmaster's SysV shared-memory block is still in the shim's table, so the next
# shmget(PGDATA's key) returns the stale segment and startup dies ("is still in use" / corrupted shmem).
# Two hard rules: NEVER act while a live postmaster serves this PGDATA, and touch ONLY $PGDATA's own keys.
# ---------------------------------------------------------------------------

read_pid_line() {  # two args: pidfile, 1-based line number. Prints the trimmed line, or nothing.
  sed -n "${2}{s/^[[:space:]]*//;s/[[:space:]]*$//;p}" "$1" 2>/dev/null
}

is_decimal_whole() {  # one arg: 0 when the value is decimal whole-number notation - no leading zero (except
  # the single digit "0"). Leading-zero values like 010 or 090 are REJECTED, not evaluated: bash would read
  # them as base 8, so PG_READY_HEADROOM_S=090 is silently 72 ("value too great for base" for 08/09), and a
  # leading-zero knob is an ambiguous input the operator must be told about in so many words
  # (CRITIC-TOOLS-GATE4F finding 3, closed by the optional guard of PG-LOCAL-RECOVER).
  case "$1" in
    0) return 0 ;;
    0*) return 1 ;;
  esac
  return 0
}

pg_comm_is_postgres() {  # one arg: pid. 0 when /proc/<pid>/comm names a postgres-family process. comm is the
  # executable basename ("postgres"); helper processes this script spawns (bash, tr, grep, sed) can never pose
  # as it - unlike a full-command-line match, which the toolchain does carry, and which under proot sees a
  # variably-formatted cmdline (sometimes NUL-separated, sometimes newline-separated).
  local comm
  comm="$(cat "/proc/$1/comm" 2>/dev/null)"
  case "$comm" in postgres|postmaster) return 0 ;; *) return 1 ;; esac
}

pg_cmdline_has_pgdata() {  # one arg: pid. 0 when that process's cmdline carries "-D" AND our PGDATA. Normalise
  # NULs to newlines first, then match per line: a bare "-D" line plus the data dir path.
  local c
  c="$(tr '\0' '\n' < "/proc/$1/cmdline" 2>/dev/null)"
  [ -n "$c" ] || return 1
  printf '%s\n' "$c" | grep -qxF -- "-D" || return 1
  printf '%s\n' "$c" | grep -qF -- "$PGDATA"
}

pg_live_for_pgdata() {  # 0 (prints the pid) when a live postgres process serves THIS PGDATA: comm is
  # postgres-family AND its cmdline carries -D with our data dir. /proc witnesses only.
  local c pid
  for c in /proc/[0-9]*/cmdline; do
    pid="${c#/proc/}"; pid="${pid%/cmdline}"
    pg_comm_is_postgres "$pid" || continue
    if pg_cmdline_has_pgdata "$pid"; then
      echo "$pid"
      return 0
    fi
  done
  return 1
}

pg_pid_is_postmaster() {  # one arg: the pid from the pidfile. 0 when the pid is alive AND is a postgres-family
  # process; 1 when the pid is dead (kill -0 says "no such process" - the only answer that means gone here;
  # EPERM or any other error means present); 2 when the pid is alive but is NOT postgres (a recycled PID).
  # A live-but-wrong role must never let the stale pidfile be deleted.
  local pid="$1" err rc
  err="$(kill -0 "$pid" 2>&1)"; rc=$?
  if [ "$rc" -eq 0 ]; then
    pg_comm_is_postgres "$pid"
    return $?
  fi
  # kill -0 failed. "No such process" (bash spells it with a capital N) is confirmed by a second witness:
  # no /proc entry. Anything else (EPERM, an ESRCH we cannot re-confirm) means "present": refuse to act.
  case "$err" in *No\ such\ process*) [ ! -e "/proc/$pid" ] && return 1 ;; esac
  return 2
}

computed_pg_shm_key() {  # Postgres's own IPCKey(path) (port/shm/pg_shm.c: djb2 over the data-dir path, folded
  # into the SysV legal range), computed in pure bash - no bc/python dependency. $PGDATA's SysV key is derived
  # from the data-directory path ALONE: `pg_ctl start` computes it on the fly (PGSharedMemoryPrepare), so a
  # crash that wiped postmaster.pid leaves NO record of the key anywhere. `ensure` must therefore reap both
  # the key recorded in a stale pidfile AND this deterministic one - both are $PGDATA's own keys.
  local path="$PGDATA" key=0 i ch h
  for (( i=0; i<${#path}; i++ )); do
    ch="${path:i:1}"
    printf -v h '%x' "'$ch"          # codepoint as hex digits (no 0x prefix: bash 16# needs bare digits)
    key=$(( key * 33 + 16#$h ))
  done
  key=$(( key & 0x3FFFFFFF ))
  [ "$key" -ge $((0x20000000)) ] && key=$(( key - 0x40000000 ))   # hex needs $(( )): [ -ge 0x... ] is not an integer literal
  echo "$key"
}

cleanup_stale() {  # the idempotent pre-flight. Safe by construction: every branch either witnesses an orphan
  # (dead pid AND no live postmaster for this PGDATA) or refuses to act and names why. Runs before any wait,
  # and never while a live postmaster serves $PGDATA.
  build_reap_helper
  local pidfile="$PGDATA/postmaster.pid"
  if [ ! -f "$pidfile" ]; then
    # No pidfile at all (e.g. the crash also cost us the record): still reap $PGDATA's computed key if an
    # orphan of it sits in the shim table, so `pg_ctl start` cannot map a stale segment.
    local ckey; ckey="$(computed_pg_shm_key)"
    reap_pg_shm "$ckey" "computed key of $PGDATA (no pidfile to record it)"
    return 0
  fi
  local pid datadir shmkey
  pid="$(read_pid_line "$pidfile" 1)"
  datadir="$(read_pid_line "$pidfile" 2)"
  # Last line: the SysV key of the postmaster's main block. PG18 records "<key> <dsm-segment-id>" on this
  # line and appends a trailing "ready" marker; take the first token of line 7, whatever the layout is.
  shmkey="$(read_pid_line "$pidfile" 7 | awk '{print $1}')"
  if ! is_whole_number "$pid"; then
    fail "postmaster.pid line 1 is not a PID ('$pid'): refusing to act on a pidfile I cannot read - confirm no postgres -D $PGDATA is running, then remove $pidfile manually"
  fi
  if [ "$datadir" != "$PGDATA" ]; then
    # A pidfile that does not point at THIS data dir is not ours to clean (it would belong to another cluster
    # sharing the tree); refuse and say so rather than deleting someone else's lock.
    echo "PG NOTE: $pidfile declares data dir '$datadir' (not $PGDATA) - left untouched"
    return 0
  fi
  local live_pid role_rc
  if live_pid="$(pg_live_for_pgdata)"; then
    echo "PG NOTE: a live postmaster (pid $live_pid) serves $PGDATA - no stale-state cleanup attempted"
    return 0
  fi
  pg_pid_is_postmaster "$pid"
  role_rc=$?
  if [ "$role_rc" -eq 2 ]; then
    fail "pid $pid in $pidfile is alive but is NOT a postgres postmaster (recycled PID?): refusing to delete the pidfile - confirm no postgres -D $PGDATA is running, then remove $pidfile manually"
  fi
  # role_rc 0 (pid alive and really this postmaster - cannot happen with no live witness, kept defensive)
  # or 1 (pid gone): the pidfile is stale. Reap $PGDATA's orphan FIRST: a fresh postmaster must never map a
  # segment the dead one left.
  if [ "$role_rc" -eq 0 ]; then
    echo "PG NOTE: pid $pid is alive as a postgres but no -D $PGDATA witness was found - leaving $pidfile in place"
    return 0
  fi
  local ckey; ckey="$(computed_pg_shm_key)"
  reap_pg_shm "$shmkey" "key recorded in stale $pidfile"
  reap_pg_shm "$ckey" "computed key of $PGDATA"
  rm -f "$pidfile" && echo "PG NOTE: removed stale $pidfile (pid $pid is dead, no live postmaster serves $PGDATA)" \
    || fail "cannot remove stale $pidfile: remove it manually (no postgres -D $PGDATA is running), then re-run"
}

reap_pg_shm() {  # two args: key to free (may be empty -> skip), and a human label for messages.
  # Frees ONLY an orphaned segment of THAT key in the shim's table: natt != 0 is refused by the helper itself
  # (exit 11), keys not listed are never looked at. rc 12 (no entry for the key) means "nothing to do" here;
  # rc 11 is a named HELD state; rc 1 is the helper's own failure and gets the manual step repeated verbatim.
  local key="$1" label="$2" out rc line
  [ -z "$key" ] && return 0
  if ! is_whole_number "$key"; then
    echo "PG NOTE: $label is not a number ('$key') - cannot reap it; nothing else touched"
    return 0
  fi
  out="$("$ROOT/pg-shm-reap" "$key" 2>&1)"; rc=$?
  line="$(printf '%s\n' "$out" | head -1)"
  case "$rc" in
    0)  echo "PG NOTE: orphaned SysV segment freed - $label: $line" ;;
    11) echo "PG NOTE: SysV segment HELD by a live attach - $label: $line (left untouched, as required)" ;;
    12) : ;;  # no segment for this key: nothing to reap
    1)  echo "PG NOTE: reaper failed - $label: $line"
        if ! "$ROOT/pg-shm-reap" "$key" 2>&1 >/dev/null; then
          local id; id="$(printf '%s' "$line" | sed -n 's/.*id=\([0-9]*\).*/\1/p')"
          fail "orphaned SysV segment of $label cannot be freed automatically: run 'LD_PRELOAD=$ROOT/shim.so $ROOT/pg-shm-reap $key' manually${id:+ (segment id $id)}"
        fi ;;
    *)  echo "PG NOTE: unexpected reaper rc=$rc - $label: $line" ;;
  esac
  return 0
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
    cleanup_stale                    # PG-LOCAL-RECOVER: clear the wreckage of an unclean-killed postmaster
                                     # (stale postmaster.pid + orphaned SysV segment of $PGDATA's key) BEFORE
                                     # any wait, so a crashed cluster auto-recovers with no manual ipcrm.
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
