# CRITIC-RC-HYGIENE — adversarial review of RC-HYGIENE @ 3484735

Repo /workspace/clinic-booking-py. Reviewer blind to the builder. Gates 1-15 v4 (+ security checklist subset for shell/harness code).
Environment note: this device reaps long foreground/background shell calls (observed SIGKILL 137 and SIGTERM 15 on runs of ~150 s). The clean full `--only contract` PASS run was therefore NOT completed by me; the builder's clean run is builder-claimed and reproducible later via `bash scripts/release-check.sh --only contract`.

## Verdict: PASS-with-notes

## What I verified myself (commands + results)

| # | Check | Command | Result |
|---|-------|---------|--------|
| 1 | Only release-check.sh changed | `git show --stat 3484735` | `scripts/release-check.sh | 273 ++++---`, 227 insertions / 46 deletions, exactly one file. PASS |
| 2 | check.sh / api / tests untouched | `git diff 80cb770 3484735 -- scripts/check.sh api tests` | empty output. PASS |
| 3 | check.sh blob identity | `git cat-file blob 3484735:scripts/check.sh \| git hash-object --stdin` | `6ee532baa097563df1d6fc897b68550b1fbf77e8` = claimed 6ee532ba. PASS (done-gate cannot have been weakened: no test file changed either) |
| 4 | Syntax | `bash -n scripts/release-check.sh` | clean. PASS |
| 5 | Isolation lines, per-invocation DB, seeding, 4 probes, per-pass logs, DB dropped | `--only contract` run (my bg_40, in the _scratch_rc copy) | `isolation: created per-invocation contract database clinic_rc_30514`, `cluster listing confirms`, `seed: POST /reset planted 2 future slots`, `liveness preA=up postA=up preB=up postB=up`, `uvicorn-passA.log` + `uvicorn-passB.log` separate, `isolation: dropped per-invocation contract database clinic_rc_30514`. PASS |
| 6 | Genuine contract failure = FAIL, not BLOCKED | injected undocumented 418 on GET /slots in /workspace/_scratch_rc (repo tree untouched) | `pass A: FAIL (exit 1, no infrastructure signature - genuine contract failure)`, summary `RELEASE CHECK: FAIL`, process exit **1** (distinct from 3). PASS |
| 7 | BLOCKED path, exit 3, no PASS, re-run instruction | cluster down at phase entry, `--only contract` | `phase 2 contract: BLOCKED (Postgres 127.0.0.1:5433 unreachable ... ) - re-run required`; summary line shows the BLOCKED text, not PASS; final line `RELEASE CHECK: BLOCKED (infrastructure, exit 3) - re-run: bash scripts/release-check.sh --only contract; a BLOCKED must never be reported as PASS`; process exit **3**. PASS (pre-run connectivity path only) |
| 8 | Mid-run postmaster kill → BLOCKED with Schemathesis exit 0 | — | **builder-claimed, not re-verified** (my kill choreography lost to the device reaper). Code reading supports it: `classify_contract_pass` consults the post-pass `pg_isready` and the narrow `BLOCKED_SIG`, and `probe_liveness` runs after every pass before classification (lines ~470-520). |
| 9 | Clean full PASS (`RELEASE CHECK: PASS`, exit 0) | — | **builder-claimed, not re-verified** (bg_39 was SIGKILLed mid-pass-A by the device after printing the isolation + pass A lines) |
| 10 | `scripts/check.sh` green (39 passed) | — | **builder-claimed, not re-verified**; the load-bearing part (script untouched) is covered by #2/#3 |
| 11 | exit 3 has no other meaning in this script | `grep -n "exit 3"` | exactly one occurrence, the BLOCKED terminator at line 685. No `--only` caller or mutation-phase branch exits 3. PASS |
| 12 | Trap scope | `grep -n trap` / read | `trap cleanup EXIT INT TERM` at line 228, installed before provisioning (line ~290) and before both uvicorn starts; `cleanup` stops the server, stops a script-started cluster and drops `$RC_DB` when `RC_DB_CREATED=1`. Passes run in the main shell (no subshell around the phase body), so an in-pass failure or Ctrl-C reaches the trap. PASS |
| 13 | Admin path correctness | `grep runuser pgtest createdb` in knowledge/local-postgres.md | doc line 31: everything runs as `pgtest` via `runuser` (Postgres refuses uid 0); clinic role has no CREATEDB, so `runuser -u pgtest -- createdb` is the documented single right path, same as pg-local.sh `ensure_db`. PASS |
| 14 | Per-pass log separation | `ls .release-work/` | `uvicorn-passA.log`, `uvicorn-passB.log` distinct files. PASS |
| 15 | No `*_rc_*` leftover after the successful scratch run | cluster listing | none (the run's own line `isolation: dropped per-invocation contract database clinic_rc_30514`). PASS for clean-exit runs; see finding 3 for the SIGKILL case. |
| 16 | Gate 15 (TypeScript) | — | N/A: shell-only change, no TS in this repo. |
| 17 | Security (gate 9: code-review/api-security subset) | read of new section + run output | `.env` never read (script comments say the app falls back to env only, harness supplies no DSN from .env); evidence lines print `X-API-Key (scratch value)`, never the key; seeded payload is fixture data; hard-coded `5433`/`127.0.0.1` are the documented harness contract (gate 5, justified, same literals as pg-local.sh). PASS |

## Findings

1. **[warn, gate 1/6, design] Global side-effect plumbing instead of return values.** `provision_contract_db` sets `RC_DB` as a global; `classify_contract_pass` sets `PASS_STATUS` as a global and the caller copies it to `PASS_STATUS_A/B`; `probe_liveness` sets `PG_LIVENESS`/`PG_LIVENESS_MSG` and calls `return 0` unconditionally (line ~330 region) so its exit status carries no meaning while callers ignore it. Each function still does one job, and this is the file's existing idiom, so it is not a blocker — but `PASS_STATUS`-via-global plus the copy is exactly the kind of hidden channel that hides a misclassification later. Suggested: `provision_contract_db` echoes the name on stdout; `classify_contract_pass` echoes `ok|fail|blocked`. Disposition: FIX (non-blocking).

2. **[warn, gate 8, correctness] A broken `POST /reset` is classified BLOCKED (infrastructure), not FAIL.** `seed_contract_db` failure is BLOCKED on both passes, and BLOCKED promises "re-run required". A genuine `/reset` regression (app defect) therefore produces an infrastructure verdict and an operator loop of re-runs instead of a red failure. The narrow signature is right for connection collapse, but seeding runs through application code and can fail for application reasons. Suggested: when `curl` returns a 5xx/JSON body rather than a transport failure, classify `fail` with evidence. Disposition: FIX (non-blocking).

3. **[warn, gate 11/12, correctness] No stale-`*_rc_*` sweep; SIGKILL orphans are silent.** `trap cleanup EXIT INT TERM` cannot run on SIGKILL, and this device reaps long runs (I produced exit 137 on a contract run myself). Each orphan is `clinic_rc_<pid>` on the scratch cluster with no owner record and no discovery path; nothing at provision time lists or reaps them, so repeated reaps accumulate databases until someone notices by hand. Also `RC_DB=${PG_DB%_test}_rc_$$` reuses a recycled PID, so an orphan with the same name makes `createdb` fail and the phase reports BLOCKED rather than recovering. Suggested: at provision time, list `%_rc_%` databases and drop those with no backend in `pg_stat_activity` and an age over the run budget. Disposition: FIX (non-blocking, but this is the one that will bite on this phone).

4. **[note, gate 6/12, design] Cluster lifecycle is not concurrency-safe.** `ensure_pg` starts the workspace cluster as a child and the trap stops it "for the duration of this pass". Two simultaneous invocations (e.g. a fast-gate run alongside a contract run, or a developer's own `pg-local.sh run` session) will kill each other's cluster mid-pass, which then surfaces as BLOCKED. Single-operator harness, so tolerable; document it or make the script never stop a cluster it did not start. Disposition: NOTE.

5. **[note, gate 5, design] Contract phase only supports the loopback scratch cluster.** `provision_contract_db` refuses any `PG_HOST` that is not loopback and any `PG_PORT` other than `5433`. That is correct for the documented harness and is a conscious, printed refusal, but it means `--only contract` can never run against a provided DSN. Disposition: NOTE (accepted; the BLOCKED message states the constraint).

6. **[note, gate 3/device, lookahead] Cost on phone-class hardware.** Two uvicorn starts, two database creations/drops, two `/reset` seeds and four `pg_isready` probes add roughly 15-25 s over one shared-server design, and each pass re-runs filter discovery through the OpenAPI document. Measured total 197 s for contract-only in the scratch copy, against a device that reaps long runs. This is the price of the isolation and it is the right trade, but the contract phase now sits close enough to the reaper window that finding 3's orphan path is likely, not theoretical. Disposition: NOTE.

7. **[note, gate 2, correctness] `fast` gate and `mutation` phase do not need this isolation.** `fast` uses `scripts/check.sh` against the shared `clinic_test` inside one process invocation (check.sh owns its own setup/teardown), and `mutation` extracts pure functions from `api/` with no database at all. Neither can collide with a per-invocation `*_rc_*` database, and neither runs during the contract phase in a single invocation. Same isolation is therefore **not** warranted there; the only residual risk is the shared cluster lifecycle (finding 4). Disposition: NOTE (no change).

## Rebuttals

No builder rebuttal was present in the reviewed artifacts for this unit; issue 4 of CRITIC-U5F-R2 was treated as the constraint list and is satisfied by findings-free items 5, 11, 12, 13 above.

## Closing gate answer

**Is scripts/release-check.sh trustworthy as the pre-release gate on this device now?** Yes, as a PASS-with-notes: the failure and BLOCKED classifications are distinct and evidence-backed, the per-invocation database cannot leak state between runs on a clean exit, check.sh/api/tests are provably untouched, and exit 3 is unambiguous. The residual risk is not misclassification but orphaned `*_rc_*` databases after a device reap (finding 3) plus the concurrency caveat (finding 4); both are hygiene, not gate-integrity problems. The same isolation should NOT be extended to the fast gate or the mutation phase (finding 7): they are genuinely safe on the shared database / no database respectively.

**Disposition of findings:** 1, 2, 3 → FIX (non-blocking, next hygiene pass); 4, 5, 6, 7 → NOTE.

Scratch copy /workspace/_scratch_rc deleted after verification; the repo working tree was never modified and no git write commands were run.
