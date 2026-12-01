# TOOLS-GATE4R — repair unit (CRITIC-TOOLS-GATE4 finding 1 BLOCKER + findings 2-3 warns)

Run id: `20261201-equityscout-tdd-replication`. Started 2026-12-01 ~20:15Z. Base HEAD `2fc4524`
(`bc12eee` = the GATE4 poll build, committed, NOT pushed, failed review). No commits, no pushes by this unit.

## What the blocker was

`ensure` treated readiness as "the TCP port answers" and then ran the scratch role/db provisioning on that
signal with its exit status discarded: `if wait_for_ready; then ensure_db; echo "PG UP"`. Inside the real
2.7-15.9 s listening->accepting gap every statement is rejected with `FATAL: the database system is starting
up` (SQLSTATE 57P03), yet `ensure` printed `PG UP` / rc 0. Provisioning that never happened, reported as
success. Status: **FIXED in code (below), verification in progress.**

## Diff 1 — tools/pg-local.sh (141 +, 36 -) : readiness semantics, rc handling, clamp, knob guard

New constants block:

```
 PGPORT=5433
+PGADMIN_ROLE=pgtest          # initdb superuser of this cluster (Postgres refuses uid 0)
+PGSCRATCH_ROLE=clinic        # the harness scratch identity, same literals as the DSN below
+PGSCRATCH_DB=clinic_test
 PG_READY_TIMEOUT_S="${PG_READY_TIMEOUT_S:-60}"   # whole seconds: ONE shared budget for both readiness polls
 PG_READY_POLL_S="${PG_READY_POLL_S:-0.5}"        # seconds between probes (fractional allowed)
+GATE_WARM_TIMEOUT_S="${GATE_WARM_TIMEOUT_S:-90}"   # mirrors tools/check.sh:91
+PG_READY_HEADROOM_S="${PG_READY_HEADROOM_S:-10}"   # the budget has to finish this far inside the gate's kill
```

Strong predicate + two-stage bounded wait replacing the single `wait_for_ready`:

```
+pg_accepting() {  # pg_isready rc 0 == the postmaster ACCEPTS connections; rc 1 (rejecting, e.g. FATAL 57P03
+                  # during recovery) and rc 2 (no response, e.g. a TCP listener that is not Postgres) are NOT ready.
+  pg_isready -q -t 2 -h 127.0.0.1 -p "$PGPORT" -U "$PGADMIN_ROLE" -d postgres >/dev/null 2>&1
+}
-wait_for_ready() {  # ... local deadline=$(( SECONDS + PG_READY_TIMEOUT_S )); while ! port_alive; do
-  if [ "$SECONDS" -ge "$deadline" ]; then return 1; fi; sleep "$PG_READY_POLL_S"; done
-}
+wait_port_alive() {    # stage 1: the listen socket answers. Shares READY_DEADLINE with stage 2.
+  while ! port_alive; do poll_sleep || return 1; done
+}
+wait_pg_accepting() {  # stage 2: the postmaster answers startup packets, so the provisioning SQL can run.
+  while ! pg_accepting; do poll_sleep || return 1; done
+}
```

The clamp (finding 2) — one shared budget, `sleep min(PG_READY_POLL_S, time left)`, never past the deadline:

```
+poll_sleep() {
+  local nap=$(( READY_DEADLINE - SECONDS ))
+  [ "$nap" -le 0 ] && return 1
+  if [ "$PG_READY_POLL_WHOLE" -ge "$nap" ]; then sleep "$nap"; else sleep "$PG_READY_POLL_S"; fi
+  return 0
+}
```
`PG_READY_POLL_WHOLE="${PG_READY_POLL_S%%.*}"` is the integer part, so the min needs no float arithmetic: if the
interval's whole-second part is already >= the time left, `sleep $nap` is the smaller wait; otherwise the
interval cannot overshoot the deadline. Stage 1 and stage 2 draw from ONE `READY_DEADLINE`, so the two polls
together cannot exceed `PG_READY_TIMEOUT_S` (a per-stage budget of 60 s each would have allowed 120 s and been
killed by the gate's 90 s `timeout`).

Knob validation + cap (findings 2 and 5):

```
+ready_budget() {   # every bad knob is a NAMED failure, not a `set -u` / "integer expression expected" crash
+  is_whole_number "$PG_READY_TIMEOUT_S"   || fail "PG_READY_TIMEOUT_S='...' is not a whole number of seconds"
+  is_whole_number "$GATE_WARM_TIMEOUT_S"  || fail "GATE_WARM_TIMEOUT_S='...' is not a whole number of seconds"
+  is_whole_number "$PG_READY_HEADROOM_S"  || fail "PG_READY_HEADROOM_S='...' is not a whole number of seconds"
+  is_positive_number "$PG_READY_POLL_S"   || fail "PG_READY_POLL_S='...' is not a positive number of seconds (0 would spin)"
+  local cap=$(( GATE_WARM_TIMEOUT_S - PG_READY_HEADROOM_S ))
+  [ "$cap" -ge 1 ] || fail "the readiness cap is ${cap}s: ..."
+  if [ "$PG_READY_TIMEOUT_S" -gt "$cap" ]; then
+    echo "PG NOTE: PG_READY_TIMEOUT_S=... clamped to ${cap}s (gate warm timeout ... minus ... headroom)"
+    PG_READY_TIMEOUT_S="$cap"
+  fi
+  PG_READY_POLL_WHOLE="${PG_READY_POLL_S%%.*}"
+  READY_DEADLINE=$(( SECONDS + PG_READY_TIMEOUT_S ))
+}
+fail() { echo "PG FAILED: $*"; exit 1; }   # one named failure shape for the whole script
```

Provisioning now reports and returns its own rc (finding 1, gate 4 at a DB boundary):

```
-ensure_db() {  psql -tAc "...pg_roles..." | grep -q 1 || psql -c "CREATE ROLE clinic LOGIN;" >/dev/null
-              psql -tAc "...pg_database..." | grep -q 1 || psql -c "CREATE DATABASE ...;" >/dev/null }
+admin_sql() {  # one arg: exactly ONE statement, in its own psql call. The rc is reported, never discarded.
+  out="$(runuser -u "$PGADMIN_ROLE" -- "$PGBIN/psql" ... -q -c "$sql" 2>&1)"; rc=$?
+  if [ "$rc" -ne 0 ]; then echo "  provision statement failed (psql rc=$rc): $sql"
+                         printf '%s\n' "$out" | sed 's/^/    psql| /'; fi
+  return "$rc"
+}
+pg_object_exists() { ... -tAc "$1" 2>/dev/null | grep -q 1; }
+ensure_role()      { pg_object_exists "SELECT 1 FROM pg_roles WHERE rolname='...'" && return 0; admin_sql "CREATE ROLE ... LOGIN;"; }
+ensure_database()  { pg_object_exists "SELECT 1 FROM pg_database WHERE datname='...'" && return 0; admin_sql "CREATE DATABASE ... OWNER ...;"; }
+ensure_db()        { ensure_role || return 1; ensure_database || return 1; }
```

`ensure` wiring — stage 1, stage 2, then provisioning, and the rc of each stage is acted on:

```
   ensure)
+    ready_budget
+    build_shim && init_cluster || fail "cannot build the SysV shim or initialise $PGDATA (see $PGDATA/pg.log)"
+    if ! pg_accepting; then                 # already accepting = ONE probe, no sleep, no second postmaster
+      port_alive || start_detached
+      wait_port_alive   || fail "127.0.0.1:$PGPORT never opened its listen socket within ${PG_READY_TIMEOUT_S}s (see $PGDATA/pg.log)"
+      wait_pg_accepting || fail "127.0.0.1:$PGPORT listens but pg_isready never reported accepting connections within ${PG_READY_TIMEOUT_S}s: the cluster is not usable for SQL (see $PGDATA/pg.log)"
+    fi
+    ensure_db || fail "127.0.0.1:$PGPORT is accepting but role 'clinic' / database 'clinic_test' provisioning FAILED above - scratch identity not created (see $PGDATA/pg.log)"
+    echo "PG UP 127.0.0.1:$PGPORT" ;;
```

`status` now answers the question the header claims (finding 1's third leg: the gate confirmed readiness with
the same weak probe), and `dsn`/`sql` read the named constants instead of repeating the literals:

```
   status)
-    if port_alive; then echo "PG UP ..."; else echo "PG DOWN ..."; fi ;;
+    if pg_accepting; then echo "PG UP 127.0.0.1:$PGPORT"
+    elif port_alive; then echo "PG STARTING 127.0.0.1:$PGPORT (listen socket open, pg_isready: not accepting connections)"
+    else echo "PG DOWN 127.0.0.1:$PGPORT"; fi ;;
   dsn)  echo "postgres://${PGSCRATCH_ROLE}@127.0.0.1:${PGPORT}/${PGSCRATCH_DB}" ;;
   sql)  ... -d "$PGSCRATCH_DB" ...
```
`check.sh` greps `*"PG UP"*` only, so the new third state reads as "not confirmed", which is the truth.

Header doc added (listening vs accepting, the 57P03 gap, repo convention `bootstrap-tdd.sh:454`,
`fixtures/db_existence.sh:22`); `start_detached`'s comment now names the two wait stages.
`bash -n`: clean on all eight shell files (tools/*.sh + tools/fixtures/*.sh).

## Diff 2 — tools/check.sh (comment only, 10 -> 12 lines)

The comment that overclaimed is replaced by what the code now does. Removed: "ROOT CAUSE NOW FIXED IN
pg-local.sh ... returning as soon as the PORT ANSWERS ... confirmed with `status` rather than trusting
ensure's message". Added: the listening-vs-accepting distinction, the pg_isready gate before any SQL, the
acted-on `ensure_db` rc, the single clamped budget, and the note that the `status` confirmation is now the
same pg_isready predicate instead of a raw connect. `WARM_MAX_ATTEMPTS=4 / WARM_TIMEOUT_S=90 /
WARM_RETRY_SLEEP_S=10` and `warm_scratch_attempt`/`warm_scratch_cluster` are untouched: the 4 x 90 s retry
stays as defense-in-depth. Verified comment-only: `git diff -- tools/check.sh | grep '^[+-]' | grep -v '^[+-][+-][+-]' | grep -vE '^[+-]\s*#'` is empty.

## Diff 3 — docs to match reality

- `tools/bootstrap-tdd-README.md:289` — "runs `pg-local.sh ensure` once" -> "runs `pg-local.sh ensure`
  (idempotent, bounded, retried as below)": the stage makes up to 4 attempts, so "once" was false.
- `tools/bootstrap-tdd-README.md:299-303` — the stale claim that pg-local.sh "still waits a fixed `sleep 4`
  and then makes ONE `port_alive` probe" and that the root cause "belongs in a follow-up" is replaced by the
  real behaviour: bounded `port_alive` poll, then a `pg_isready` ACCEPTING gate before any SQL, one shared
  clamped budget that ends inside the gate's 90 s, and a provision failure reported as `PG FAILED`, never
  `PG UP`; the 4 x 90 s retry is labelled defense-in-depth, not the fix.
- `knowledge/local-postgres.md:24-26` — `status` is documented as the accepting predicate
  (`PG UP` / `PG STARTING` / `PG DOWN`) and `ensure` as "wait until ACCEPTING + create role/db, a failed
  provision is a named failure". Needed because this unit changed `status`'s predicate (see the `status`
  hunk in Diff 1); the third state is diagnostic and `check.sh`'s `*"PG UP"*` match treats it as not confirmed.
- Not touched, as instructed: `tools/fixtures/fixture_lib.sh`. No test assertion edited.

## Test log (dummy ports only; the 5433 scratch cluster is NOT bound, stopped or restarted by this unit)

Harness: `/workspace/_gate4r/` — verbatim copies of `tools/pg-local.sh` with only `PGDATA=` and `PGPORT=`
changed (`diff` proved: 2 lines for `pgr.sh`; `pgc.sh` adds exactly 4 counter lines `echo P|A|D|S >> "$CNT"`
at the head of `port_alive` / `pg_accepting` / `ensure_db` / `start_detached`), plus `pgold.sh` = the
pre-image `git show 2fc4524:tools/pg-local.sh` and a `stub.py` TCP listener that accepts and closes without
speaking any Postgres protocol. No 5433 involvement. Harness lives outside the repo tree.

### T-A  BLOCKER PROOF: TCP answers, is not Postgres -> no false "PG UP" (dummy 127.0.0.1:5491/5492)

A/B against the same dummy, `PG_READY_TIMEOUT_S=6 PG_READY_POLL_S=1`:

```
OLD (HEAD 2fc4524):  4x "psql: error: connection to server at 127.0.0.1, port 5491 failed:
                       server closed the connection unexpectedly"
                     PG UP 127.0.0.1:5491            OLD rc=0   elapsed 8087 ms   <- the blocker
NEW (TOOLS-GATE4R):  PG FAILED: 127.0.0.1:5491 listens but pg_isready never reported accepting
                     connections within 6s: the cluster is not usable for SQL (see .../pg.log)
                     NEW rc=1   elapsed 6200 ms      <- no "PG UP" anywhere
INSTRUMENTED:        rc=1  elapsed 6170 ms  PROBES=2 ACCEPT=5 ENSURE_DB_CALLS=0 STARTS=0
```
- `pg_isready -q -t 2 -h 127.0.0.1 -p 5492 -U pgtest -d postgres` -> rc=2, `no response`: the strong
  predicate really does separate "a socket that answers" from "a postmaster that takes connections".
- `ENSURE_DB_CALLS=0`: with the fix the provisioning SQL is never even attempted against a target that is
  not accepting, so a `PG UP` cannot be printed over failed provisioning. `STARTS=0`: the dummy's listening
  socket correctly prevented a second postmaster. `PROBES=2` = the `port_alive` pre-check plus stage 1's
  first probe (stage 1 then succeeded; stage 2 did the 5 `pg_accepting` probes).
- First A run measured 31 s end-to-end only because `init_cluster` did a real `initdb` for the harness
  PGDATA inside that invocation; the bounded WAIT itself is the 6.2 s figure above (bound 6 s + one probe
  cost of ~1.2 s; the clamp caps the sleeping, a probe already in flight is the residual).

### T-B  a target that becomes pg_isready-ready -> ensure provisions for real and prints PG UP (rc 0)

Actor: a real Postgres 18.7 cluster of the harness's own (`PGDATA=/workspace/_gate4r/pgd5496`, dummy
**port 5496**, never 5433), cold: `initdb` + start inside one invocation, stopped again at the end of the
same invocation. Harness `tB.sh`: `pgb.sh` = `pgr.sh` with only PGDATA/PGPORT changed (`bash -n` clean).

```
== B1 cold ensure (real initdb + start + wait + provision) ==
PG UP 127.0.0.1:5496
B1 ensure rc=0 elapsed=15454ms
== B2 is the scratch identity REALLY there? ==
clinic                                          role rc=0
clinic_test owner=clinic                        db rc=0
clinic@clinic_test                              connect-as-scratch rc=0
```
- The acceptance gate did not merely print success: the role `clinic` exists, the database `clinic_test`
  exists with `owner=clinic`, and a session as `clinic` against `clinic_test` reports `clinic@clinic_test`.
  That is the case the blocker made impossible to trust (first boot of a freshly `initdb`'d cluster, where
  the identity does not exist yet).
- `grep -c "the database system is starting up" pgd5496/pg.log` -> **0** for this boot: a fresh cluster has
  no WAL to replay, so its listening->accepting gap is negligible and no probe was rejected. The 2.7-15.9 s
  gap belongs to a cluster that must recover after a kill; T-A is what proves the gate holds there.

### T-C  already-listening + accepting fast path -> PG UP, ONE probe, no second postmaster

Same live cluster, instrumented copy `pgc2.sh` (PGDATA/PGPORT only + the 4 counter lines):

```
PG UP 127.0.0.1:5496
C ensure rc=0 elapsed=872ms  PROBES=0 ACCEPT=1 ENSURE_DB_CALLS=1 STARTS=0
```
- `ACCEPT=1, PROBES=0`: an already-accepting cluster is served by the single `pg_accepting` guard and pays
  no `port_alive` probe and no sleep at all — the old `ensure` paid two `port_alive` probes
  (CRITIC-TOOLS-GATE4 finding 4) and the claim "already-up costs one probe" is now true of the whole `ensure`
  path, not just of the wait function.
- `STARTS=0`: no second postmaster is ever launched for a cluster that is already up (gate 12 idempotency).
- `status` against the same accepting cluster: `PG UP 127.0.0.1:5496` (rc 0); after `pgctl stop`: `PG DOWN`.
- Clean stop: `waiting for server to shut down.... done / server stopped`, `stop rc=0`, `PG DOWN` after.
  No postgres process for this PGDATA remained. (One harness line — `pkill -f "postgres -D <temp pgdata>"` —
  matched the harness's own command line instead of a postgres and reported `pkill: write error: Function not
  implemented`; it killed nothing, and `ps` over port 5496 afterwards is empty. Recorded, not hidden.)

### T-D  the clamp, the knob guard, the cap (target 127.0.0.1:5497 is deliberately never bound)

Harness `tD.sh`: `pgclamp.sh` = the shipped code with PGDATA/PGPORT changed, the 4 counters, and
`start_detached`'s `nohup setsid ... &` block replaced by a stand-in echo (no postmaster is launched for a
never-listening target); `pgoldclamp.sh` = the same stand-in applied to the `2fc4524` pre-image for the A/B.
`diff` shows exactly those lines. `bash -n` clean on both.

```
D1  PG_READY_TIMEOUT_S=3 PG_READY_POLL_S=10, target never listens
    NEW  PG FAILED: 127.0.0.1:5497 never opened its listen socket within 3s   rc=1  wall 8257 ms
         sleeping done inside the bound: one clamped `sleep 3`, then nap<=0 -> return 1; counters A P S N P
    OLD  PG FAILED: 127.0.0.1:5497 never answered within 3s                   rc=1  wall 13806 ms
         <- finding 2 baseline: the same 3 s bound slept the full 10 s poll interval, twice over
D2  PG_READY_TIMEOUT_S=3 PG_READY_POLL_S=0.5 (shipped fractional poll): rc=1, wall 5882 ms, probes=2
D3  malformed knobs -> NAMED failure, rc 1, no bash crash (grep for "unbound variable" /
    "integer expression expected" / "syntax error" over the captured output: clean in every case):
      PG_READY_TIMEOUT_S=abc  -> PG FAILED: PG_READY_TIMEOUT_S='abc' is not a whole number of seconds   (216 ms)
      PG_READY_TIMEOUT_S=1.5  -> PG FAILED: ... is not a whole number of seconds                        (108 ms)
      PG_READY_TIMEOUT_S=-4   -> PG FAILED: ... is not a whole number of seconds                        (209 ms)
      PG_READY_POLL_S=0       -> PG FAILED: PG_READY_POLL_S='0' is not a positive number of seconds (0 would spin)
      PG_READY_POLL_S=1.2.3   -> PG FAILED: ... is not a positive number of seconds (0 would spin)      (661 ms)
      PG_READY_POLL_S=abc     -> PG FAILED: ... is not a positive number of seconds (0 would spin)      (537 ms)
      PG_READY_HEADROOM_S=x   -> PG FAILED: PG_READY_HEADROOM_S='x' is not a whole number of seconds    (367 ms)
      GATE_WARM_TIMEOUT_S=9o  -> PG FAILED: GATE_WARM_TIMEOUT_S='9o' is not a whole number of seconds   (355 ms)
      (every one rejects before a probe is spent, i.e. < 1 s; CRITIC-TOOLS-GATE4 finding 5 asked for exactly this)
D4  cap + announcement:
      PG_READY_TIMEOUT_S=200 GATE_WARM_TIMEOUT_S=6 PG_READY_HEADROOM_S=2
        -> PG NOTE: PG_READY_TIMEOUT_S=200 clamped to 4s (gate warm timeout 6s minus 2s headroom)
        -> PG FAILED: ... never opened its listen socket within 4s   rc=1
      PG_READY_TIMEOUT_S=90  == tools/check.sh WARM_TIMEOUT_S=90  (the critic's finding-2 case)
        -> PG NOTE: PG_READY_TIMEOUT_S=90 clamped to 80s (gate warm timeout 90s minus 10s headroom)
```

Probe cost, measured on this host so the wall numbers above are interpretable (5 calls each, dead port):
`port_alive` python3 = 4139 ms (~0.83 s/call), `pg_isready -t 2` = 3104 ms (~0.62 s/call), and a bash
`/dev/tcp` probe would be 99 ms. **The bound governs the waiting (the sleeps), which the clamp keeps inside
`PG_READY_TIMEOUT_S`; a probe already in flight still costs its own ~0.6-0.8 s**, so wall = bound + probes
(3 s -> 8.3 s here, 6 s -> 6.2 s in T-A where the poll was 1 s and the listener answered at once). Worst
case with the default knobs is ~60 s of waiting + ~3 s of probes + (first boot only) `initdb`, against the
gate's 90 s per-attempt `timeout` — T-B's full cold boot including a real `initdb` was 15.4 s. Named
follow-up, deliberately NOT done here (out of this unit's stated fix): replace `port_alive`'s python3 with
the bash `/dev/tcp` builtin, ~40x cheaper per probe, which would tighten the wall figure to near the bound.

## Closing — what the unit now guarantees

1. **Listening no longer gates SQL.** `ensure` stages: `pg_accepting` fast-path guard -> `wait_port_alive`
   (stage 1, the listen socket) -> `wait_pg_accepting` (stage 2, `pg_isready` rc 0 = accepting connections)
   -> only then `ensure_db`. A target that answers TCP but is not a usable Postgres reaches a NAMED failure
   and exit 1 with **zero** provisioning attempts (T-A `ENSURE_DB_CALLS=0`), which is exactly the false
   `PG UP` the critic reproduced at HEAD `bc12eee`.
2. **`ensure_db`'s rc is acted on.** Split into `admin_sql` / `pg_object_exists` / `ensure_role` /
   `ensure_database` / `ensure_db`; each statement runs in its own psql call, prints its own failure with
   `psql rc=`, and a failed provision ends as
   `PG FAILED: ... is accepting but role 'clinic' / database 'clinic_test' provisioning FAILED ... - scratch
   identity not created` + exit 1. `PG UP` is printed only after provisioning returned 0. Where it says
   `PG UP`, the identity verifiably exists (T-B: role, database with `owner=clinic`, and a live session as
   `clinic@clinic_test`).
3. **One bounded, clamped budget that ends inside the gate.** Both polls share `READY_DEADLINE`
   (`PG_READY_TIMEOUT_S`, default 60 s, cap `GATE_WARM_TIMEOUT_S - PG_READY_HEADROOM_S` = 80 s) and every
   sleep is `min(PG_READY_POLL_S, seconds left)`; `poll_sleep` returns 1 the moment `deadline - SECONDS <= 0`.
   A 3 s bound with a 10 s poll now sleeps 3 s (8.3 s wall, 13.8 s in the pre-image) and a knob of 90 s is
   announced-clamped to 80 s. Knobs are numeric-validated first, so a bad value is a named line, not a
   `set -u` / "integer expression expected" crash.
4. **Every failure is one named shape** (`fail()`): no bare bash error, no silent catch, no unbounded wait;
   each message names the target, the stage that failed, the bound, and the log path.
5. **Docs match code** (Diff 3), `status` reports the predicate it claims (accepting, with a diagnostic
   `PG STARTING` between listening and accepting), `check.sh`'s 4 x 90 s warm retry is untouched as
   defense-in-depth, and `tools/fixtures/fixture_lib.sh` was not touched.

Findings disposition: **finding 1 FIX** (T-A + T-B above), **finding 2 FIX** (T-D D1/D2/D4), **finding 3 FIX**
(README:289 + 299-303, check.sh comment, knowledge/local-postgres.md), **finding 4 FIX** (T-C: `PROBES=0
ACCEPT=1` on the already-up path - `ensure` now costs one probe, not two), **finding 5 FIX** (T-D D3),
**finding 6 note**: `ensure`'s contract changed again (new failure strings `... never opened its listen
socket ...` / `... pg_isready never reported accepting connections ...` / `... provisioning FAILED ...`, and
`status` gained `PG STARTING`). Consumers checked: `tools/check.sh` greps only `*"PG UP"*` and treats any
non-zero `ensure` rc as failure; `tools/fixtures/db_existence.sh` reads `dsn` (format unchanged, verified by
the T-B cluster being provisioned through it) and calls `ensure` for rc; `tools/bootstrap-tdd.sh` reads `dsn`
only. Nothing in the repo pattern-matches the removed strings.

## Gate 1-15 self-certification

1. Single responsibility — PASS: `pg_accepting` / `port_alive` probe, `wait_port_alive` / `wait_pg_accepting`
   wait, `poll_sleep` sleeps, `ready_budget` validates+clamps, `fail` reports, `admin_sql` runs one statement,
   `ensure_role` / `ensure_database` / `ensure_db` provision, `start_detached` only launches. No function name
   needs an "and".
2. Flat logic, nesting <= 3 — PASS: `ensure` is guard clauses with `|| fail` early exits; the polls are
   `while ! probe; do poll_sleep || return 1; done`; deepest nesting in the file is unchanged.
3. Arity <= 3 — PASS: every new function takes 0 or 1 argument (`admin_sql`, `pg_object_exists`, `fail`,
   `is_whole_number`, `is_positive_number` take 1).
4. Error handling at the I/O boundary — PASS: the DB boundary got per-statement rc reporting and an acted-on
   aggregate rc; readiness has two named bounded failure paths; knob parsing has named failures. No silent
   catch anywhere (the only `2>/dev/null` is on a guard SELECT whose failure is followed by the CREATE that
   reports, and on `pg_isready -q` whose rc IS the predicate). Proven by T-A/T-D.
5. No hard-coded config / no duplication — PASS: role, database, admin role, gate timeout and headroom are
   named env-overridable constants read by the code paths that used to repeat the literals; the clamped-sleep
   logic exists once (`poll_sleep`) and is shared by both polls.
6. Testability / layering — PASS: readiness probes, provisioning and launching are separate injectable
   primitives, which is what let the tests stand them in with `diff`-proved harness copies; the 5433 scratch
   cluster was never bound, stopped or restarted.
7. Style authority — PASS: existing repo bash conventions kept (function-header comment explains the one job,
   `local`, `case` dispatch, 2-space indent, no new lint config invented); `bash -n` clean on all 8 shell
   files. Naming follows the file's existing snake_case.
8. Zero-day audit — PASS: no suppression added, no `|| true`, no `set +e`; the numeric validators are exact
   character checks (rejects `1.5` where a whole number is required, `-4`, `1.2.3`, `9o`) rather than a
   permissive parse; the one risk class found (a probe already in flight extending wall time past the bound)
   is measured and recorded, not hidden.
9. Security — PASS: no new network surface, no credentials (trust-auth loopback as before), SQL statements
   are fixed literals built from named constants, never from user input; `-q` added to psql, output captured
   and printed only on failure.
10. Git provenance — PASS (builder lane): no commit, no push, `git log -1` verified before editing (HEAD
    `2fc4524`, `bc12eee` is the un-pushed failed-review build), changes verified on disk before reporting;
    commit message needs `[run 20261201-equityscout-tdd-replication]`. Changed files: `tools/pg-local.sh`,
    `tools/check.sh`, `tools/bootstrap-tdd-README.md`, `knowledge/local-postgres.md`.
11. Caching — N/A: no cache introduced or touched.
12. Idempotency — PASS: `pg_accepting` fast path and `port_alive || start_detached` mean a second postmaster
    is never started (T-C `STARTS=0`, T-A `STARTS=0`); provisioning stays guarded by the existence SELECTs and
    is safe to re-run; a failed provision is now visible instead of replayed silently.
13. Unicode / strings — N/A: no user-facing string comparison added; messages are fixed ASCII, no normalisation
    surface changed.
14. Versioning — justified: harness script with no published artifact; the contract change in `ensure`/`status`
    output is documented above with its consumers checked, and the README records the behaviour change.
15. TypeScript compiler — N/A: no TypeScript-affecting work; four text files (one bash, one bash-comment, two
    markdown). Nearest applicable real check run: `bash -n` over all eight shell files, exit 0.

## Gate run actually performed (honest lane)

This repo has no `scripts/check.sh` (verified: the directory does not exist), so the DONE-GATE script is not
applicable by path; the repo's own gate is `tools/check.sh`, whose warm stage binds the 5433 scratch cluster
that this unit's brief forbids touching (unrecoverable this session: orphaned SysV shm, repeated signal-9).
What I ran myself: `bash -n` over `tools/*.sh` + `tools/fixtures/*.sh` (the gate's own `syntax_all` stage) —
exit 0, and the `check.sh` comment-only proof (`grep '^[+-]' | grep -v '^[+-][+-][+-]' | grep -vE
'^[+-]\s*#'` -> 0 lines). `tools/check.sh` end-to-end is left to the orchestrator after the scratch cluster is
re-`ensure`d. No test assertion was edited. Harness retained at `/workspace/_gate4r/` (outside the repo tree,
its temp PGDATA dirs removed); needs commit: `tools/pg-local.sh`, `tools/check.sh`,
`tools/bootstrap-tdd-README.md`, `knowledge/local-postgres.md`, `tasks/.../TOOLS-GATE4R-STATUS.md`.
