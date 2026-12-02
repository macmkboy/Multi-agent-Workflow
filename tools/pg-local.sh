#!/usr/bin/env bash
# Canonical local PostgreSQL for this harness: Postgres 18.7 running inside the
# proot workspace via a file-backed SysV IPC shim (this container returns ENOSYS
# for shmget/semget and cannot create /dev/shm). Durable locations only - never
# /tmp, which gets wiped between sessions.
#
#   status  : is the cluster ACCEPTING connections? (pg_isready - not merely a listening port)
#   init    : build shim + initdb cluster (idempotent)
#   ensure  : clear stale crash state (postmaster.pid + $PGDATA's orphaned SysV segment, and ONLY after proving
#             that no live postmaster serves $PGDATA - the shim's natt is never evidence, see the reaper below)
#             if the last postmaster was unclean-killed, init if needed, start if down, wait for ACCEPTING
#             (bounded), then create the scratch role/db and name any provisioning failure  <- keepalive entry
#   run     : run the postmaster in the foreground (use with a persistent background task)
#   stop    : stop the cluster
#   reap-shm: <key> [segment-id] - free one orphaned SysV segment of THIS data dir by hand, under exactly the
#             same live-owner proof, so it is safe to run while the cluster is up (it refuses rather than removes)
#   shm-list: print the shim's segment table (key id size natt) read-only - what the manual path needs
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
# - same struct, same directory, read under the same flock - to find $PGDATA's key and its entry. The heredoc
# below is the SINGLE source of truth for this helper: the durable copy next to shim.c is recreated from it when
# the durable tree was wiped or when the script is newer than it, and the binary is rebuilt whenever either
# source is newer than the binary - a binary older than the text that generated it is a silent divergence
# between what is shipped and what runs. Idempotent: when both stamps say the binary is current, nothing is
# written and nothing is compiled. gcc is already required for shim.so - no new dependency.
build_reap_helper() {
  local src="$ROOT/pg-shm-reap.c" bin="$ROOT/pg-shm-reap" self="${BASH_SOURCE[0]}"
  if [ -f "$bin" ] && [ -f "$src" ] && [ ! "$src" -nt "$bin" ] && [ ! "$self" -nt "$src" ]; then
    return 0
  fi
  if [ ! -f "$src" ] || [ "$self" -nt "$src" ]; then   # durable copy missing, or the script that embeds it is newer
    cat > "$src" <<'PG_SHM_REAP_EOF'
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
 *   - only a key named on the command line may be touched; every other entry is left alone;
 *   - ORPHANHOOD MUST BE PROVEN, and `natt` is never the proof (CRITIC-PG-LOCAL-RECOVER finding 1, blocker). The
 *     shim's attach counter is never decremented when an attaching process dies (it has no exit hook) AND shmdt()
 *     decrements the counter of an ARBITRARY entry (shim.c:126-131 takes the first entry with natt > 0), so a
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
 * Usage: pg-shm-reap <key> <pgdata> [expected_seg_id]   (LD_PRELOAD=$ROOT/shim.so)
 *        pg-shm-reap --list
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

#define SHIM_DIR "/tmp/sysvshm"
#define META_PATH "/tmp/sysvshm/.meta"
#define MAXIPC 64
#define META_SIZE 4096

/* Mirror of the entry/meta layout in /workspace/.tools/sysvshm/shim.c. CRITIC-PG-LOCAL-RECOVER finding 6 is
 * right that this duplication is the weak point, so the mirror is validated at run time instead of trusted:
 * table_layout_ok() checks what a valid table must satisfy - a positive id counter, and every used entry
 * carrying a positive id and a non-zero size. An id counter ABOVE MAXIPC is deliberately NOT treated as a
 * foreign layout: next_shm_id is a monotonic id counter, not a slot index, so a long-lived table legitimately
 * passes MAXIPC (measured on this host: next_shm_id=66 with 21 entries in 64 slots), and shim.c then resets it
 * to 1 on the next load, which is why entry ids are not monotonic here. */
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

static int table_layout_ok(const struct meta *m) {  /* 0 when the table cannot be this shim's */
    if (m->next_shm_id <= 0) return 0;   /* zeroed header: a fresh or foreign table */
    for (int i = 0; i < MAXIPC; i++) {
        if (!m->shm[i].used) continue;
        if (m->shm[i].id <= 0 || m->shm[i].size == 0) return 0;
    }
    return 1;
    /* Deliberately no upper bound on entry ids: shim.c meta() resets next_shm_id to 1 whenever it loads a
     * table whose counter has passed MAXIPC, so ids are not monotonic across resets and an entry id above the
     * current counter is normal here (measured: ids up to 65 with next_shm_id back to 7). Flagging that would
     * be a false alarm, not a safety net. */
}

static int seg_exists(int id) {
    char path[256];
    snprintf(path, sizeof path, "%s/seg.%d", SHIM_DIR, id);
    return access(path, F_OK) == 0;
}

/* The ONE live-owner witness, and why it is the only one that exists here (CRITIC-PG-LOCAL-RECOVER findings
 * 1, 3 and 5): the shim's natt is unusable (never decremented when an attacher dies, and decremented for an
 * ARBITRARY entry by shmdt), /proc/<pid>/maps does not expose the shim's mappings under proot, and the shim has
 * no PID registry - `pids.<id>` was documented but never written, so the claim is deleted rather than faked.
 * What is left is a postgres-family process whose cmdline serves THIS data dir. */
static int comm_is_postgres(const char *dname) {  /* comm is the executable's basename: postgres, or postmaster (<=PG9 era) */
    char path[256], comm[64];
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
    char path[256], buf[4096];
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
    flock(fd, LOCK_UN);
    close(fd);
    printf("LIST entries=%d table=%s\n", n, table_ok ? "ok" : "unknown-layout");
    return table_ok ? 0 : 13;
}

int main(int argc, char **argv) {
    if (argc == 2 && strcmp(argv[1], "--list") == 0) return list_table();
    if (argc < 3 || argc > 4) {
        fprintf(stderr, "usage: pg-shm-reap <key> <pgdata> [expected_seg_id] | pg-shm-reap --list\n");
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
            fprintf(stderr, "PG-SHM-REAP MANUAL STEP: LD_PRELOAD=%s/shim.so %s %ld %s %ld\n",
                    SHIM_DIR, argv[0], want_key, pgdata, want_id);
        else
            fprintf(stderr, "PG-SHM-REAP MANUAL STEP: LD_PRELOAD=%s/shim.so %s %ld %s\n",
                    SHIM_DIR, argv[0], want_key, pgdata);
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
  fi
  gcc -O2 -o "$bin" "$src" \
    || fail "cannot compile $bin (gcc is already required for shim.so)"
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
    # The id PG recorded is no longer the id on the entry that carries this key. That is expected bookkeeping
    # drift, not evidence of a live owner: shim.c meta() resets its id counter to 1 whenever it loads a table
    # whose counter passed MAXIPC, so ids are re-issued (measured: ids 2-6 alongside ids up to 65). Orphanhood
    # was already proven by the caller (dead pidfile pid AND no live postmaster serves $PGDATA), so the same
    # key is retried with no expected id - the live-owner witness and the key scoping are unchanged.
    echo "PG NOTE: $label: recorded segment id $segid is not the id on the entry for this key - retrying the same key with no expected id (orphanhood already proven, live-owner check unchanged)"
    run_reaper "$key" ""
    out="$REAP_OUT"; rc="$REAP_RC"; line="$(printf '%s\n' "$out" | head -1)"
  fi
  case "$rc" in
    0)  echo "PG NOTE: orphaned SysV segment freed - $label: $line" ;;
    11) echo "PG NOTE: SysV segment HELD, orphanhood not proven - $label: $line (nothing removed, as required)" ;;
    12) : ;;  # no segment for this key: nothing to reap
    1)  echo "PG NOTE: reaper failed - $label: $line"
        fail "orphaned SysV segment of $label cannot be freed automatically: run 'bash ${BASH_SOURCE[0]} reap-shm $key${segid:+ $segid}' by hand - it prints the helper's verdict and removes nothing unless no live postmaster serves $PGDATA" ;;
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
  stop)
    runuser -u pgtest -- "$PGBIN/pg_ctl" -D "$PGDATA" stop -m fast ;;
  dsn)
    echo "postgres://${PGSCRATCH_ROLE}@127.0.0.1:${PGPORT}/${PGSCRATCH_DB}" ;;
  sql)
    shift; runuser -u "$PGADMIN_ROLE" -- "$PGBIN/psql" -h 127.0.0.1 -p "$PGPORT" -d "$PGSCRATCH_DB" -c "$*" ;;
  *)
    echo "usage: pg-local.sh {status|init|ensure|run|stop|dsn|sql}" ; exit 2 ;;
esac
