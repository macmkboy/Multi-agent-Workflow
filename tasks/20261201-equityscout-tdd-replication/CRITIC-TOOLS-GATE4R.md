# CRITIC-TOOLS-GATE4R — blind adversarial review of tools/pg-local.sh + tools/check.sh (comment) + README + knowledge/local-postgres.md at HEAD f8cc806

Reviewer note: verdict formed only from checks I ran myself. `TOOLS-GATE4R-STATUS.md` was NOT read; no builder
conclusion was deferred to. The shared scratch cluster on 5433 was never stopped, restarted or raced: the only
5433 contact was read-only `status` probes plus one unplanned side effect of replaying the OLD bc12eee script
(row 7, disclosed below). All targeted tests used dummy ports 5491-5496 with python stand-ins and an ISOLATED
copy of the script whose PGDATA/ROOT/shim live under /workspace/critic-gate4r/isolated, so no test ever wrote
to the durable cluster. No commits, no pushes.

Verdict: **PASS (warns)** — the CRITIC-TOOLS-GATE4 finding-1 blocker is genuinely closed and the closure is
reproduced by A/B evidence, not asserted. Four warn/note items, none load-bearing.

## Verification table

| # | Check | Command / evidence | Result | Prov |
|---|---|---|---|---|
| 1 | HEAD + diff scope | `git log`; `git show --stat f8cc806`; `git show --name-only f8cc806` | f8cc806 = knowledge/local-postgres.md, TOOLS-GATE4R-STATUS.md, bootstrap-tdd-README.md, tools/check.sh (18 +-), tools/pg-local.sh (177 +-). fixtures/fixture_lib.sh and every fixture NOT touched. | C |
| 2 | check.sh change is COMMENT-ONLY | `git show f8cc806 -- tools/check.sh \| grep '^[+-]' \| grep -v '^[+-][+-][+-]' \| grep -vE '^[+-]#'` | 0 non-comment +/- lines. Confirmed comment-only. | C |
| 3 | 4 x 90 s warm retry intact | tools/check.sh working tree: `WARM_MAX_ATTEMPTS=4`, `WARM_TIMEOUT_S=90` (:150), `WARM_RETRY_SLEEP_S=10`; `warm_scratch_attempt` = `timeout 90 ... ensure` then confirms with `pg-local.sh status` matching `*PG UP*` | Intact, and its confirmation is now the accepting predicate. | C |
| 4 | ensure gates ALL provisioning SQL behind the strong predicate | pg-local.sh:185-198: `if ! pg_accepting` fast path (:192) → `port_alive \|\| start_detached` (:193) → `wait_port_alive \|\| fail` (:194) → `wait_pg_accepting \|\| fail` (:195) → only THEN `ensure_db \|\| fail "... provisioning FAILED above - scratch identity not created"` (:197) → `echo "PG UP"` (:198). `pg_accepting` = `pg_isready -q -t 2` rc 0 (:56-61); rc 1 (57P03 rejection) and rc 2 (non-Postgres listener) both NOT ready | No SQL path reachable without rc 0; NOT the old `ensure_db; echo "PG UP"` shape (bc12eee :90). | C |
| 5 | ensure_db rc is real and propagated | pg-local.sh:157-161 `ensure_role \|\| return 1; ensure_database \|\| return 1`; runtime: critic-made copy with `pg_accepting` stubbed to return 0, ensure_db then failed for real → stdout `PG FAILED: 127.0.0.1:5492 is accepting but role 'clinic' / database 'clinic_test' provisioning FAILED above - scratch identity not created`, rc 1, `PG UP` lines = 0 | rc acted on end-to-end. | C |
| 6 | A/B pre-image (OLD bc12eee, dummy 5491 stub = TCP-answers-not-Postgres) | `bash critic-gate4r/old-pg-iso.sh ensure` (PGPORT=5491, PGDATA isolated): rc **0** elapsed 3.9 s, output = 4 x `psql: error ... server closed the connection unexpectedly` followed by `PG UP 127.0.0.1:5491`; `bash -x` trace showed all 4 provisioning statements issued against the non-Postgres listener | Pre-image reproduced: false `PG UP` rc 0 with 4 failed provisioning statements. | C |
| 7 | INCIDENT (disclosed): first OLD replay defaulted to 5433 | The first `old-pg.sh` run was launched without PGPORT/PGDATA isolation: bc12eee defaulted to 5433, found nothing listening, ran its own `start_detached` (pg.log 20:10:26 "listening on ... port 5433", "database system was interrupted"), its 4 psql calls all got `FATAL: the database system is starting up`, and it STILL printed `PG UP 127.0.0.1:5433` rc 0. I ran no `stop`; that postmaster exited on its own; 5433 is PG DOWN with `pgrep -c postgres`=0 before and after. Later tests used isolated copies only | Accidental single bind-by-OLD-code (not by my command): it is itself a live demonstration of the 57P03 gap and the old false PG UP. Environment state afterwards unchanged (DOWN, unrecoverable). | C |
| 8 | NEW (f8cc806) vs same stub class (dummy 5492) | `PG_READY_TIMEOUT_S=3 bash new-pg-iso.sh ensure` (stub bound, isolated PGDATA): rc **1** elapsed 3.4 s, output exactly `PG FAILED: 127.0.0.1:5492 listens but pg_isready never reported accepting connections within 3s: the cluster is not usable for SQL`; `PG UP` lines = 0; **zero psql statements issued** (vs 4 in row 6) | Regression closed, not just asserted: no provisioning SQL runs against a merely-listening target and the failure is NAMED with rc 1. | C |
| 9 | ONE shared READY_DEADLINE across both polls (runtime) | Late-binding stub on 5494 (opens at +6 s), `PG_READY_TIMEOUT_S=10`: failure = "listens but pg_isready never reported accepting connections within 10s" at total elapsed 10.9 s — stage 2 failed on the SAME deadline, not 10 s after the socket opened | Shared budget proven: `READY_DEADLINE` computed once (:76), used by `wait_port_alive` (:90) and `wait_pg_accepting` (:95). | C |
| 10 | Clamp: sleep = min(poll, remaining) | Never-listening 5493, `PG_READY_TIMEOUT_S=3 PG_READY_POLL_S=10`: NAMED "never opened its listen socket within 3s" at 4.17 s wall, i.e. the 10 s interval was clamped to the ~2.3 s left; with `PG_READY_POLL_S=0.5` the same case ends at 3.5 s. `poll_sleep` (:79-87) returns 1 when `nap<=0` | Overshoot-by-interval bug is gone; residual wall time is probe/startup cost (finding 4). | C |
| 11 | Never-listening bound | `PG_READY_TIMEOUT_S=3` vs closed 5493: NAMED failure rc 1 at ~3.5 s (3 s bound + probe cost) | Bounded and named. | C |
| 12 | Knob validation -> named failures | `PG_READY_TIMEOUT_S` = abc / 1.5 / -4 / 9o: each `PG FAILED: PG_READY_TIMEOUT_S='X' is not a whole number of seconds` rc 1, <0.5 s. `=0`: accepted as whole number, then NAMED "never opened its listen socket within 0s" rc 1 (immediate). `PG_READY_POLL_S` = abc / 0 / -2 / 1o: each named `is not a positive number of seconds (0 would spin)` | No `set -u` crash, no "integer expression expected" for the tested knobs. | C |
| 13 | Gate-mirror knobs | `GATE_WARM_TIMEOUT_S=abc` and `PG_READY_HEADROOM_S=abc` / `-5`: named whole-number failures. `GATE_WARM_TIMEOUT_S=10` (headroom 10): named `the readiness cap is 0s: ... must leave at least 1s` | Validated before any arithmetic can break. | C |
| 14 | Oversized timeout clamped below the gate's 90 s | `PG_READY_TIMEOUT_S=300` vs bound stub 5495 wrapped in `timeout 90`: `PG NOTE: PG_READY_TIMEOUT_S=300 clamped to 80s (gate warm timeout 90s minus 10s headroom)` then own NAMED failure; overall rc 1 (NOT 124) at 80.9 s — ensure named its failure 9.1 s before the gate could kill it | Clamp announced, documented headroom (pg-local.sh:38-45) holds. | C |
| 15 | status = accepting predicate (runtime) | bound-not-accepting stub 5496 → `PG STARTING 127.0.0.1:5496 (listen socket open, pg_isready: not accepting connections)`; free port 5497 → `PG DOWN 127.0.0.1:5497`; live read-only `tools/pg-local.sh status` → `PG DOWN 127.0.0.1:5433`. Header (:6) and knowledge/local-postgres.md carry the 3-state wording | Header/comment/code match. | C |
| 16 | bash -n on every shell file | bootstrap-tdd.sh, check.sh, pg-local.sh, fixtures/{db_existence,fixture_lib,node_fail_closed,precedence,ts_local_compiler}.sh | all rc 0. | C |
| 17 | Subcommands intact | case block exposes {status\|init\|ensure\|run\|stop\|dsn\|sql}; ran `dsn` (prints scratch DSN, rc 0) and `init` on the isolated copy (`INIT OK`, rc 0) | Plumbing intact; no subcommand removed or renamed. | C |
| 18 | Dependency policy | New external commands introduced by the unit: `pg_isready` only (port_alive still python3 stdlib); no new packages; stdlib-only comment at :35 honored | Policy-compliant. | C |
| 19 | README + knowledge accuracy | README:296-310 now states poll 0.5 s to 60 s, pg_isready accepting gate before SQL, shared budget, clamped sleeps, acted-on rc, 4x90 kept "as defense-in-depth, not as the fix"; knowledge/local-postgres.md:24-27 carries status 3-state + ensure waits-accepting + named-failure-on-failed-provision. Every claim matches rows 3-15 | Accurate; the old "follow-up needed" caveat is correctly retired. | C |
| 20 | Citation check | pg-local.sh:22 attributes "listening is not the same as accepting" to bootstrap-tdd.sh:454 / db_existence.sh:22; bootstrap-tdd.sh:454 says pg_isready answers "is the server accepting connections" and :471 says "listening is not the same as existing" | Paraphrase anchored loosely (finding 6). | C |
| 21 | DONE-GATE status | The gate for this unit is `tools/check.sh` (its warm stage + fixtures require the 5433 scratch cluster). It was NOT run end-to-end because the dispatcher states 5433 is unrecoverable and forbids binding/starting it; running it would race/restart that cluster. Syntax stage reproduced manually (row 16). Pre-existing condition acknowledged in this run already (256d6eb RC-GATE-HONEST3 note) | Gate RED/BLOCKED by environment, not by this unit's code. | C |
| 22 | Builder-reported claims not independently re-run | "Three genuinely cold boots all exited 0 on attempt 1"; gap 2.7-15.9 s from Postgres's own log | Accepted as B-provenance only; the positive (accepting) path could not be exercised here because no working cluster exists. | B |

## Findings

1. **[blocker-closed] The CRITIC-TOOLS-GATE4 finding-1 defect is fixed and proven.** Row 6 vs row 8 is the A/B
   the previous round demanded: against a TCP-answers-but-not-Postgres listener the bc12eee code prints
   `PG UP` rc 0 after four failed provisioning statements, while f8cc806 issues **zero** provisioning
   statements and prints a NAMED `PG FAILED` rc 1. Row 5 closes the other half: `ensure_db`'s rc is acted on
   all the way to a named "scratch identity not created".

2. **[warn, new] Absurdly large whole-number knobs bypass the clamp.** `PG_READY_TIMEOUT_S=999999999999999999999999`
   passes `is_whole_number`, then `[ "$PG_READY_TIMEOUT_S" -gt "$cap" ]` errors with
   `[: 999999999999999999999999: integer expression expected` (pg-local.sh:71), the clamp never prints, and
   READY_DEADLINE becomes effectively infinite until the gate's external kill. Only reachable via an explicit
   env override with a nonsense value, and the gate's `timeout 90` still bounds it, so warn not blocker. A
   magnitude guard (reject values above the cap instead of comparing them) would close it.

3. **[warn] The DONE-GATE could not be run end-to-end** because 5433 is unrecoverable and this review was
   instructed not to bind/stop/fight it. The unit is tools-only and every unit-relevant invariant was verified
   directly (rows 1-20, bash -n clean on all 8 shell files), but per harness policy a red/unverifiable gate is
   not a green gate: the next unit with a working scratch cluster must run `tools/check.sh` and confirm
   `DONE:` before anything here is pushed.

4. **[warn] Honest gap: the bound governs sleeping, not probe cost — acceptable, but only implicitly documented.**
   Measured wall times exceed the stated bound by the probe/startup cost (3 s bound -> 3.4-4.2 s). pg-local.sh
   documents the headroom (10 s) and clamps only sleeps (`poll_sleep` never sleeps past `READY_DEADLINE`), and
   the worst case stays inside the gate's 90 s (row 14: named failure at 80.9 s), so it is ACCEPTABLE; but no
   README/knowledge line states plainly that the bound is on sleeping and that probes add a second or two. A
   one-sentence caveat belongs in the README bullet that claims "ensure names its own failure before timeout
   90s can kill it".

5. **[note] `PG_READY_TIMEOUT_S=0` is accepted** (whole number) and produces an immediate named failure rather
   the poll knob's explicit rejection of zero. Harmless, mildly inconsistent.

6. **[note] Citation drift.** pg-local.sh:22 quotes "listening is not the same as accepting" against
   bootstrap-tdd.sh:454; that file's matching phrase at :471 is "listening is not the same as **existing**".
   The substance of the claim is verified true by rows 4/8/15 — only the quotation is loose.

7. **[note] My own incident (row 7) is a caution about the OLD code, not the new one.** Replaying bc12eee
   without isolation let the old script's own `start_detached` bind 5433; the new code's first 5433 contact is
   `pg_isready`, and it refuses to run SQL or print UP until the cluster is accepting. Anyone replaying old
   units on this host must isolate PGDATA/ROOT/PGPORT first.

## Closing

The unit does what its commit message claims. `ensure` now has exactly two readiness states and gates the
provisioning SQL behind the strong one, the provisioning exit status is acted on with a named failure that
says the scratch identity was not created, both polls share one deadline whose sleeps are clamped and whose
oversized knob is announced and clamped to 80 s (verified to reach its own failure 9 s inside the gate's 90 s
kill), all bad knobs produce named failures, `status` reports accepting/listening/down, and the check.sh
change is comment-only with the 4 x 90 s retry intact. The previous blocker (false `PG UP` over unprovisioned
SQL) is reproduced in the pre-image and eliminated in the new code with zero provisioning attempts. Residual
items are the absurd-magnitude knob bypass (warn), the undocumented probe-cost gap (warn), and the
environment-blocked full gate run (warn) — none of them reopens the blocker. Verdict: **PASS, blocker
genuinely closed**, with the standing caveat that `tools/check.sh` must be shown green on a working scratch
cluster before this work is pushed.
