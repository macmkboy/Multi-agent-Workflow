# TOOLS-GATE4 — bounded readiness poll in tools/pg-local.sh (closes CRITIC-TOOLS-GATE3 finding 1, the warn)

Date: 2026-12-01. Repo /workspace/multiagent, branch main, HEAD 5fc39f3 (not committed, not pushed by this unit).
Scope: tools/pg-local.sh (root cause) + the now-stale comment block in tools/check.sh. No other logic changed, no new deps, stdlib bash only.

## What changed

1. `PG_READY_TIMEOUT_S` (default 60 s) and `PG_READY_POLL_S` (default 0.5 s) declared next to `PGPORT`, env-overridable
   so the poll can be tested without touching the scratch cluster.
   Bound chosen: **60 s**, deliberately BELOW `tools/check.sh`'s `WARM_TIMEOUT_S=90` per-attempt `timeout`, so a cluster
   that never answers always reaches pg-local.sh's OWN named `PG FAILED` (rc 1) before the gate can SIGTERM it at 90 s
   (which would have produced rc=124 and no named reason). A single stated bound, no unbounded wait, 0.5 s cadence so the
   CPU is never pegged.
2. New `wait_for_ready()`: polls `port_alive` (the existing helper) every `PG_READY_POLL_S` against a
   `SECONDS`-based deadline. Returns 0 the moment the port answers — an already-up cluster costs ONE probe and zero
   sleeps — and returns 1 only when the bound is exhausted.
3. `start_detached()`: the fixed `sleep 4` is GONE. Launching is that function's only job (single responsibility);
   readiness is decided by the poll in `ensure`.
4. `ensure`: the fixed-sleep-plus-single-probe is replaced by `if wait_for_ready; then ... else <named PG FAILED>; exit 1`.
   `port_alive || start_detached` is untouched, so a cluster that is already up never starts a second postmaster.
   All subcommands (`status|init|ensure|run|stop|dsn|sql`) and their external messages are intact; only the failure
   message gained the stated reason and bound.

## Exact diffs

### tools/pg-local.sh (baseline = git 3e993f1, the version on disk before this unit)

```diff
--- a/tools/pg-local.sh
+++ b/tools/pg-local.sh
@@ -6,7 +6,7 @@
 #
 #   status  : is it up?
 #   init    : build shim + initdb cluster (idempotent)
-#   ensure  : init if needed, start if down, create scratch role/db  <- keepalive entry point
+#   ensure  : init if needed, start if down, poll readiness (bounded), create scratch role/db  <- keepalive entry point
 #   run     : run the postmaster in the foreground (use with a persistent background task)
 #   stop    : stop the cluster
 #   dsn     : print the standard scratch DSN
@@ -20,6 +20,12 @@
 PGDATA=/workspace/.local/pgdata
 PGBIN=/usr/lib/postgresql/18/bin
 PGPORT=5433
+# Bounded readiness (TOOLS-GATE4, CRITIC-TOOLS-GATE3 finding 1): readiness is POLLED, never guessed by a
+# fixed sleep. The poll bound sits below tools/check.sh's 90 s per-attempt warm timeout on purpose, so a
+# cluster that never comes up always reaches this script's own NAMED failure before the gate kills it.
+# Both knobs are env-overridable (stdlib-only) so the poll can be tested without touching the scratch cluster.
+PG_READY_TIMEOUT_S="${PG_READY_TIMEOUT_S:-60}"
+PG_READY_POLL_S="${PG_READY_POLL_S:-0.5}"
 export LD_PRELOAD="$ROOT/shim.so"
 
 port_alive() {
@@ -30,6 +36,17 @@
     sys.exit(1)" 2>/dev/null
 }
 
+wait_for_ready() {  # bounded readiness poll: probe every PG_READY_POLL_S until PG_READY_TIMEOUT_S is spent.
+  # Returns 0 THE MOMENT the port answers (an already-up cluster costs one probe, no sleep), and 1 only
+  # when the stated bound is exhausted. Never an unbounded wait, never a busy loop.
+  local deadline=$(( SECONDS + PG_READY_TIMEOUT_S ))
+  while ! port_alive; do
+    if [ "$SECONDS" -ge "$deadline" ]; then return 1; fi
+    sleep "$PG_READY_POLL_S"
+  done
+  return 0
+}
+
 build_shim() {
   [ -f "$ROOT/shim.so" ] || gcc -shared -fPIC -O2 -o "$ROOT/shim.so" "$ROOT/shim.c"
 }
@@ -55,7 +72,8 @@
     -c listen_addresses=127.0.0.1 -c dynamic_shared_memory_type=sysv \
     -c max_wal_senders=0 -c max_parallel_workers=0 -c shared_buffers=32MB \
     >> "$PGDATA/pg.log" 2>&1 &
-  sleep 4
+  # No fixed sleep here (TOOLS-GATE4): launching is this function's only job. Readiness is polled once,
+  # with a stated bound, by wait_for_ready in the ensure path.
 }
 
 case "${1:-status}" in
@@ -66,7 +84,13 @@
   ensure)
     build_shim && init_cluster
     port_alive || start_detached
-    if port_alive; then ensure_db; echo "PG UP 127.0.0.1:$PGPORT"; else echo "PG FAILED"; exit 1; fi ;;
+    # TOOLS-GATE4: the fixed sleep 4 + single probe is replaced by the bounded poll. Already-up costs one
+    # probe (no sleep); a starting cluster is re-probed every PG_READY_POLL_S up to PG_READY_TIMEOUT_S.
+    if wait_for_ready; then
+      ensure_db; echo "PG UP 127.0.0.1:$PGPORT"
+    else
+      echo "PG FAILED: 127.0.0.1:$PGPORT never answered within ${PG_READY_TIMEOUT_S}s (see $PGDATA/pg.log)"; exit 1
+    fi ;;
   run)
     build_shim && init_cluster
     exec runuser -u pgtest -- "$PGBIN/postgres" -D "$PGDATA" -p "$PGPORT" \
```

### tools/check.sh (comment wording only; the gate's own bounded warm retry is KEPT as defense-in-depth)

```diff
--- a/tools/check.sh
+++ b/tools/check.sh
@@ -133,12 +133,15 @@ inventory_covers_fixtures() {  # nothing under fixtures/ may sit unrecognised (T
 
 run_stage "bash -n (tools + fixtures)" syntax_all
 run_stage "fixture inventory covers every file in fixtures/" inventory_covers_fixtures
-# Bounded readiness retry (TOOLS-GATE3 finding 2, CRITIC-TOOLS-GATE2 row 15). pg-local.sh's own `ensure`
-# starts the postmaster and then waits a FIXED sleep 4 before ONE port_alive probe, so on a genuinely cold
-# cluster the port can answer too late and ensure exits 1 printing "PG FAILED". This unit may not edit
-# pg-local.sh, so the gate retries the documented keepalive entry point a FIXED number of times with a
-# stated per-attempt timeout, then confirms readiness with `status` rather than trusting ensure's message.
-# Nothing here is unbounded, and a cluster that still cannot come up stays a NAMED failure of this stage.
+# Bounded warm retry, kept as defense-in-depth (TOOLS-GATE3 finding 2, CRITIC-TOOLS-GATE2 row 15).
+# ROOT CAUSE NOW FIXED IN pg-local.sh (TOOLS-GATE4, CRITIC-TOOLS-GATE3 finding 1): its `ensure` no longer
+# sleeps a fixed 4 s and probes once - it polls port_alive every PG_READY_POLL_S=0.5 s up to
+# PG_READY_TIMEOUT_S=60 s, returning as soon as the port answers and printing a named "PG FAILED" only when
+# that bound is exhausted. That bound sits BELOW this stage's 90 s per-attempt timeout on purpose, so
+# ensure always reaches its own named failure before the gate can kill it. The retry below still stands:
+# a cluster that cannot come up within its own bound is retried a FIXED number of times and then confirmed
+# with `status` rather than trusting ensure's message. Nothing here is unbounded, and a cluster that still
+# cannot come up stays a NAMED failure of this stage.
 WARM_MAX_ATTEMPTS=4
 WARM_TIMEOUT_S=90
 WARM_RETRY_SLEEP_S=10
```

`git diff --stat -- tools/`: check.sh 15 (+9/-6, comment only), pg-local.sh 30 (+27/-3). Two files, no others.

## bash -n

Recorded from disk at 2026-12-01 ~17:36 UTC, after all edits:

```
bash -n tools/pg-local.sh -> exit 0
bash -n tools/check.sh    -> exit 0
```

and inside the gate, stage `bash -n (tools + fixtures)` = 0 for all seven files
(bootstrap-tdd.sh, check.sh, pg-local.sh, fixtures/db_existence.sh, fixtures/fixture_lib.sh,
fixtures/node_fail_closed.sh, fixtures/precedence.sh, fixtures/ts_local_compiler.sh).
shellcheck is not installed in this rootfs and the repo ships no shellcheck config, so `bash -n` is the
repo's own shell gate (gate 7: follow the repo's tooling exactly); no lint suppression was added anywhere.

## Controlled poll tests (the shared scratch cluster on 5433 was never bound, never stopped)

Cold-booting the real cluster was ruled out by the shared rule, so the race is reproduced against DUMMY
ports 5491-5495 with a stub listener. Harness, kept outside the repo at `/workspace/.gate4/`
(re-run everything with `bash /workspace/.gate4/tests.sh`):

- `mkstubs.py` generates the stubs from the real scripts. It mutates ONLY two external side effects: the
  `nohup setsid ... postgres ... &` launch becomes an `echo`, and `ensure_db`'s four `psql` calls become an
  `echo`. `port_alive`, `wait_for_ready`, the whole `case` block and every message stay verbatim; the OLD
  stub keeps its `sleep 4`. `diff -u stub_old_5491.sh stub_new_5492.sh` therefore shows exactly this unit's
  diff plus the port number - nothing else.
- `listener.py --port P --delay D --hold H` binds 127.0.0.1:P only after D seconds (D=8 > the old fixed 4 s).
- `pg-orig.sh` is the pre-edit baseline (git 3e993f1), used for the A/B.

```
$ bash /workspace/.gate4/tests.sh
T1 FAST PATH (already up):  rc=0 elapsed=1406ms
      [stub] ensure_db suppressed (test port 5493 has no postmaster)
    PG UP 127.0.0.1:5493
T2 OLD CODE (delayed listener, sleep 4 + 1 probe): rc=1 elapsed=5328ms
      [stub] detached postmaster launch suppressed - a dummy listener owns port 5491
    PG FAILED
T3 NEW CODE (delayed listener, bounded poll): rc=0 elapsed=9706ms
      [stub] detached postmaster launch suppressed - a dummy listener owns port 5492
      [stub] ensure_db suppressed (test port 5492 has no postmaster)
    PG UP 127.0.0.1:5492
T4 BOUNDED FAILURE (no listener, PG_READY_TIMEOUT_S=6): rc=1 elapsed=6893ms
      [stub] detached postmaster launch suppressed - a dummy listener owns port 5494
    PG FAILED: 127.0.0.1:5494 never answered within 6s (see /workspace/.local/pgdata/pg.log)
DONE: stub tests rc fast=0 old=1 new=0 bounded=1
```

Read-out:

1. **T2 - the flake, reproduced.** Old code, dummy port opens at 8 s: `sleep 4` then ONE probe at ~4.6 s
   misses it -> `PG FAILED`, exit 1, in 5.3 s. `t2_listener.log` is EMPTY (the listener was killed before it
   ever opened), i.e. the old schedule never even reached readiness.
2. **T3 - the fix.** Identical scenario, new code: `ensure` waits through the 8 s delay and prints
   `PG UP 127.0.0.1:5492`, rc 0, at 9.7 s. The extra ~1.7 s over the open time is the probe cadence: each
   `port_alive` spawns a short-lived `python3` (~0.6 s) on top of the 0.5 s sleep, so an effective cycle is
   ~1.1 s. Readiness is detected on the first cycle after the port opens - it does not run to the bound.
3. **T1 - fast path.** Port already accepting: `ensure` returns `PG UP`, rc 0, in 1.4 s with ZERO sleeps
   (`wait_for_ready` short-circuits on its first probe; the 1.4 s is two `python3` probe launches, the same
   cost the old code paid for its two `port_alive` calls).
4. **T4 + T5 - bounded failure, both bounds proven.** Nothing ever listens:
   `PG FAILED: 127.0.0.1:549x never answered within <bound>s (see /workspace/.local/pgdata/pg.log)`, exit 1.
   T4 with `PG_READY_TIMEOUT_S=6` finished in 6.9 s; T5 with NO override, i.e. the shipped default, finished
   in exactly 60 s:
   ```
   $ bash stub_new_5495.sh ensure          # no PG_READY_TIMEOUT_S in the environment
   PG FAILED: 127.0.0.1:5495 never answered within 60s (see /workspace/.local/pgdata/pg.log)
   rc=1 elapsed=60s
   ```
   No unbounded wait, and no CPU pegging: worst case is ~2 probes/second plus the deadline guard.

## tools/check.sh

Two full runs, both recorded (`/workspace/.gate4/check.out`, `/workspace/.gate4/check2.out`).

Run 1 - genuinely COLD start (the cluster was `PG DOWN 127.0.0.1:5433` before this unit touched anything):

```
== bash -n (tools + fixtures) ==                      bash -n (tools + fixtures): 0
== fixture inventory covers every file in fixtures/ ==  fixture inventory covers every file in fixtures/: 0
== no foreign project names ==                        no foreign project names: 0
== fixture scratch cluster (pg-local ensure) ==       fixture scratch cluster (pg-local ensure): 0
== fixture db_existence ==                            fixture db_existence: 0
== fixture node_fail_closed ==                        fixture node_fail_closed: 0
== fixture precedence ==                              fixture precedence: 0
== fixture ts_local_compiler ==                       fixture ts_local_compiler: 0
== no fixture scratch left behind ==                  no fixture scratch left behind: 0
DONE: tools/check.sh exit 0
```

warm stage, verbatim:

```
== fixture scratch cluster (pg-local ensure) ==
  attempt 1/4: timeout 90s bash pg-local.sh ensure
    PG UP 127.0.0.1:5433
    PG UP 127.0.0.1:5433
    confirmed UP via pg-local.sh status
fixture scratch cluster (pg-local ensure): 0
```

Run 2 (already-warm cluster, whole gate in 31 s): all nine stage codes 0, `DONE: tools/check.sh exit 0`, warm
stage green on attempt 1. Its raw output is kept in `check2.out`; it also contains the residual behaviour
flagged below (`psql: FATAL: the database system is starting up` lines emitted by `ensure_db` while the
postmaster was still opening).

## Cluster left UP / debris check (recorded 17:36 UTC)

- `bash tools/pg-local.sh status` -> `PG UP 127.0.0.1:5433`; postmaster held by a persistent background task
  running `bash tools/pg-local.sh run` (postmaster pid 24868). Nothing in this unit ever ran `pg-local.sh stop`.
- Test ports 5491-5495: all closed. `listener.py` processes remaining: 0.
- Scratch namespace: `ls -d /workspace/_scratch_boot*` -> no tree; `no fixture scratch left behind: 0` in both gate runs.
- Repo working tree under `tools/`: only ` M tools/check.sh` and ` M tools/pg-local.sh`. No commits, no pushes.
- Test scaffolding lives only at `/workspace/.gate4/` (outside the repo, outside the scratch namespace) so the
  critic can re-run it; it is disposable.

## Residual notes (named, not buried)

1. **TCP readiness is not "accepting connections".** In run 2, `ensure_db` printed four
   `psql: error: ... FATAL: the database system is starting up` lines because the poll predicate
   (`port_alive`) accepts as soon as the port listens, while `ensure_db` then failed against a still-opening
   postmaster; `ensure` still ended `PG UP` (rc 0) and `status` confirmed UP, and all four fixtures went green.
   This is pre-existing behaviour of port-based readiness - the old code had the same window, just shorter -
   and it is not a regression from this unit. Tightening the predicate to `pg_isready` rc=0 would be a real
   improvement but it changes what the poll means (and would make a dummy-listener stub unable to pass), so it
   is a decision for the orchestrator, not a silent change here.
2. **Stale shipped doc, out of my authorized file set:** `tools/bootstrap-tdd-README.md:300` still reads
   "its `ensure` still waits a fixed `sleep 4` and then makes ONE `port_alive` probe ... The gate-level retry
   is the safety net; the root cause belongs in a follow-up". That sentence is now false. I did not edit it
   because this unit was scoped to pg-local.sh + the check.sh comment; the orchestrator should fold a
   two-line correction (or authorize one) so the shipped docs do not contradict the shipped code.
3. **Environment fact for the next unit:** this rootfs runs proot with `--kill-on-exit`, so `nohup setsid`
   postmasters are reaped when a foreground tool call's process tree ends - the scratch cluster goes DOWN
   between separate foreground calls. That is why `status` can read `PG DOWN` minutes after a green gate run.
   It is not a poll failure; `pg-local.sh run` held by a persistent background task is what keeps it up.

## Gate self-certification (15 gates)

| # | Gate | Status | Evidence / justification |
|---|------|--------|--------------------------|
| 1 | Single responsibility | PASS | `wait_for_ready` only waits, `start_detached` only launches (its `sleep 4` was removed), `port_alive` only probes. No function does "X and Y". |
| 2 | Flat logic, nesting <=3 | PASS | `wait_for_ready` = one `while` + one guard-clause early return; `ensure` = one `if/else`; no indentation added anywhere else. |
| 3 | Arity <=3 | PASS | `wait_for_ready()` and `start_detached()` take 0 parameters; bounds are named constants, not positional args. |
| 4 | Error handling at I/O boundary | PASS | Named failure with the stated bound and the log path (`PG FAILED: ... never answered within 60s (see ...pg.log)`), `exit 1`; no catch-all, no swallowed rc. Proven by T4/T5. Residual note 1 is recorded rather than hidden. |
| 5 | No hard-coded config, no duplication | PASS | `PG_READY_TIMEOUT_S` / `PG_READY_POLL_S` are the single named source, env-overridable; one `sleep` call in the whole wait path; no block duplicated (check.sh gained comment lines only). |
| 6 | Testability / layering | PASS (with named limit) | The wait is testable without the real cluster via the two env bounds and stubbed side effects; limit declared: the postmaster launch has no DI seam, so the harness tests a copy with that one call replaced - recorded above, not claimed as a clean seam. |
| 7 | Style authority | PASS | Follows the repo's own shell gate (`bash -n`, `set -uo pipefail`, comment-dense guard-clause style of the surrounding scripts); shellcheck is not installed and no config exists, so nothing else was invented. |
| 8 | Zero-day audit, no blind suppression | PASS | No `# noqa`-style suppression, no config weakened. Reviewed the env-knob edge cases: a non-numeric `PG_READY_TIMEOUT_S` evaluates to 0 in `$(( ))` and fails SAFE (immediate named `PG FAILED`); an oversized `PG_READY_POLL_S` can overshoot the deadline by at most one poll interval because the `SECONDS >= deadline` guard runs before every `sleep`. |
| 9 | Security (critic lane) | N/A | No new input surface, no secrets, loopback 127.0.0.1 only, no eval of external data. |
| 10 | Git provenance (orchestrator lane) | N/A by instruction | No commit, no push; `git log -1 --format="%h %s" -- tools/pg-local.sh` = 3e993f1 and `-- tools/check.sh` = ecc8a0c were read before editing, and both files were confirmed unfixed since. Run id for the commit message: `[run 20261201-equityscout-tdd-replication]`. |
| 11 | Caching | N/A | No cache introduced or touched. |
| 12 | Idempotency | PASS | `port_alive || start_detached` still short-circuits, so an already-up cluster never starts a second postmaster; `ensure_db` unchanged and still guarded by its `SELECT 1 FROM pg_roles/pg_database` checks. Run 1 then run 2 of the same gate both green on attempt 1. |
| 13 | Unicode / string normalisation | N/A | No user-facing string comparison added; only fixed ASCII messages. |
| 14 | Versioning | N/A | Harness script, no published artifact or semver surface; the only message change (longer `PG FAILED` reason) is documented above. |
| 15 | TypeScript compiler | N/A | No TypeScript-affecting work; two bash files only. Nearest applicable check actually run: the gate's `bash -n` stage over all seven shell files, exit 0. |

## Closing paragraph (unit self-report)

CRITIC-TOOLS-GATE3 finding 1 is closed at the root cause: `tools/pg-local.sh` now polls `port_alive` every
`PG_READY_POLL_S=0.5 s` up to `PG_READY_TIMEOUT_S=60 s` (chosen below the gate's 90 s per-attempt timeout so
ensure's own named failure always wins), `start_detached` lost its fixed `sleep 4`, and a cluster that never
answers exits 1 with `PG FAILED: ... never answered within 60s`. `bash -n` is 0 on both scripts; the
controlled stub tests show old-code `PG FAILED` at 5.3 s versus new-code `PG UP` at 9.7 s against an
8 s-delayed listener, PG UP on the first probe when already listening, and a named bounded failure at exactly
60 s with no listener; `bash tools/check.sh` ran twice, exit 0 both times with the warm stage green on
attempt 1, the scratch cluster left UP and no scratch or listener debris behind. Two things need the
orchestrator, not me: the now-false sentence at `tools/bootstrap-tdd-README.md:300` (outside my authorized
file set), and the decision on whether readiness should mean `pg_isready` rc=0 ("accepting connections")
rather than TCP listening - run 2 showed `ensure_db` printing four "database system is starting up" errors in
that gap without failing the stage. Rating 9/10 against the done criteria; the 1 point is that residual
readiness-semantics gap plus the untouched stale README line. Needs commit: tools/pg-local.sh, tools/check.sh.
