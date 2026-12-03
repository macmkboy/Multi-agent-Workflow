#!/usr/bin/env bash
# Canonical local PostgreSQL for this harness: Postgres 18.7 running inside the
# proot workspace via a file-backed SysV IPC shim (this container returns ENOSYS
# for shmget/semget and cannot create /dev/shm). Durable locations only - never
# /tmp, which gets wiped between sessions.
#
#   status  : is the cluster ACCEPTING connections? (pg_isready - not merely a listening port)
#   init    : build shim + initdb cluster (idempotent)
#   ensure  : clear stale crash state (postmaster.pid + $PGDATA's orphaned SysV segment, and ONLY after proving
#             that no live postmaster serves $PGDATA - the shim's natt is never evidence, see the reaper below),
#             then DRAIN every other orphan entry, but only when NO postgres-family process runs anywhere in the
#             container (SHIM-F1/F6: a crash-prone scratch cluster otherwise fills the shim's 64-slot table and
#             the next start fails "No space left on device". F-A/CRITIC-SHIM-F1-RECLAIM: a live cluster owns
#             segments its pidfile never records, so the bulk drain refuses while any cluster is up.)
#             if the last postmaster was unclean-killed, init if needed, start if down, wait for ACCEPTING
#             (bounded), then create the scratch role/db and name any provisioning failure  <- keepalive entry
#   run     : run the postmaster in the foreground (use with a persistent background task)
#   stop    : stop the cluster
#   reap-shm: <key> [segment-id] - free one orphaned SysV segment of THIS data dir by hand, under exactly the
#             same live-owner proof, so it is safe to run while the cluster is up (it refuses rather than removes)
#   shm-list: print the shim's segment table (key id size natt, plus dup-ids count) read-only - what the manual
#             path needs
#   reclaim-shm: drain the whole table of entries no live postmaster claims (same proof as ensure's drain), so a
#             crash can no longer exhaust the 64 slots; ambiguous-id entries are always skipped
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
ROOT=/workspace/.tools/sysvshm        # sources, binaries and sha256 sidecars, materialised from this script
SHIM_VAR_DIR="$ROOT/var"              # F-E (CRITIC-SHIM-F1-REPAIR): the shim's RUNTIME table (.meta, seg.<id>,
                                      # sem.<id>) is durable too - /tmp is wiped between sessions while $PGDATA is
                                      # not. The C side names the same directory in shim_layout.h; shim_dir_declared
                                      # fails loudly if the two ever disagree.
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

content_hash() {  # one arg: a file path. Its sha256 (coreutils), or nothing when it is missing or unreadable.
  # A missing file hashing to nothing is what makes the stamp check work: it can never equal the hash of a real
  # source, so "the sidecar, the durable copy and the embedded heredoc all agree" is one comparison, not three
  # special cases. No new dependency: sha256sum ships with coreutils, already required by the quality gates.
  [ -f "$1" ] || return 0
  sha256sum "$1" 2>/dev/null | awk '{print $1}'
}

# install_staged (SHIM-RESIDUALS F-D): F-F's content-stamping rule, factored out. THREE embedded sources now go
# through it (shim_layout.h, shim.c, pg-shm-reap.c), and a third copy of the same ten-line block is exactly the
# duplication gate 5 refuses - the rule itself must have one body. Two args: the staged temp file holding the
# embedded text, and the durable copy. Returns 0 when the durable copy had to be reinstalled from the staged text
# (so everything compiled from it must be recompiled), 1 when staged text, durable copy and sha256 sidecar already
# agree (nothing written, nothing compiled). The staged file is always consumed; a write problem is a named fail().
install_staged() {  # args: <staged embedded text> <durable source path>
  local staged="$1" src="$2" stamp="$2.sha256" want got
  [ -s "$staged" ] || { rm -f "$staged"; fail "the embedded source staged at $staged is empty"; }
  want="$(content_hash "$staged")"
  [ -n "$want" ] || { rm -f "$staged"; fail "cannot hash the embedded source staged at $staged"; }
  got="$(content_hash "$src")"
  if [ "$got" = "$want" ] && [ "$(head -n 1 "$stamp" 2>/dev/null)" = "$want" ]; then
    rm -f "$staged"          # staged text, durable copy and sidecar all match: no write, no compile downstream
    return 1
  fi
  mv "$staged" "$src" || fail "cannot install the embedded source as $src"
  printf '%s\n' "$want" > "$stamp" || fail "cannot write the content stamp $stamp"
  return 0
}

# shim_dir_declared (F-D): the layout header is the single source of truth for WHERE the runtime table lives, yet
# bash still needs the directory in hand to create it and to name it in messages. Two definitions in two languages
# are unavoidable; this makes their agreement a CHECKED fact instead of a hope. One arg: the materialised header.
# A header whose SHIM_DIR is not $SHIM_VAR_DIR is a named failure, never a silent second location.
shim_dir_declared() {  # args: <materialised shim_layout.h>
  local declared
  declared="$(sed -n 's/^#define SHIM_DIR "\([^"]*\)".*$/\1/p' "$1" 2>/dev/null | head -n 1)"
  if [ "$declared" != "$SHIM_VAR_DIR" ]; then
    fail "layout header $1 declares SHIM_DIR '$declared' but this script's runtime table dir is $SHIM_VAR_DIR - fix the header and the script together, never one alone"
  fi
}

# shim_layout_ready (F-D): the ONE embedded copy of the layout header. Staged, hashed, compared with the durable
# copy and its sidecar, installed only on disagreement - the same rule install_staged applies to shim.c and
# pg-shm-reap.c - and then checked against this script's own runtime dir. Both build functions call it BEFORE
# compiling anything, because both C sources include the header: whichever build runs first installs it and forces
# its own recompile, the other finds it already agreeing. Assumes $ROOT exists (both callers create it). Returns 0
# when the header had to be reinstalled, 1 when it already agreed - the same convention as install_staged.
shim_layout_ready() {
  local layout="$ROOT/shim_layout.h" tmp rc
  tmp="$(mktemp "$ROOT/.shim_layout.h.XXXXXX")" || fail "cannot stage the embedded layout header in $ROOT"
  cat > "$tmp" <<'PG_SHIM_LAYOUT_H_EOF'
/*
 * shim_layout.h - THE layout and the location of the SysV shim's runtime table (SHIM-RESIDUALS F-D).
 *
 * One file, one truth. shim.c (the LD_PRELOAD shim) and pg-shm-reap.c (the crash-recovery helper) both include
 * this header and are compiled with -I$ROOT, so the table they share can no longer be described two different
 * ways. Before this unit each source carried its own SHIM_DIR / META_PATH / MAXIPC / META_SIZE and its own copy
 * of struct entry and struct meta, and keeping the two in step was a manual act - the exact shape of accident
 * that turns one shared table into two incompatible ones. Any layout or location change lands here and only
 * here, and it rebuilds both binaries.
 *
 * struct entry / struct meta are the ON-DISK shape of $SHIM_DIR/.meta: field order and widths ARE the file
 * format, so changing them changes a live cluster's table, not merely the code that reads it. pg-shm-reap
 * validates what it finds (table_layout_ok) rather than trusting it.
 */
#ifndef SHIM_LAYOUT_H
#define SHIM_LAYOUT_H

/* Where the runtime table lives. DURABLE (F-E, CRITIC-SHIM-F1-REPAIR): /tmp is wiped between sessions while
 * $PGDATA survives in /workspace, and a table that vanishes under a live data dir is a cluster whose segments are
 * gone - the recovery only looked clean because the next start re-created everything. The table now sits in a
 * var/ directory under the tools dir that already holds shim.c, shim.so, pg-shm-reap.c and pg-shm-reap. */
#define SHIM_DIR "/workspace/.tools/sysvshm/var"
#define META_PATH SHIM_DIR "/.meta"

/* Slots per table (shm and sem each) and the size of the single .meta file that holds both. */
#define MAXIPC 64
#define META_SIZE 4096

/* One SysV object as the shim records it: the key the client asked for, the id this shim issues (unique per
 * table since SHIM-F1), the backing size in bytes (for a semaphore set, nsems * 4), the attachment count, and
 * whether the slot is in use. A segment file is named seg.<id> and a semaphore set sem.<id>, both in SHIM_DIR.
 * Lookup by client key happens only at get-time; shmat/shmdt/shmctl/semctl name objects by ID. */
struct entry { int key; int id; unsigned size; short natt; short used; };
struct meta {
    int next_shm_id;   /* high-water bookkeeping only - never the allocation source (SHIM-F1) */
    int next_sem_id;
    struct entry shm[MAXIPC];
    struct entry sem[MAXIPC];
};

#endif /* SHIM_LAYOUT_H */
PG_SHIM_LAYOUT_H_EOF
  install_staged "$tmp" "$layout"; rc=$?   # 0 = the header was reinstalled, 1 = it already agreed
  shim_dir_declared "$layout"
  return "$rc"
}

# build_shim (SHIM-F1 / CRITIC-PG-LOCAL-RECOVER2 finding 2): the CANONICAL SysV shim source is the heredoc below -
# it is the only copy of the shim in the repo, and the durable $ROOT/shim.c is materialised FROM it. Before this
# unit the shim lived only as a durable file outside the repo, so a wiped /workspace/.tools tree silently restored
# the pre-fix algorithm (id counting, counter reset on load) no matter how correct pg-local.sh and the reaper were.
# STAMPING (F-F, CRITIC-SHIM-F1-RECLAIM warn 6): this build decides from CONTENT, never from mtimes. The heredoc is
# staged into a temporary file, hashed with sha256, and compared against the durable copy's hash AND against a
# sidecar stamp ($ROOT/shim.c.sha256) that records the hash the binary was compiled from. All three agree and
# shim.so exists -> nothing is written and nothing is compiled. Any disagreement (heredoc edited, durable copy
# hand-edited, sidecar or binary missing, the whole .tools tree wiped) -> the durable copy is replaced by the
# embedded text, the stamp rewritten, the binary recompiled. A timestamp cannot tell an edited source from an
# untouched one; a content hash can. sha256sum is coreutils (already present), gcc remains the only compiler.
# LAYOUT (SHIM-RESIDUALS F-D): shim.c no longer carries its own copy of the table's layout or location - it
# includes $ROOT/shim_layout.h, materialised by shim_layout_ready() before this heredoc is compiled, and compiled
# with -I"$ROOT". A header that had to be reinstalled forces shim.so to be recompiled with it (rebuild=1).
build_shim() {
  local src="$ROOT/shim.c" bin="$ROOT/shim.so" tmp rebuild=0
  mkdir -p "$ROOT" || fail "cannot create $ROOT (the shim source and shim.so live there)"
  mkdir -p "$SHIM_VAR_DIR" || fail "cannot create $SHIM_VAR_DIR (the shim's runtime table lives there, F-E)"
  if shim_layout_ready; then rebuild=1; fi   # the header was reinstalled: shim.so must be rebuilt from it
  tmp="$(mktemp "$ROOT/.shim.c.XXXXXX")" || fail "cannot stage the embedded shim source in $ROOT"
  cat > "$tmp" <<'PG_SHIM_C_EOF'
/*
 * SysV IPC shim for proot/Android containers where shmget/semget return ENOSYS.
 * File-backed segments under SHIM_DIR - the durable directory named once in shim_layout.h (F-D/F-E) - with a
 * process-shared meta region so state survives across fork/exec (verified pattern from the 2026-11-25 W5B run).
 * Loaded only via LD_PRELOAD into the disposable test cluster; not project code.
 *
 * THE CANONICAL COPY OF THIS SOURCE IS THE HEREDOC IN tools/pg-local.sh build_shim(): the durable
 * /workspace/.tools/sysvshm/shim.c is regenerated from it, and shim.so recompiled, whenever the sha256 of the
 * embedded text differs from the copy on disk or from the sidecar stamp shim.c.sha256 (CRITIC-PG-LOCAL-RECOVER2
 * finding 2 - the shim was the one shipped component with no copy in the repo, so a wiped .tools tree silently
 * restored the old algorithm; content-based stamping per CRITIC-SHIM-F1-RECLAIM F-F - an edit to either copy
 * forces a rebuild, an unchanged source compiles nothing, and mtime is never consulted).
 *
 * SHIM-F1 (CRITIC-PG-LOCAL-RECOVER2 finding 1): ids are ALLOCATED, not counted.
 *   - alloc_free_id() returns the lowest id in [1, MAXIPC] that no used entry of that table holds, so an id is
 *     never re-issued while the entry that owns it is live. Ids stay unique per table, and because a used entry
 *     can hold only one id, running out of ids means exactly the same thing as running out of slots (ENOSPC).
 *   - meta() seeds the counters only for a genuinely empty or zeroed table. The old rule - reset to 1 whenever a
 *     loaded counter passed MAXIPC - is what put two live entries on one id (measured: id 2 twice), and since
 *     removal is by id, that let one unlink destroy a segment another entry owned.
 *   - shmctl()/semctl() IPC_RMID refuse with EBUSY and a named SHIM REFUSED line when the id is claimed by more
 *     than one used entry (a hand-written or older-shim table): an ambiguous id never deletes a segment file that an
 *     entry nobody examined still claims.
 *   - IPC_RMID is ONE critical section (CRITIC-SHIM-F1-RECLAIM warn 3): entry lookup, the holders count, the unlink
 *     and the entry clear all run under meta_lock(), so an id released by another process cannot be re-issued
 *     between the check and the unlink. Single lock on meta_fd, taken once and released once per call.
 *   - shmdt() detaches the mapping it is given. shmat records (address, id, size) in a process-local table, so
 *     the unmap gets its real length and natt is decremented on THAT entry only - never on the first entry that
 *     happens to have natt > 0 (finding 5). An address this process never mapped decrements nothing.
 * next_shm_id / next_sem_id are high-water bookkeeping only (the reaper's layout canary reads them); they are no
 * longer the allocation source.
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>
#include <string.h>
#include <errno.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/file.h>
#include <sys/ipc.h>
#include <sys/shm.h>
#include <sys/sem.h>
#include <time.h>

#ifndef _SEM_SEMUN_UNDEFINED
#define SEMUN_DEFINED_HERE 1
#endif
union semun {
    int val;
    struct semid_ds *buf;
    unsigned short *array;
    struct seminfo *__buf;
};

/* Layout and location of the table: shim_layout.h, materialised by pg-local.sh from its own heredoc (F-D).
 * Nothing about the table - directory, file names, slot count, entry shape - is defined in this file any more,
 * so the shim and pg-shm-reap cannot disagree about what they are both looking at. Compiled with -I"$ROOT". */
#include "shim_layout.h"

static struct meta *M = NULL;
static int meta_fd = -1;

static int any_used(const struct entry *t) {
    for (int i = 0; i < MAXIPC; i++) if (t[i].used) return 1;
    return 0;
}

/* Every mapping THIS process made through shmat(), so shmdt() knows the id and the length it was given.
   Process-local by design (the shim has no other way to answer "which segment is this address?"); it is not
   shared state and it is never written to .meta. */
struct attach_rec { void *addr; int id; size_t size; };
static struct attach_rec ATTACH[MAXIPC];

static struct meta *meta(void) {
    if (M) return M;
    mkdir(SHIM_DIR, 0777);
    meta_fd = open(META_PATH, O_RDWR | O_CREAT, 0666);
    if (meta_fd < 0) return NULL;
    if (ftruncate(meta_fd, META_SIZE) < 0 && errno != 0) { /* size already ok is fine */ }
    M = mmap(NULL, META_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, meta_fd, 0);
    if (M == MAP_FAILED) { M = NULL; return NULL; }
    if (M->next_shm_id <= 0 || (M->next_shm_id > MAXIPC && !any_used(M->shm))) {
        /* Fresh (kernel-zeroed) meta, or a counter that ran past the table on an EMPTY table. A counter out of
           range while entries are used is left exactly as it is: allocation no longer reads it, and rewriting it
           is what re-issued live ids (F1). */
        M->next_shm_id = 1;
    }
    if (M->next_sem_id <= 0 || (M->next_sem_id > MAXIPC && !any_used(M->sem))) {
        M->next_sem_id = 1;
    }
    return M;
}

static void meta_lock(void)   { if (meta_fd >= 0) flock(meta_fd, LOCK_EX); }
static void meta_unlock(void) { if (meta_fd >= 0) flock(meta_fd, LOCK_UN); }

static char *segpath(int id) {
    static char buf[128];
    snprintf(buf, sizeof buf, "%s/seg.%d", SHIM_DIR, id);
    return buf;
}
static char *sempath(int id) {
    static char buf[128];
    snprintf(buf, sizeof buf, "%s/sem.%d", SHIM_DIR, id);
    return buf;
}

/* How many USED entries of this table claim this id. 0 = nobody, 1 = normal, >1 = the F1 state (an id that
   cannot be resolved back to one entry, so nothing identified by it may be deleted). */
static int count_used_with_id(const struct entry *t, int id) {
    int n = 0;
    for (int i = 0; i < MAXIPC; i++) if (t[i].used && t[i].id == id) n++;
    return n;
}

/* Lowest id in [1, MAXIPC] that no used entry of this table holds; 0 when there is none. Called with the meta
   lock held. Ids above MAXIPC can only exist in a table written by an older shim or by hand; they are never
   issued here, and the scan still looks at them because a used entry holding one owns seg.<that id>.
   Since every used entry holds exactly one id and ids here are unique, running out of ids is the same event as
   running out of slots - the caller's ENOSPC. */
static int alloc_free_id(const struct entry *t) {
    for (int cand = 1; cand <= MAXIPC; cand++) {
        int taken = 0;
        for (int i = 0; i < MAXIPC; i++) if (t[i].used && t[i].id == cand) { taken = 1; break; }
        if (!taken) return cand;
    }
    return 0;
}

/* Record this process's own mapping so a later shmdt(address) can attribute it. Returns 0 when recorded, -1 when
   this process already holds MAXIPC mappings (the mapping is still valid; it simply cannot be attributed). */
static int attach_record(void *addr, int id, size_t size) {
    for (int i = 0; i < MAXIPC; i++)
        if (ATTACH[i].addr == NULL) { ATTACH[i].addr = addr; ATTACH[i].id = id; ATTACH[i].size = size; return 0; }
    return -1;
}

/* ---------- shared memory ---------- */

int shmget(key_t key, size_t size, int perms) {
    struct meta *m = meta();
    if (!m) { errno = ENOSYS; return -1; }
    meta_lock();
    int found = -1;
    /* F-G (CRITIC-SHIM-F1-REPAIR): IPC_PRIVATE means "a NEW segment, always" - the SysV contract. Key 0 is a
       legal stored key, so matching used entries by key aliased EVERY private request onto the first key-0 entry:
       measured before the fix, shmget(IPC_PRIVATE,1024) then shmget(IPC_PRIVATE,2048) both returned id 1, and the
       2048-byte request was served the first call's 1024-byte block. Private requests skip the key match and take
       a fresh slot with a fresh unique id (alloc_free_id). shmat/shmdt/shmctl resolve objects by ID and never by
       key, so they are unaffected - which is exactly why the aliasing was invisible to Postgres, the only client
       that ever supplies a real key. */
    if (key != IPC_PRIVATE) {
        for (int i = 0; i < MAXIPC; i++) {
            struct entry *e = &m->shm[i];
            if (e->used && e->key == (int)key) { found = e->id; break; }
        }
    }
    if (found < 0) {
        int slot = -1;
        for (int i = 0; i < MAXIPC; i++) if (!m->shm[i].used) { slot = i; break; }
        if (slot < 0) { meta_unlock(); errno = ENOSPC; return -1; }
        int id = alloc_free_id(m->shm);          /* F1: never an id a used entry already holds */
        if (id <= 0) { meta_unlock(); errno = ENOSPC; return -1; }
        /* seg.<id> can survive as debris of an entry that no longer exists (a wiped table, or a removed entry whose
           file outlived it). No used entry claims it, so this key takes it over - which is safe only because
           alloc_free_id has already proved the id unclaimed. */
        int fd = open(segpath(id), O_RDWR | O_CREAT, 0666);
        if (fd < 0) { meta_unlock(); return -1; }
        if (ftruncate(fd, (off_t)size) < 0) { close(fd); meta_unlock(); return -1; }
        close(fd);
        m->shm[slot] = (struct entry){ (int)key, id, (unsigned)size, 0, 1 };
        if (m->next_shm_id <= id) m->next_shm_id = id + 1;   /* high-water mark only; never the allocation source */
        found = id;
    }
    meta_unlock();
    return found;
}

void *shmat(int shmid, const void *shmaddr, int flags) {
    struct meta *m = meta();
    if (!m) { errno = EINVAL; return (void *)-1; }
    struct entry *e = NULL;
    for (int i = 0; i < MAXIPC; i++) if (m->shm[i].used && m->shm[i].id == shmid) { e = &m->shm[i]; break; }
    if (!e) { errno = EINVAL; return (void *)-1; }
    size_t sz = e->size;
    int fd = open(segpath(shmid), O_RDWR);
    if (fd < 0) { errno = EINVAL; return (void *)-1; }
    void *p = mmap(((flags & SHM_RND) && shmaddr) ? (void *)shmaddr : NULL, sz,
                   PROT_READ | PROT_WRITE, MAP_SHARED | MAP_FIXED_NOREPLACE, fd, 0);
    if (p == MAP_FAILED) p = mmap(NULL, sz, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    close(fd);
    if (p == MAP_FAILED) { errno = ENOMEM; return (void *)-1; }
    /* natt is counted on THIS id, and only once the mapping exists, so a failed attach leaves no phantom count.
       The address is recorded so shmdt() can unmap the real length and decrement the entry it belongs to. */
    meta_lock();
    struct entry *t = NULL;
    for (int i = 0; i < MAXIPC; i++) if (m->shm[i].used && m->shm[i].id == shmid) { t = &m->shm[i]; break; }
    if (t) t->natt++;
    meta_unlock();
    if (!t) {                                   /* removed under us: undo the mapping instead of leaking it */
        munmap(p, sz);
        errno = ENOENT;
        return (void *)-1;
    }
    if (attach_record(p, shmid, sz) != 0)
        fprintf(stderr, "SHIM ATTACH-UNTRACKED addr=%p id=%d (already %d mappings held; shmdt cannot attribute it)\n",
                p, shmid, MAXIPC);
    return p;
}

int shmdt(const void *shmaddr) {
    struct meta *m = meta();
    if (!m) return -1;
    /* Attribute the address to the id THIS process mapped, so the decrement lands on that entry only - never on
       the first entry that happens to carry natt > 0 (CRITIC-PG-LOCAL-RECOVER2 finding 5). An address this
       process never mapped touches no entry at all. */
    int slot = -1;
    for (int i = 0; i < MAXIPC; i++) if (ATTACH[i].addr == (void *) shmaddr) { slot = i; break; }
    if (slot < 0) {
        fprintf(stderr, "SHIM SHMDT-UNATTRIBUTED addr=%p (never mapped here; no entry decremented)\n", (void *) shmaddr);
        munmap((void *) shmaddr, 0);            /* length unknown, exactly as before */
        return 0;
    }
    int id = ATTACH[slot].id;
    size_t sz = ATTACH[slot].size;
    ATTACH[slot].addr = NULL; ATTACH[slot].id = 0; ATTACH[slot].size = 0;
    if (munmap((void *) shmaddr, sz) != 0)      /* real length, so the mapping is genuinely released */
        fprintf(stderr, "SHIM SHMDT-UNMAPFAIL addr=%p id=%d %s\n", (void *) shmaddr, id, strerror(errno));
    meta_lock();
    for (int i = 0; i < MAXIPC; i++)
        if (m->shm[i].used && m->shm[i].id == id && m->shm[i].natt > 0) { m->shm[i].natt--; break; }
    meta_unlock();
    return 0;   /* unchanged contract: shmdt never fails a caller over a mapping bookkeeping detail */
}

int shmctl(int shmid, int cmd, struct shmid_ds *buf) {
    struct meta *m = meta();
    if (!m) { errno = EINVAL; return -1; }
    if (cmd == IPC_RMID) {
        /* F1 refusal + F-C (CRITIC-SHIM-F1-RECLAIM warn 3): entry lookup, holders count, unlink and entry
           clear are ONE critical section under meta_lock(). Unlocked, the window between "holders == 1" and
           unlink() let a concurrent shmget take the id this call had just been given and point seg.<id> at a
           NEW entry - so this unlink destroyed an entry nobody examined. Same failure class as F1, reached
           through a timing window instead of through a duplicate id. The lock is taken once on meta_fd and
           released once on every path out of this branch: no nesting, no deadlock (the reap helper drops its
           own flock before it calls shmctl, so the two never hold the inode at the same time).
           Ambiguous ids (held by 0 or by more than one used entry) keep the F1 answer: EBUSY, nothing unlinked. */
        meta_lock();
        struct entry *e = NULL;
        for (int i = 0; i < MAXIPC; i++) if (m->shm[i].used && m->shm[i].id == shmid) { e = &m->shm[i]; break; }
        if (!e) { meta_unlock(); errno = EINVAL; return -1; }
        int holders = count_used_with_id(m->shm, shmid);
        if (holders != 1) {
            fprintf(stderr, "SHIM REFUSED IPC_RMID id=%d held-by=%d-used-entries (ambiguous id, nothing unlinked)\n",
                    shmid, holders);
            meta_unlock();
            errno = EBUSY;
            return -1;
        }
        if (unlink(segpath(shmid)) != 0 && errno != ENOENT)
            fprintf(stderr, "SHIM IPC_RMID UNLINKFAIL id=%d %s (entry cleared, segment file left behind)\n",
                    shmid, strerror(errno));
        e->used = 0; memset(e, 0, sizeof *e);
        meta_unlock();
        return 0;
    }
    struct entry *e = NULL;
    for (int i = 0; i < MAXIPC; i++) if (m->shm[i].used && m->shm[i].id == shmid) { e = &m->shm[i]; break; }
    if (!e) { errno = EINVAL; return -1; }
    if (cmd == IPC_STAT || cmd == IPC_SET) {
        if (!buf) { errno = EFAULT; return -1; }
        memset(buf, 0, sizeof *buf);
        buf->shm_segsz = e->size;
        buf->shm_nattch = e->natt;
        buf->shm_perm.uid = 0; buf->shm_perm.gid = 0; buf->shm_perm.cuid = 0; buf->shm_perm.cgid = 0;
        buf->shm_perm.mode = 0666;
        return 0;
    }
    errno = EINVAL; return -1;
}

/* ---------- semaphores ---------- */

int semget(key_t key, int nsems, int perms) {
    struct meta *m = meta();
    if (!m) { errno = ENOSYS; return -1; }
    meta_lock();
    int found = -1;
    if (key != IPC_PRIVATE) {   /* F-G, same rule as shmget: a private request never matches a used key-0 entry */
        for (int i = 0; i < MAXIPC; i++) {
            struct entry *e = &m->sem[i];
            if (e->used && e->key == (int)key) { found = e->id; break; }
        }
    }
    if (found < 0) {
        int slot = -1;
        for (int i = 0; i < MAXIPC; i++) if (!m->sem[i].used) { slot = i; break; }
        if (slot < 0) { meta_unlock(); errno = ENOSPC; return -1; }
        int id = alloc_free_id(m->sem);          /* F1, same rule for the semaphore table */
        if (id <= 0) { meta_unlock(); errno = ENOSPC; return -1; }
        int fd = open(sempath(id), O_RDWR | O_CREAT, 0666);
        if (fd < 0) { meta_unlock(); return -1; }
        if (ftruncate(fd, (off_t)(nsems * 4)) < 0) { close(fd); meta_unlock(); return -1; }
        close(fd);
        m->sem[slot] = (struct entry){ (int)key, id, (unsigned)(nsems * 4), 0, 1 };
        if (m->next_sem_id <= id) m->next_sem_id = id + 1;   /* high-water mark only */
        found = id;
    }
    meta_unlock();
    return found;
}

static unsigned *sem_attach(int semid) {
    struct meta *m = meta();
    if (!m) return NULL;
    struct entry *e = NULL;
    for (int i = 0; i < MAXIPC; i++) if (m->sem[i].used && m->sem[i].id == semid) { e = &m->sem[i]; break; }
    if (!e) return NULL;
    int fd = open(sempath(semid), O_RDWR);
    if (fd < 0) return NULL;
    void *p = mmap(NULL, e->size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    close(fd);
    return p == MAP_FAILED ? NULL : (unsigned *)p;
}

int semop(int semid, struct sembuf *sops, size_t nsops) {
    unsigned *vals = sem_attach(semid);
    if (!vals) { errno = EINVAL; return -1; }
    for (size_t i = 0; i < nsops; i++) {
        int n = sops[i].sem_num;
        int op = sops[i].sem_op;
        int nowait = (sops[i].sem_flg & IPC_NOWAIT) != 0;
        unsigned *v = &vals[n];
        if (op == 0) {
            for (;;) {
                unsigned cur = __atomic_load_n(v, __ATOMIC_SEQ_CST);
                if (cur == 0) break;
                if (nowait) { errno = EAGAIN; return -1; }
                struct timespec ts = { 0, 2000000 };
                nanosleep(&ts, NULL);
            }
        } else if (op > 0) {
            __atomic_add_fetch(v, (unsigned)op, __ATOMIC_SEQ_CST);
        } else {
            for (;;) {
                unsigned cur = __atomic_load_n(v, __ATOMIC_SEQ_CST);
                if (cur >= (unsigned)(-op)) {
                    if (__atomic_compare_exchange_n(v, &cur, cur - (unsigned)(-op), 0,
                                                    __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST))
                        break;
                    continue;
                }
                if (nowait) { errno = EAGAIN; return -1; }
                struct timespec ts = { 0, 2000000 };
                nanosleep(&ts, NULL);
            }
        }
    }
    return 0;
}

int semctl(int semid, int semnum, int cmd, ...) {
    va_list ap; va_start(ap, cmd);
    union semun arg = va_arg(ap, union semun);
    va_end(ap);
    struct meta *m = meta();
    if (!m) { errno = EINVAL; return -1; }
    if (cmd == IPC_RMID) {
        /* F1 refusal + F-C (CRITIC-SHIM-F1-RECLAIM warn 3): lookup, holders count, unlink and entry clear are
           one critical section under meta_lock(), for the same reason as shmctl - an unlocked check-then-unlink
           lets the id be re-issued between the two, and sem.<id> is named by the id. Single lock, released on
           every path out; ambiguous ids keep EBUSY and unlink nothing. */
        meta_lock();
        struct entry *e = NULL;
        for (int i = 0; i < MAXIPC; i++) if (m->sem[i].used && m->sem[i].id == semid) { e = &m->sem[i]; break; }
        if (!e) { meta_unlock(); errno = EINVAL; return -1; }
        int holders = count_used_with_id(m->sem, semid);   /* F1 guard, same rule as shmctl */
        if (holders != 1) {
            fprintf(stderr, "SHIM REFUSED IPC_RMID semid=%d held-by=%d-used-entries (ambiguous id, nothing unlinked)\n",
                    semid, holders);
            meta_unlock();
            errno = EBUSY;
            return -1;
        }
        if (unlink(sempath(semid)) != 0 && errno != ENOENT)
            fprintf(stderr, "SHIM IPC_RMID UNLINKFAIL semid=%d %s (entry cleared, semaphore file left behind)\n",
                    semid, strerror(errno));
        e->used = 0; memset(e, 0, sizeof *e);
        meta_unlock();
        return 0;
    }
    struct entry *e = NULL;
    for (int i = 0; i < MAXIPC; i++) if (m->sem[i].used && m->sem[i].id == semid) { e = &m->sem[i]; break; }
    if (!e) { errno = EINVAL; return -1; }
    unsigned *vals = sem_attach(semid);
    if (!vals) { errno = EINVAL; return -1; }
    if (cmd == GETVAL) return (int)__atomic_load_n(&vals[semnum], __ATOMIC_SEQ_CST);
    if (cmd == SETVAL) { __atomic_store_n(&vals[semnum], (unsigned)arg.val, __ATOMIC_SEQ_CST); return 0; }
    if (cmd == IPC_STAT) {
        if (!arg.buf) { errno = EFAULT; return -1; }
        memset(arg.buf, 0, sizeof *arg.buf);
        arg.buf->sem_nsems = e->size / 4;
        arg.buf->sem_perm.uid = 0; arg.buf->sem_perm.gid = 0;
        arg.buf->sem_perm.mode = 0666;
        return 0;
    }
    errno = EINVAL; return -1;
}
PG_SHIM_C_EOF
  if install_staged "$tmp" "$src"; then rebuild=1; fi
  if [ "$rebuild" -eq 1 ] || [ ! -f "$bin" ]; then
    # Dependency order: the layout header is already installed and checked above, so this compile sees the layout
    # it includes. -I"$ROOT" says so explicitly instead of relying on shim.c happening to live next to the header.
    gcc -shared -fPIC -O2 -I"$ROOT" -o "$bin" "$src" \
      || fail "cannot compile $bin from $src (gcc is already required for the SysV shim)"
  fi
}

# build_reap_helper (PG-LOCAL-RECOVER): compile the tiny shmctl(IPC_RMID) helper that replaces `ipcrm`, which
# cannot work here - the kernel shmget/semget/shmctl syscalls return ENOSYS under proot, and ipcrm's ONLY job
# is shmctl. The scratch postmaster's SysV block lives in the shim's file-backed table ($SHIM_VAR_DIR/.meta +
# seg.<id>), so freeing an orphan goes through the shim: shmctl(IPC_RMID) under LD_PRELOAD. The shim exposes no
# key lookup (shmget creates, shmctl/shmat need an id), so the helper reads the harness shim's own meta layout -
# same struct, same directory, read under the same flock - to find $PGDATA's key and its entry. Since SHIM-RESIDUALS
# F-D that layout is NOT mirrored here either: the helper includes $ROOT/shim_layout.h, materialised by
# shim_layout_ready() before this heredoc is compiled (dependency order), and compiled with -I"$ROOT".
# This heredoc is the SINGLE source of truth for the helper itself, and it is stamped the same way build_shim
# stamps the shim
# (F-F, CRITIC-SHIM-F1-RECLAIM warn 6): stage the heredoc, hash it, compare with the durable copy's hash and with
# $ROOT/pg-shm-reap.c.sha256; agreement plus an existing binary means nothing is written and nothing is compiled,
# any disagreement re-installs the durable copy from the embedded text and recompiles. Content, not mtime. gcc is
# already required for shim.so - no new dependency.
build_reap_helper() {
  local src="$ROOT/pg-shm-reap.c" bin="$ROOT/pg-shm-reap" tmp rebuild=0
  mkdir -p "$ROOT" || fail "cannot create $ROOT (the reaper source and binary live there)"
  mkdir -p "$SHIM_VAR_DIR" || fail "cannot create $SHIM_VAR_DIR (the shim's runtime table lives there, F-E)"
  if shim_layout_ready; then rebuild=1; fi   # the header was reinstalled: pg-shm-reap must be rebuilt from it
  tmp="$(mktemp "$ROOT/.pg-shm-reap.c.XXXXXX")" || fail "cannot stage the embedded reaper source in $ROOT"
  cat > "$tmp" <<'PG_SHM_REAP_EOF'
/*
 * pg-shm-reap: free ONE orphaned SysV shared-memory block of this harness's scratch cluster.
 *
 * Why this helper exists: under proot the kernel SysV IPC syscalls return ENOSYS (errno 38), which is exactly
 * why `ipcrm` is unimplemented here - ipcrm's only job is shmctl(IPC_RMID). The scratch postmaster runs with
 * LD_PRELOAD=$ROOT/shim.so, so its shared-memory block lives in the shim's file-backed table
 * (SHIM_DIR/.meta + SHIM_DIR/seg.<id>, i.e. /workspace/.tools/sysvshm/var - durable since F-E; the header says
 * where, this comment only names it). A postmaster killed by SIGKILL leaves that block behind:
 * shmget(PGDATA's key) then returns the STALE segment (EEXIST semantics, still holding the dead postmaster's
 * state) and shmat maps MAP_FIXED_NOREPLACE at the old address - the "is still in use" startup failure.
 * Freeing it must therefore go through the shim: shmctl(IPC_RMID) under LD_PRELOAD.
 *
 * The shim exposes no key lookup (shmget creates, shmctl/shmat need an id), so this helper reads the harness
 * shim's meta layout - the SAME struct, in the SAME directory, under the SAME flock the shim uses - to find the
 * entry whose key belongs to $PGDATA and to read its attach count. Since F-D "the same struct" is not a promise
 * kept by hand: both programs include shim_layout.h.
 *
 * Safety rules, in this order (any of them stops the removal):
 *   - only a key named on the command line may be touched; every other entry is left alone;
 *   - ORPHANHOOD MUST BE PROVEN, and `natt` is never the proof (CRITIC-PG-LOCAL-RECOVER finding 1, blocker). The
 *     shim's attach counter is never decremented when an attaching process dies (it has no exit hook), and before
 *     SHIM-F1 shmdt() also decremented the counter of an ARBITRARY entry (the first entry with natt > 0); SHIM-F1
 *     made shmdt attribute its own mapping, but the no-exit-hook drift is untouched, so a
 *     LIVE cluster's counters drift: this cluster's own live pidfile records key 3123211 while that entry sits
 *     at natt=0. Removal therefore depends on the live-owner witness alone, for every candidate, whether natt
 *     reads 0, 3 or 30:
 *       - a live owner is a process whose /proc/<pid>/comm is a postgres-family name AND whose /proc/<pid>/cmdline
 *         carries "-D" together with the data dir named on the command line -> live owner: HELD (exit 11);
 *       - /proc cannot be read at all -> HELD (exit 11): absence of a witness is never treated as orphanhood;
 *   - optional <expected_seg_id> (the second token of postmaster.pid line 7): when given, the entry's id must
 *     agree with it - otherwise this is not the segment that was recorded for the key -> HELD (exit 11);
 *   - the table entry is re-read after the witness runs: if any shim client changed it in between, the situation
 *     that was checked is no longer the situation being removed -> HELD (exit 11);
 *   - segment file missing -> a half-torn orphan: the meta entry is cleared only (exit 0);
 *   - shmctl(IPC_RMID) failing -> named failure with the exact manual step (exit 1).
 *
 * `--list` mode reads the table and prints every entry (key id size natt), touching nothing.
 *
 * `--reclaim <pgdata>` (the bulk orphan drain) is deliberately NOT covered by the first rule - it must touch
 * entries no key names - so its own rule is stricter instead (F-A, CRITIC-SHIM-F1-RECLAIM blocker): a live
 * cluster owns segments its pidfile does not record, so no per-entry test can tell those segments from orphans.
 * The drain therefore refuses WHOLESALE while any postgres-family process runs anywhere in the container -
 * "RECLAIM HELD ... reason=live-postmaster-present-in-container", freed=0, exit 15, nothing freed. Only with
 * zero postgres processes in the container does it drain the entries no live claim covers, and even then an
 * entry whose id is ambiguous is skipped.
 *
 * Usage: pg-shm-reap <key> <pgdata> [expected_seg_id]   (LD_PRELOAD=$ROOT/shim.so)
 *        pg-shm-reap --list
 *        pg-shm-reap --reclaim <pgdata>
 * Prints one machine-readable line: REAPED|HELD|NOTFOUND|STATFAIL|RMIDFAIL key=<key> id=<id> natt=<n> size=<bytes> [reason=..]
 * Exit codes: 0 reaped (or half-torn entry cleared; 0 for --list) | 11 held: orphanhood not proven |
 *             12 not found | 13 shmctl(IPC_STAT) failed (shim not loaded?) | 1 usage or removal failure.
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

/* Layout and location come from shim_layout.h - the header pg-local.sh materialises from its own heredoc and
 * compiles both this helper and shim.c against (-I"$ROOT"). Before SHIM-RESIDUALS F-D this file carried its own
 * copy of SHIM_DIR / META_PATH / MAXIPC / META_SIZE and its own struct entry / struct meta, which is exactly the
 * hand-mirroring CRITIC-PG-LOCAL-RECOVER finding 6 called the weak point; the header removes the second copy
 * instead of policing it. What stays is the run-time validation of the TABLE, which is a different question - the
 * layout is now certainly this shim's, but the bytes on disk may be old, half-written or somebody else's:
 * table_layout_ok() checks what a valid table must satisfy - a positive id counter, and every used entry carrying
 * a positive id and a non-zero size. An id counter ABOVE MAXIPC is still deliberately NOT treated as a foreign
 * layout: a table built by the pre-SHIM-F1 shim legitimately passed MAXIPC (measured on this host: next_shm_id=66
 * with 21 entries in 64 slots) and can keep such ids until they are reaped. What SHIM-F1 changed is that the
 * counter is no longer the allocation source and is never reset while entries are used, so ids issued from now on
 * are unique per table - which is what the ambiguity guards below rely on. */
#include "shim_layout.h"

static long parse_long(const char *s) {
    char *end = NULL;
    long v = strtol(s, &end, 10);
    if (end == s || *end != '\0' || v < 0) {
        fprintf(stderr, "PG-SHM-REAP BAD ARGUMENT: '%s' is not a non-negative decimal number\n", s);
        exit(1);
    }
    return v;
}

/* The preload path for the manual step (F-D): build_reap_helper compiles shim.so and pg-shm-reap into the same
 * directory, so this binary's own argv[0] already says where - derived, never a second hard-coded copy of the
 * tools directory, which is the kind of duplication shim_layout.h exists to remove. Returns a static buffer. */
static const char *preload_hint(const char *argv0) {
    static char buf[512];
    const char *slash = strrchr(argv0, '/');
    if (!slash || slash - argv0 > 400) return "shim.so (the directory pg-shm-reap was built in)";
    snprintf(buf, sizeof buf, "%.*s/shim.so", (int)(slash - argv0), argv0);
    return buf;
}

static int table_layout_ok(const struct meta *m) {  /* 0 when the table cannot be this shim's */
    if (m->next_shm_id <= 0) return 0;   /* zeroed header: a fresh or foreign table */
    for (int i = 0; i < MAXIPC; i++) {
        if (!m->shm[i].used) continue;
        if (m->shm[i].id <= 0 || m->shm[i].size == 0) return 0;
    }
    return 1;
    /* Deliberately no upper bound on entry ids: a table built by the pre-SHIM-F1 shim carries ids its counter
     * passed (measured: ids up to 65), and those entries are reaped exactly like any other. Flagging that would
     * be a false alarm, not a safety net. Ids issued by the fixed shim are always inside [1, MAXIPC]. */
}

static int seg_exists(int id) {
    char path[256];
    snprintf(path, sizeof path, "%s/seg.%d", SHIM_DIR, id);
    return access(path, F_OK) == 0;
}

/* How many USED entries claim this id, and (when exactly one) which key owns it. The shim names a segment file
 * by id, so an id held by two used entries means seg.<id> belongs to both of them at once: nothing that removes
 * by id can tell which one it is destroying. That is CRITIC-PG-LOCAL-RECOVER2 finding 1 - measured before the
 * fix: reap of key 800001001 id=2 deleted the entry key=1587797046 id=2 as well, plus the file it owned. Every
 * removal path below requires holders == 1 and that single holder to carry the key being reaped. */
static int count_holders(const struct meta *m, int id) {
    int n = 0;
    for (int i = 0; i < MAXIPC; i++) if (m->shm[i].used && m->shm[i].id == id) n++;
    return n;
}

/* The ONE live-owner witness, and why it is the only one that exists here (CRITIC-PG-LOCAL-RECOVER findings
 * 1, 3 and 5): the shim's natt is unusable (never decremented when an attacher dies, and decremented for an
 * ARBITRARY entry by shmdt), /proc/<pid>/maps does not expose the shim's mappings under proot, and the shim has
 * no PID registry - `pids.<id>` was documented but never written, so the claim is deleted rather than faked.
 * What is left is a postgres-family process whose cmdline serves THIS data dir. */
static int comm_is_postgres(const char *dname) {  /* comm is the executable's basename: postgres, or postmaster (<=PG9 era) */
    char path[512], comm[64];   /* /proc/<d_name>/comm: d_name can be NAME_MAX (255) bytes, so 256 was too tight */
    snprintf(path, sizeof path, "/proc/%s/comm", dname);
    FILE *cf = fopen(path, "r");
    if (!cf) return 0;
    int found = 0;
    if (fgets(comm, sizeof comm, cf))
        found = (strncmp(comm, "postgres", 8) == 0 || strncmp(comm, "postmaster", 10) == 0);
    fclose(cf);
    return found;
}

/* 1 when this PID's cmdline carries "-D" and the given data-dir path, in either spelling ("-D <path>" or
 * "-D<path>"). Postgres rewrites the process title of every child ("postgres: checkpointer"), so the -D form
 * survives only for the postmaster - exactly the process that owns the cluster's main block. A postgres tree
 * serving a DIFFERENT data dir therefore neither blocks this reap nor is touched by it. */
static int cmdline_serves_pgdata(const char *dname, const char *pgdata) {
    char path[512], buf[4096];   /* /proc/<d_name>/cmdline: d_name can be NAME_MAX (255) bytes, so 256 was too tight */
    snprintf(path, sizeof path, "/proc/%s/cmdline", dname);
    int fd = open(path, O_RDONLY);
    if (fd < 0) return 0;
    ssize_t n = read(fd, buf, sizeof buf - 1);
    close(fd);
    if (n <= 0) return 0;
    buf[n] = '\0';
    int dashD = 0, serves = 0;
    for (ssize_t i = 0; i < n; ) {
        const char *tok = buf + i;
        i += (ssize_t) strlen(tok) + 1;                    /* cmdline tokens are NUL-separated */
        if (strcmp(tok, "-D") == 0) dashD = 1;
        if (strstr(tok, pgdata) != NULL) serves = 1;
    }
    return dashD && serves;
}

/* Returns the PID (>0) of a live postmaster serving <pgdata>, 0 when none was found, -1 when /proc could not be
 * read at all. Any non-zero answer means: remove nothing. */
static int live_owner_present(const char *pgdata) {
    DIR *proc = opendir("/proc");
    if (!proc) return -1;
    struct dirent *de;
    int live = 0;
    while ((de = readdir(proc)) != NULL) {
        if (de->d_name[0] < '0' || de->d_name[0] > '9') continue;
        if (!comm_is_postgres(de->d_name)) continue;
        if (cmdline_serves_pgdata(de->d_name, pgdata)) { live = atoi(de->d_name); break; }
    }
    closedir(proc);
    return live;
}

/* The data dir a live POSTMASTER names with -D, in either spelling. Like cmdline_serves_pgdata, but it reports
 * the path instead of matching one: the reclaim pass needs to know about clusters it was not pointed at, because
 * one shim table is shared by every cluster in the container. Children are already excluded - Postgres rewrites
 * their process title, so only the postmaster still carries -D. */
static int cmdline_pgdata_arg(const char *dname, char *out, size_t outsz) {
    char path[512], buf[4096];   /* /proc/<d_name>/cmdline: d_name can be NAME_MAX (255) bytes, so 256 was too tight */
    snprintf(path, sizeof path, "/proc/%s/cmdline", dname);
    int fd = open(path, O_RDONLY);
    if (fd < 0) return 0;
    ssize_t n = read(fd, buf, sizeof buf - 1);
    close(fd);
    if (n <= 0) return 0;
    buf[n] = '\0';
    for (ssize_t i = 0; i < n; ) {
        const char *tok = buf + i;
        i += (ssize_t) strlen(tok) + 1;
        if (strcmp(tok, "-D") == 0) {
            if (i >= n) return 0;                       /* -D with nothing after it: no claim resolvable */
            snprintf(out, outsz, "%s", buf + i);
            return 1;
        }
        if (strncmp(tok, "-D", 2) == 0 && tok[2] != '\0') {
            snprintf(out, outsz, "%s", tok + 2);
            return 1;
        }
    }
    return 0;
}

/* key + segment id a postmaster recorded for itself on postmaster.pid line 7 (the same line pg-local.sh copies
 * into its keypair record). 0 when the pidfile is missing or unreadable: a live cluster whose claim cannot be
 * resolved is treated as "do not remove anything", never as "no claim". */
static int pidfile_key_id(const char *pgdata, int *key, int *id) {
    char path[700], line[256];
    snprintf(path, sizeof path, "%s/postmaster.pid", pgdata);
    FILE *f = fopen(path, "r");
    if (!f) return 0;
    int ok = 0;
    long k = 0, v = 0;
    for (int i = 1; i <= 7 && fgets(line, sizeof line, f); i++)
        if (i == 7 && sscanf(line, "%ld %ld", &k, &v) == 2 && k > 0 && v > 0) { *key = (int) k; *id = (int) v; ok = 1; }
    fclose(f);
    return ok;
}

struct live_claim { int key; int id; };

/* Layer 2 witness (CRITIC-SHIM-F1-RECLAIM F-A): every live cluster's (key, id), straight from its own pidfile,
 * found by the data dir its command line names with -D rather than by its comm - the complement of
 * postmaster_present_anywhere(), which cannot see a server whose executable name does not match. Postgres rewrites
 * every child's process title, so children carry no -D and never appear here: only cluster-level processes do.
 * Returns the number of claims, -1 when /proc could not be read, and sets *unresolved when a live cluster's claim
 * could not be read (pidfile gone, or more claimants than the claim table). An unresolved live cluster means the
 * reclaim pass has no safe answer: it removes nothing. */
static int collect_live_claims(struct live_claim *out, int max, int *unresolved) {
    DIR *proc = opendir("/proc");
    if (!proc) return -1;
    struct dirent *de;
    int found = 0;
    *unresolved = 0;
    while ((de = readdir(proc)) != NULL) {
        if (de->d_name[0] < '0' || de->d_name[0] > '9') continue;
        char dpath[512];
        if (!cmdline_pgdata_arg(de->d_name, dpath, sizeof dpath)) continue;   /* names no data dir: not a cluster */
        if (found >= max) { *unresolved = 1; break; }
        if (!pidfile_key_id(dpath, &out[found].key, &out[found].id)) { *unresolved = 1; continue; }
        found++;
    }
    closedir(proc);
    return found;
}

static int claimed_live(const struct live_claim *claims, int n, int key, int id) {
    for (int i = 0; i < n; i++) if (claims[i].key == key || claims[i].id == id) return 1;
    return 0;
}

/* F-A (CRITIC-SHIM-F1-RECLAIM blocker): the bulk drain's real refusal condition. A live Postgres owns MANY
 * shim segments - the PG18 scratch cluster runs with three (main block, buffer floor, WAL I/O index) - while
 * its postmaster.pid records exactly ONE (key, id) on line 7, and the shim keeps no per-process registry.
 * A drain that protects only the recorded pairs therefore frees segments of a healthy cluster: the postmaster
 * stays UP and every later backend dies with "FATAL: could not map shared memory segment". Since the full
 * segment set of a live cluster cannot be enumerated from the outside, the only knowable safe condition is the
 * absence of a Postgres: >0 when ANY postgres-family process (comm-based, so postmaster and children alike)
 * runs in this container, 0 when none does, -1 when /proc could not be read. */
static int postmaster_present_anywhere(void) {
    DIR *proc = opendir("/proc");
    if (!proc) return -1;
    struct dirent *de;
    int found = 0;
    while ((de = readdir(proc)) != NULL) {
        if (de->d_name[0] < '0' || de->d_name[0] > '9') continue;
        if (comm_is_postgres(de->d_name)) { found = atoi(de->d_name); break; }
    }
    closedir(proc);
    return found;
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

/* Re-resolve (key, id) under the flock, clear that entry, then unlink seg.<id>. The reclaim pass uses this
 * instead of a remembered pointer: the table may have moved between candidate selection and removal. */
static int clear_by_key_id(int fd, struct meta *m, int key, int id) {
    if (flock(fd, LOCK_EX) != 0) {
        fprintf(stderr, "PG-SHM-REAP CLEARFAIL key=%d id=%d flock=%s\n", key, id, strerror(errno));
        return 1;
    }
    for (int i = 0; i < MAXIPC; i++)
        if (m->shm[i].used && m->shm[i].key == key && m->shm[i].id == id) memset(&m->shm[i], 0, sizeof m->shm[i]);
    flock(fd, LOCK_UN);
    char path[256];
    snprintf(path, sizeof path, "%s/seg.%d", SHIM_DIR, id);
    if (unlink(path) != 0 && errno != ENOENT) {
        fprintf(stderr, "PG-SHM-REAP RMIDFAIL key=%d id=%d unlink=%s\n", key, id, strerror(errno));
        return 1;
    }
    return 0;
}

/* --list: read the table, touch nothing. This is what the manual cleanup path needs when no key was recorded. */
static int list_table(void) {
    int fd = open(META_PATH, O_RDONLY);
    if (fd < 0) { printf("LIST entries=0 table=absent\n"); return 12; }
    void *map = mmap(NULL, META_SIZE, PROT_READ, MAP_SHARED, fd, 0);
    if (map == MAP_FAILED) {
        fprintf(stderr, "PG-SHM-REAP STATFAIL mmap=%s\n", strerror(errno));
        close(fd);
        return 13;
    }
    struct meta *m = (struct meta *) map;
    if (flock(fd, LOCK_EX) != 0) {
        fprintf(stderr, "PG-SHM-REAP STATFAIL flock=%s\n", strerror(errno));
        close(fd);
        return 13;
    }
    int n = 0;
    for (int i = 0; i < MAXIPC; i++) {
        if (m->shm[i].used) {
            printf("ENTRY key=%d id=%d natt=%d size=%u\n", m->shm[i].key, m->shm[i].id, (int) m->shm[i].natt, m->shm[i].size);
            n++;
        }
    }
    int table_ok = table_layout_ok(m);
    int dup_ids = 0, dup_entries = 0;
    for (int i = 0; i < MAXIPC; i++) {
        if (!m->shm[i].used) continue;
        if (count_holders(m, m->shm[i].id) <= 1) continue;
        dup_entries++;                                   /* every entry living on an ambiguous id */
        int counted_before = 0;
        for (int j = 0; j < i; j++)
            if (m->shm[j].used && m->shm[j].id == m->shm[i].id) { counted_before = 1; break; }
        if (!counted_before) dup_ids++;                  /* count each ambiguous id once */
    }
    flock(fd, LOCK_UN);
    close(fd);
    printf("LIST entries=%d table=%s dup-ids=%d dup-entries=%d\n",
           n, table_ok ? "ok" : "unknown-layout", dup_ids, dup_entries);
    return table_ok ? 0 : 13;
}

/* RECLAIM (SHIM-F1 / CRITIC-PG-LOCAL-RECOVER2 finding 6): drain the orphan entries a crashed postmaster and its
 * backends accumulated, so the 64-slot table cannot fill up and refuse the next start with ENOSPC - the failure
 * this harness actually hit as "No space left on device" during startup.
 *
 * WHEN IT REFUSES (F-A, CRITIC-SHIM-F1-RECLAIM blocker, closes the "protects only the pidfile's pair" hole):
 * a live cluster owns segments its pidfile never records, so no per-entry test can tell an orphan from a live
 * cluster's other blocks. The drain therefore refuses WHOLESALE while any postgres-family process runs anywhere
 * in the container: it prints "RECLAIM HELD ... reason=live-postmaster-present-in-container", freed=0, and exits
 * 15 having freed nothing. That is the honest scope of the operation: a bulk drain belongs to the pre-start
 * moment, when the harness has no cluster up, which is exactly when a crash left orphans behind - and a caller
 * that found a live $PGDATA never reaches the drain at all. The optional "--force-with-no-cluster" knob was
 * deliberately not implemented: a force variant of an unconditional safety refusal is a way to talk past the
 * guard, and the guard is the entire point of this finding.
 *
 * Second layer, kept for defence in depth: whatever the comm scan says, every (key, id) that a live postmaster
 * records in its own pidfile is skipped too, and a live cluster whose claim cannot be read (no pidfile, or more
 * postmasters than the claim table) makes the whole drain refuse. Entries whose id is claimed by more than one
 * used entry are skipped: an ambiguous id can never be shown to belong to the entry being freed. */
struct reclaim_candidate { int key, id; unsigned size; };

static int reclaim_table(const char *pgdata) {
    if (pgdata[0] != '/') {
        fprintf(stderr, "PG-SHM-REAP BAD ARGUMENT pgdata must be an absolute path - it is the live-owner witness, not a label\n");
        return 1;
    }

    /* F-A wholesale refusal, decided before the table is opened so that nothing is touched at all. pgdata is
       deliberately NOT consulted: a live cluster anywhere shares this one table, and its segments are not
       enumerable from its pidfile. 15 is a distinct HELD code so a caller can tell "a cluster is up" from the
       other held states (11 unresolved witness, 13 unknown layout). */
    int any_pg = postmaster_present_anywhere();
    if (any_pg < 0) {
        printf("RECLAIM HELD pgdata=%s freed=0 reason=proc-unreadable\n", pgdata);
        fprintf(stderr, "PG-SHM-REAP RECLAIM HELD: /proc could not be read, so no live Postgres can be proven absent; nothing was removed.\n");
        return 11;
    }
    if (any_pg > 0) {
        printf("RECLAIM HELD pgdata=%s freed=0 live-postmaster=%d reason=live-postmaster-present-in-container\n", pgdata, any_pg);
        fprintf(stderr, "PG-SHM-REAP RECLAIM HELD: pid %d is a running postgres-family process, and a live cluster owns segments its pidfile does not record; the drain frees nothing. Stop every cluster (pg-local.sh stop) and re-run reclaim-shm.\n", any_pg);
        return 15;
    }

    int fd = open(META_PATH, O_RDWR);
    if (fd < 0) { printf("RECLAIMED pgdata=%s freed=0 table=absent slots-used=0\n", pgdata); return 0; }
    void *map = mmap(NULL, META_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (map == MAP_FAILED) {
        fprintf(stderr, "PG-SHM-REAP STATFAIL pgdata=%s mmap=%s\n", pgdata, strerror(errno));
        close(fd);
        return 13;
    }
    struct meta *m = (struct meta *) map;
    if (flock(fd, LOCK_EX) != 0) {
        fprintf(stderr, "PG-SHM-REAP STATFAIL pgdata=%s flock=%s\n", pgdata, strerror(errno));
        close(fd);
        return 13;
    }
    if (!table_layout_ok(m)) {
        flock(fd, LOCK_UN);
        printf("RECLAIM HELD pgdata=%s freed=0 reason=unknown-layout\n", pgdata);
        fprintf(stderr, "PG-SHM-REAP RECLAIM HELD: the table does not look like this shim's, so nothing was freed.\n");
        close(fd);
        return 13;
    }
    /* Layer 2, the narrow complement of the comm scan above: a process whose command line carries -D <dir> is a
       cluster mid-start or mid-stop even if its comm did not match, so every (key, id) such a process records in
       its own pidfile is skipped per entry, and a live cluster whose claim cannot be read (pidfile gone, or more
       claimants than the claim table) makes the whole drain refuse rather than a guess. */
    int nclaims, unresolved = 0;
    struct live_claim claims[32];
    nclaims = collect_live_claims(claims, 32, &unresolved);
    if (nclaims < 0 || unresolved) {
        const char *why = (nclaims < 0) ? "proc-unreadable" : "live-postmaster-claim-unresolved";
        flock(fd, LOCK_UN);
        printf("RECLAIM HELD pgdata=%s freed=0 reason=%s\n", pgdata, why);
        fprintf(stderr, "PG-SHM-REAP RECLAIM HELD: %s, so no entry is proven orphaned and nothing was removed.\n",
                (nclaims < 0) ? "/proc could not be read"
                              : "a live cluster's own key/id could not be read from its pidfile");
        close(fd);
        return 11;
    }

    struct reclaim_candidate cand[MAXIPC];
    int ncand = 0, ambig = 0, skipped_live = 0;
    for (int i = 0; i < MAXIPC; i++) {
        if (!m->shm[i].used) continue;
        int key = m->shm[i].key, id = m->shm[i].id;
        int holders = count_holders(m, id);
        if (holders != 1) {
            printf("ENTRY-SKIP key=%d id=%d reason=ambiguous-id holders=%d\n", key, id, holders);
            ambig++;
            continue;
        }
        if (claimed_live(claims, nclaims, key, id)) {
            printf("ENTRY-SKIP key=%d id=%d reason=live-postmaster-claim\n", key, id);
            skipped_live++;
            continue;
        }
        cand[ncand++] = (struct reclaim_candidate){ key, id, m->shm[i].size };
    }
    /* The shim takes the same flock on its own fd, so the lock is released before every shmctl(). Each candidate
       is re-resolved under a fresh lock first: an entry whose shape changed, or whose id gained a second holder
       while the lock was down, is skipped instead of removed. */
    flock(fd, LOCK_UN);
    int freed = 0, failed = 0;
    for (int c = 0; c < ncand; c++) {
        if (flock(fd, LOCK_EX) == 0) {
            int exact = 0;
            for (int i = 0; i < MAXIPC; i++)
                if (m->shm[i].used && m->shm[i].key == cand[c].key && m->shm[i].id == cand[c].id
                    && m->shm[i].size == cand[c].size) exact++;
            int holders = count_holders(m, cand[c].id);
            flock(fd, LOCK_UN);
            if (exact != 1 || holders != 1) {
                printf("ENTRY-SKIP key=%d id=%d reason=table-changed-or-ambiguous holders=%d\n",
                       cand[c].key, cand[c].id, holders);
                ambig++;
                continue;
            }
        }
        if (seg_exists(cand[c].id)) {
            errno = 0;
            if (shmctl(cand[c].id, IPC_RMID, NULL) != 0) {
                printf("ENTRY-FAIL key=%d id=%d errno=%d (%s)\n", cand[c].key, cand[c].id, errno, strerror(errno));
                failed++;
                continue;
            }
        }
        if (clear_by_key_id(fd, m, cand[c].key, cand[c].id) != 0) { failed++; continue; }
        printf("ENTRY-FREED key=%d id=%d size=%u orphan-proof=no-live-postmaster-for:%s\n",
               cand[c].key, cand[c].id, cand[c].size, pgdata);
        freed++;
    }
    int used_now = 0;
    if (flock(fd, LOCK_EX) == 0) {
        for (int i = 0; i < MAXIPC; i++) if (m->shm[i].used) used_now++;
        flock(fd, LOCK_UN);
    }
    printf("RECLAIMED pgdata=%s freed=%d skipped-ambiguous=%d skipped-live-claim=%d failed=%d slots-used=%d\n",
           pgdata, freed, ambig, skipped_live, failed, used_now);
    close(fd);
    return failed > 0 ? 1 : 0;
}

int main(int argc, char **argv) {
    if (argc == 2 && strcmp(argv[1], "--list") == 0) return list_table();
    if (argc == 3 && strcmp(argv[1], "--reclaim") == 0) return reclaim_table(argv[2]);
    if (argc < 3 || argc > 4) {
        fprintf(stderr, "usage: pg-shm-reap <key> <pgdata> [expected_seg_id] | pg-shm-reap --list | pg-shm-reap --reclaim <pgdata>\n");
        return 1;
    }
    long want_key = parse_long(argv[1]);
    const char *pgdata = argv[2];
    long want_id = (argc >= 4) ? parse_long(argv[3]) : -1L;   /* -1 = no expected id given */
    if (pgdata[0] != '/') {
        fprintf(stderr, "PG-SHM-REAP BAD ARGUMENT key=%ld: pgdata must be an absolute path - it is the live-owner witness, not a label\n", want_key);
        return 1;
    }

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
    struct meta *m = (struct meta *) map;
    if (flock(fd, LOCK_EX) != 0) {   /* never read or change the table without the shim's lock */
        fprintf(stderr, "PG-SHM-REAP STATFAIL key=%ld flock=%s\n", want_key, strerror(errno));
        close(fd);
        return 13;
    }
    struct entry *hit = NULL;
    for (int i = 0; i < MAXIPC; i++) {
        if (m->shm[i].used && (long) m->shm[i].key == want_key) { hit = &m->shm[i]; break; }
    }
    if (!hit) {
        /* No entry for this key: report the table's state too, so a key the shim simply never served is not
         * confused with a table whose layout is not ours to interpret. */
        int table_ok = table_layout_ok(m);
        flock(fd, LOCK_UN);
        printf("NOTFOUND key=%ld id=0 natt=0 size=0 table=%s\n",
               want_key, table_ok ? "ok" : "unknown-layout");
        close(fd);
        return 12;
    }
    int id = hit->id;
    int natt = (int) hit->natt;
    unsigned size = hit->size;

    /* F1 unlink guard, and the reason it comes before every other check: the segment FILE is named by the id, so
     * an id claimed by two used entries cannot be removed without destroying the other one. Refuse, name the
     * ambiguity, unlink nothing - not even on the half-torn path (that is the path the measured incident took). */
    int holders = count_holders(m, id);
    if (holders != 1) {
        printf("AMBIG key=%ld id=%d natt=%d size=%u holders=%d reason=ambiguous-id unlink-refused\n",
               want_key, id, natt, size, holders);
        fprintf(stderr, "PG-SHM-REAP AMBIG: id=%d is claimed by %d used entries, so seg.%d cannot be shown to belong to key=%ld alone - nothing was removed.\n",
                id, holders, id, want_key);
        flock(fd, LOCK_UN);
        close(fd);
        return 14;
    }

    /* BLOCKER 1 (CRITIC-PG-LOCAL-RECOVER finding 1): orphanhood is proven here or nowhere. The witness runs for
     * EVERY candidate, whatever natt reads - natt==0 is the normal state of a LIVE cluster's own recorded key on
     * this shim (shmdt decrements an arbitrary entry), so "natt==0 therefore free" was the hazard. The witness
     * runs while the flock is held; the lock is released before shmctl() because the shim takes the same flock
     * on its own fd, and flock() would deadlock this process on a second fd. */
    int live = live_owner_present(pgdata);
    if (live != 0) {
        printf("HELD key=%ld id=%d natt=%d size=%u live-owner=%d reason=%s\n", want_key, id, natt, size, live,
               live > 0 ? "postmaster-serves-this-pgdata" : "proc-unreadable");
        fprintf(stderr, "PG-SHM-REAP HELD: %s, so key=%ld is not proven orphaned and nothing was removed.\n",
                live > 0 ? "a live postmaster serves this data dir" : "/proc could not be read", want_key);
        flock(fd, LOCK_UN);
        close(fd);
        return 11;
    }
    if (flock(fd, LOCK_EX) == 0) {   /* the entry must still be the one the witness was run against */
        int unchanged = hit->used && (long) hit->key == want_key && hit->id == id && hit->size == size;
        flock(fd, LOCK_UN);
        if (!unchanged) {
            printf("HELD key=%ld id=%d natt=%d size=%u reason=table-changed\n", want_key, id, natt, size);
            close(fd);
            return 11;
        }
    }
    if (want_id >= 0 && (long) id != want_id) {
        printf("HELD key=%ld id=%d natt=%d size=%u reason=id-mismatch expected-id=%ld\n",
               want_key, id, natt, size, want_id);
        close(fd);
        return 11;
    }
    if (!seg_exists(id)) {
        if (clear_entry(fd, hit, id) != 0) { close(fd); return 1; }
        printf("REAPED key=%ld id=%d natt=%d size=%u half-torn=1 orphan-proof=no-live-postmaster-for:%s\n",
               want_key, id, natt, size, pgdata);
        close(fd);
        return 0;
    }
    errno = 0;
    if (shmctl(id, IPC_RMID, NULL) != 0) {
        printf("RMIDFAIL key=%ld id=%d natt=%d size=%u errno=%d (%s)\n",
               want_key, id, natt, size, errno, strerror(errno));
        if (want_id >= 0)
            fprintf(stderr, "PG-SHM-REAP MANUAL STEP: LD_PRELOAD=%s %s %ld %s %ld\n",
                    preload_hint(argv[0]), argv[0], want_key, pgdata, want_id);
        else
            fprintf(stderr, "PG-SHM-REAP MANUAL STEP: LD_PRELOAD=%s %s %ld %s\n",
                    preload_hint(argv[0]), argv[0], want_key, pgdata);
        close(fd);
        return 1;
    }
    if (clear_entry(fd, hit, id) != 0) { close(fd); return 1; }
    printf("REAPED key=%ld id=%d natt=%d size=%u orphan-proof=no-live-postmaster-for:%s\n",
           want_key, id, natt, size, pgdata);
    close(fd);
    return 0;
}

PG_SHM_REAP_EOF
  if install_staged "$tmp" "$src"; then rebuild=1; fi
  if [ "$rebuild" -eq 1 ] || [ ! -f "$bin" ]; then
    # Dependency order, same as build_shim: shim_layout_ready() has already installed and checked the header, and
    # -I"$ROOT" is what makes `#include "shim_layout.h"` resolve to it.
    gcc -O2 -I"$ROOT" -o "$bin" "$src" \
      || fail "cannot compile $bin (gcc is already required for shim.so)"
  fi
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

# BLOCKER 2 (CRITIC-PG-LOCAL-RECOVER finding 2): the "computed IPCKey" fallback is DELETED, not emended. What PG
# really records on postmaster.pid line 7 was measured (3123211 for $PGDATA); no djb2-family hash of the data-dir
# path produces it (the deleted code computed 36548486, a key the shim table never served, so the fallback always
# resolved to NOTFOUND while the docs promised it would rescue a lost pidfile). The honest version reads the key
# from PG's own record and KEEPS a copy of that record, so a missing pidfile still leaves a real recorded key -
# and says out loud when no record exists.
SHM_KEY_RECORD="$ROOT/pg-shm-keys"   # durable "<key> <segment-id> <utc>" lines, newest last

record_shm_key() {  # no args. Copies postmaster.pid line 7 (key + segment id) into SHM_KEY_RECORD so that losing
  # postmaster.pid does not leave orphan cleanup with no key at all. Called on every cleanup_stale - live cluster
  # or stale pidfile - and again after a successful `ensure`. Consecutive duplicates are skipped. It never fails
  # a caller: while the pidfile exists it is the primary source, and a data dir wiped together with its pidfile
  # and its record has no recoverable key from anywhere, which cleanup_stale names instead of guessing.
  local pidfile="$PGDATA/postmaster.pid" line key seg prev
  [ -f "$pidfile" ] || return 0
  line="$(read_pid_line "$pidfile" 7)"
  key="$(printf '%s' "$line" | awk '{print $1}')"
  seg="$(printf '%s' "$line" | awk '{print $2}')"
  is_whole_number "$key" || return 0
  prev="$(tail -n 1 "$SHM_KEY_RECORD" 2>/dev/null | awk '{print $1" "$2}')"   # compare key+id only, not the stamp
  [ "$prev" = "$key $seg" ] && return 0
  printf '%s %s %s\n' "$key" "$seg" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$SHM_KEY_RECORD" 2>/dev/null || return 0
}

recorded_shm_key() {  # echoes "<key> <segment-id>" from the newest usable record, or nothing at all.
  local line key seg
  [ -f "$SHM_KEY_RECORD" ] || return 0
  line="$(tail -n 1 "$SHM_KEY_RECORD" 2>/dev/null)"
  key="$(printf '%s' "$line" | awk '{print $1}')"
  seg="$(printf '%s' "$line" | awk '{print $2}')"
  is_whole_number "$key" || return 0
  printf '%s %s\n' "$key" "$seg"
}

cleanup_stale() {  # the idempotent pre-flight. Safe by construction: every branch either PROVES the orphanhood
  # (no live postmaster serves $PGDATA - checked in every branch, including the no-pidfile one) or refuses to act
  # and names why. Runs before any wait, and never reaps while a live postmaster serves $PGDATA. The key it may
  # free is always a key PostgreSQL itself recorded - never a derived guess.
  build_reap_helper
  local pidfile="$PGDATA/postmaster.pid"
  record_shm_key                        # keep what PG recorded, whether the cluster is live or the pidfile is stale
  if [ ! -f "$pidfile" ]; then
    # Finding 2, honest version: with no pidfile, the only key this script knows is the copy of PG's own record
    # made by record_shm_key. There is no computed fallback and no claim of one. The live check runs FIRST here -
    # it used to be skipped in this branch (pg-local.sh:549-552 at ac87517), which is how a directly-invoked reap
    # could have destroyed a live cluster's block.
    local live_pid
    if live_pid="$(pg_live_for_pgdata)"; then
      echo "PG NOTE: no postmaster.pid, but a live postmaster (pid $live_pid) serves $PGDATA - nothing reaped"
      return 0
    fi
    local rec key seg
    rec="$(recorded_shm_key)"
    if [ -n "$rec" ]; then
      key="${rec%% *}"; seg="${rec##* }"
      reap_pg_shm "$key" "key recorded earlier for $PGDATA (no pidfile; $SHM_KEY_RECORD)" "$seg"
    else
      echo "PG NOTE: no postmaster.pid and no record in $SHM_KEY_RECORD - the SysV key PostgreSQL used for $PGDATA is unknown, so no orphan can be identified automatically. If the start below dies on a stale shared-memory block: 'bash ${BASH_SOURCE[0]} shm-list' to see the shim's segments, then 'bash ${BASH_SOURCE[0]} reap-shm <key> <segment-id>' to free one (it refuses anything a live postmaster still serves)."
    fi
    # Orphanhood is proven in this branch as well (no pidfile AND the live witness found no postmaster for
    # $PGDATA), so the accumulated table is drained here too: the key of one dead postmaster is not the only
    # thing a crash leaves behind, and a full table is what makes the next start fail.
    reclaim_pg_shm
    return 0
  fi
  local pid datadir shmkey shmseg
  pid="$(read_pid_line "$pidfile" 1)"
  datadir="$(read_pid_line "$pidfile" 2)"
  # Last line: the SysV key of the postmaster's main block AND the segment id it maps to. PG18 records
  # "<key> <segment-id>" on this line and appends a trailing "ready" marker; take the two tokens of line 7,
  # whatever the layout is. Both are passed to the reaper: the id must agree with the table entry.
  shmkey="$(read_pid_line "$pidfile" 7 | awk '{print $1}')"
  shmseg="$(read_pid_line "$pidfile" 7 | awk '{print $2}')"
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
  # role_rc 0 (pid alive and really this postmaster - cannot happen with no live witness, kept defensive) refuses;
  # role_rc 1 (pid gone) is the stale case, handled below.
  if [ "$role_rc" -eq 0 ]; then
    echo "PG NOTE: pid $pid is alive as a postgres but no -D $PGDATA witness was found - leaving $pidfile in place"
    return 0
  fi
  # role_rc 1: the pid is gone AND no live postmaster serves $PGDATA - the segment the dead one left is a proven
  # orphan, and it must be gone before a fresh postmaster maps a block of its own. Only the recorded key is
  # touched; the helper re-checks live ownership and the recorded segment id before it removes anything.
  reap_pg_shm "$shmkey" "key recorded in stale $pidfile" "$shmseg"
  rm -f "$pidfile" && echo "PG NOTE: removed stale $pidfile (pid $pid is dead, no live postmaster serves $PGDATA)" \
    || fail "cannot remove stale $pidfile: remove it manually (no postgres -D $PGDATA is running), then re-run"
  # role_rc 1 plus no live witness also proves every OTHER entry of this table that no live postmaster claims is an
  # orphan: drain them so the crash that made this pidfile cannot also have filled the 64-slot table (F6).
  reclaim_pg_shm
}

run_reaper() {  # args: <key> [segment id]. Sets REAP_OUT (helper output) and REAP_RC (helper exit code).
  # Two globals on purpose: the caller needs both the machine line and the code, and the call must be repeatable.
  if [ -n "${2:-}" ] && is_whole_number "$2"; then
    REAP_OUT="$("$ROOT/pg-shm-reap" "$1" "$PGDATA" "$2" 2>&1)"; REAP_RC=$?
  else
    REAP_OUT="$("$ROOT/pg-shm-reap" "$1" "$PGDATA" 2>&1)"; REAP_RC=$?
  fi
}

reap_pg_shm() {  # args: <key> [human label] [segment id PG recorded for that key]. Empty key -> skip.
  # Frees ONLY a segment of THAT key in the shim's table, and only after the helper proves the orphanhood: the
  # live-owner witness runs whatever natt says (exit 11 when it cannot prove it), and a recorded segment id is
  # matched against the table entry. Keys not named are never looked at. rc 12 = no entry for the key = nothing
  # to do; rc 11 = the named HELD state; rc 1 = the helper's own failure, answered with the manual command the
  # helper itself printed rather than a second blind attempt.
  local key="$1" label="${2:-key $1}" segid="${3:-}" out rc line
  [ -z "$key" ] && return 0
  if ! is_whole_number "$key"; then
    echo "PG NOTE: $label is not a number ('$key') - cannot reap it; nothing else touched"
    return 0
  fi
  run_reaper "$key" "$segid"
  out="$REAP_OUT"; rc="$REAP_RC"; line="$(printf '%s\n' "$out" | head -1)"
  if [ "$rc" -eq 11 ] && [ -n "$segid" ] && printf '%s' "$line" | grep -q 'reason=id-mismatch'; then
    # The id PG recorded is no longer the id on the entry that carries this key. Under SHIM-F1 that is NOT the
    # old counter-rewind story (meta() no longer resets, and alloc_free_id never re-issues an id a used entry
    # holds): the recorded pair simply predates the entry now holding the key - the cluster was rebuilt after a
    # crash and the key was re-created with a freshly allocated id, or the table was written by a pre-F1 shim.
    # Orphanhood was already proven by the caller (dead pidfile pid AND no live postmaster serves $PGDATA), so
    # the same key is retried with the recorded-id agreement dropped; the key scoping and the live-owner witness
    # are unchanged, and the retry can still only ever answer HELD, AMBIG or REAPED for this one key.
    echo "PG NOTE: $label: recorded segment id $segid is not the id on the entry for this key - retrying the same key with no expected id (orphanhood already proven, live-owner check unchanged)"
    run_reaper "$key" ""
    out="$REAP_OUT"; rc="$REAP_RC"; line="$(printf '%s\n' "$out" | head -1)"
  fi
  case "$rc" in
    0)  echo "PG NOTE: orphaned SysV segment freed - $label: $line" ;;
    11) echo "PG NOTE: SysV segment HELD, orphanhood not proven - $label: $line (nothing removed, as required)" ;;
    12) : ;;  # no segment for this key: nothing to reap
    14) echo "PG NOTE: SysV segment id AMBIGUOUS - $label: $line (a duplicate id is held by more than one used entry, so unlinking seg.<id> would destroy an entry this reaper never examined; refused, nothing removed - run 'bash ${BASH_SOURCE[0]} shm-list' and repair the table by hand)" ;;
    1)  echo "PG NOTE: reaper failed - $label: $line"
        fail "orphaned SysV segment of $label cannot be freed automatically: run 'bash ${BASH_SOURCE[0]} reap-shm $key${segid:+ $segid}' by hand - it prints the helper's verdict and removes nothing unless no live postmaster serves $PGDATA" ;;
    *)  echo "PG NOTE: unexpected reaper rc=$rc - $label: $line" ;;
  esac
  return 0
}

# reclaim_pg_shm (SHIM-F1 / CRITIC-PG-LOCAL-RECOVER2 finding 6): drain the orphan entries a killed postmaster and
# its backends accumulated in the shim's 64-slot table. Without it the table fills up (measured: 56/64 slots and
# 20.5 MiB of natt=0 orphans with no reclaim path) and the next postmaster start fails with "No space left on
# device" - the outage this unit was opened for. It is called ONLY from a cleanup_stale branch that has already
# proved no live postmaster serves $PGDATA, and the helper now adds its own WHOLESALE guard (F-A,
# CRITIC-SHIM-F1-RECLAIM): before freeing anything it checks that no postgres-family process runs anywhere in the
# container, because a live cluster owns many segments and only one of them is recorded in its pidfile - so the
# bulk drain never runs while any cluster is live, and answering HELD against a served $PGDATA is guaranteed by
# that guard rather than by a per-entry match on the recorded pair. As a second layer it still skips the recorded
# (key, id) of every live cluster whose command line names a data dir, and still skips every entry whose id is
# claimed by more than one used entry. A failed drain never aborts the start: the single-key recovery above stands
# on its own, and the failure is named with the manual command that repeats the drain.
reclaim_pg_shm() {  # no args: $PGDATA is the orphanhood witness
  local out rc line
  out="$("$ROOT/pg-shm-reap" --reclaim "$PGDATA" 2>&1)"; rc=$?
  line="$(printf '%s\n' "$out" | grep -E '^(RECLAIMED|RECLAIM HELD)' | tail -1)"
  case "$rc" in
    0)  echo "PG NOTE: orphan drain - ${line:-no entries to drain}" ;;
    11) echo "PG NOTE: orphan drain skipped - ${line:-HELD} (nothing removed, as required)" ;;
    15) echo "PG NOTE: orphan drain HELD - a postgres-family process is running in this container, and a live cluster's segments are not enumerable from its pidfile; ${line:-RECLAIM HELD} (stop every cluster, then run 'bash ${BASH_SOURCE[0]} reclaim-shm'; the single-key recovery above is unaffected)" ;;
    *)  echo "PG NOTE: orphan drain FAILED rc=$rc - ${line:-no result line} (single-key recovery above stands on its own; run 'bash ${BASH_SOURCE[0]} reclaim-shm' by hand)" ;;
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
    record_shm_key                   # the key+segment id this running postmaster recorded is kept for later crashes
    echo "PG UP 127.0.0.1:$PGPORT" ;;
  run)
    build_shim && init_cluster
    exec runuser -u pgtest -- "$PGBIN/postgres" -D "$PGDATA" -p "$PGPORT" \
      -c listen_addresses=127.0.0.1 -c dynamic_shared_memory_type=sysv \
      -c max_wal_senders=0 -c max_parallel_workers=0 -c shared_buffers=32MB ;;
  reap-shm)  # manual orphan free, <key> [segment-id]: the SAME proof the automatic path requires (live-owner
             # witness scoped to -D $PGDATA, recorded-id agreement), so running it against a live cluster is safe:
             # it answers HELD and removes nothing. Exit code is the helper's (0 reaped, 11 held, 12 not found).
    shift
    [ $# -ge 1 ] || { echo "usage: pg-local.sh reap-shm <key> [segment-id]"; exit 2; }
    build_reap_helper
    "$ROOT/pg-shm-reap" "$1" "$PGDATA" ${2:+"$2"}
    ;;
  shm-list)  # read-only dump of the shim's segment table (key id natt size per entry): what the manual path needs
    build_reap_helper
    "$ROOT/pg-shm-reap" --list
    ;;
  shim-dir)  # print the shim's RUNTIME table directory (F-D/F-E): the one place that knows it is shim_layout.h,
             # so anything that has to clear stale segments asks this script instead of hard-coding a second copy
             # of the path (a fixture that wiped /tmp/sysvshm after the relocation would have cleared nothing).
    build_shim
    printf '%s\n' "$SHIM_VAR_DIR" ;;
  reclaim-shm)  # manual orphan drain (SHIM-F1/F6, F-A-repaired): the drain is WHOLESALE-REFUSING - it first checks
                # that no postgres-family process runs anywhere in the container, because a live cluster owns many
                # shim segments while its pidfile records only one (key, id); protecting the recorded pairs is what
                # destroyed 2 of 3 segments of a healthy cluster in CRITIC-SHIM-F1-RECLAIM F-A. Answer is
                # `RECLAIM HELD ... reason=live-postmaster-present-in-container`, freed=0, rc 15, nothing freed.
                # Only with zero postgres processes does it drain: every entry no live claim covers, ambiguous-id
                # entries always skipped. Exit 0 drained, 11 HELD (witness unreadable/unresolved), 15 HELD (a
                # cluster is up), 13 unknown layout, 1 a named per-entry failure.
    build_reap_helper
    "$ROOT/pg-shm-reap" --reclaim "$PGDATA"
    ;;
  stop)
    runuser -u pgtest -- "$PGBIN/pg_ctl" -D "$PGDATA" stop -m fast ;;
  dsn)
    echo "postgres://${PGSCRATCH_ROLE}@127.0.0.1:${PGPORT}/${PGSCRATCH_DB}" ;;
  sql)
    shift; runuser -u "$PGADMIN_ROLE" -- "$PGBIN/psql" -h 127.0.0.1 -p "$PGPORT" -d "$PGSCRATCH_DB" -c "$*" ;;
  *)
    echo "usage: pg-local.sh {status|init|ensure|run|stop|reap-shm|shm-list|shim-dir|reclaim-shm|dsn|sql}" ; exit 2 ;;
esac
