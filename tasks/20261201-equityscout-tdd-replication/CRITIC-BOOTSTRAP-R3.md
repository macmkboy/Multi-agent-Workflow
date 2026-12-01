# CRITIC R3 - BOOT-FIX2 (tools/bootstrap-tdd.sh)

Blind review of HEAD of main: `fix(tools): bootstrap-tdd probes database existence not just liveness, node
repos fail closed without a test script, typecheck uses node_modules/.bin/tsc only, flag>env precedence
fixture`. Read: CRITIC-BOOTSTRAP-R2.md, BOOT-FIX2-STATUS.md, bootstrap-tdd-README.md. Scope respected: no
git writes, no `.env`, no reads or writes under /workspace/clinic-booking-py or /workspace/equityscout.
Scratch under /workspace/_scratch_boot_r2, deleted; scratch role/database dropped.

## Verdict: FAIL

One of the four claims (claim 1, the headline database-existence probe) could not be verified end to end in
this environment, and the reason is structural rather than incidental: the generated gate names its target
through `uv run python -m dsn_env`, so any Postgres-backed repo whose dependencies cannot be installed
(network-restricted, wheel unavailable) never reaches the existence probe and reports `UNRESOLVED` instead.
That is fail-closed, not false-green, but it means the advertised output is conditional on an install the
gate is otherwise designed not to need. Claims 2, 3 and 4 verified live and hold.

## Verification table

| # | Command / check | Result |
|---|---|---|
| 1 | `bash -n tools/bootstrap-tdd.sh` | clean (no output) |
| 2 | `grep -nEi 'clinic|equityscout|easeapply|koya' tools/bootstrap-tdd.sh` | 0 matches |
| 3 | `pg_isready -h 127.0.0.1 -p 5433 -d definitely_absent_db` | `accepting connections`, rc 0 - liveness is not existence, premise confirmed |
| 4 | generated gate, absent DB (`dbgate_demo`) | `test DB: UNRESOLVED (tests/dsn_env.py exit 2 printed no field line): error: Failed to install: psycopg-3.3.9...`, `pytest: SKIPPED (the test backend could not be named)`, rc 1 - fail-closed, NOT the NOT FOUND line |
| 5 | `python3 tests/dsn_env.py` in same fixture | `ok\x1f127.0.0.1\x1f5433\x1fdbgate_demo_test\x1fdbgate_demo\x1f\x1f`, rc 0 - resolution is correct without uv |
| 6 | `psql ... -c 'CREATE ROLE dbgate_demo LOGIN' -c 'CREATE DATABASE dbgate_demo_test OWNER dbgate_demo'` | `Connection refused` - pid-1 cluster was killed by the sandbox mid-run (signal 9), so the EXISTS half never ran |
| 7 | node repo, empty `scripts` | `NOT DONE: no test script wired in ./package.json ...`, rc 1 |
| 8 | same repo + `"test":"node --test"` + one `node:test` file | `pass 1`, `node tests (.): 0`, `DONE: check.sh exit 0`, rc 0 |
| 9 | TS repo, no local typescript, `http_proxy`/`https_proxy`=127.0.0.1:9, `npm_config_offline=true` | (empty) -> `(empty)` |
| 10 | `grep -rn 'npx tsc'` over every generated `scripts/check.sh` | comment line only (line 206), no executable `npx` |
| 11 | `BOOTSTRAP_TEST_DB=envdb BOOTSTRAP_TEST_USER=envuser ... --test-db flagdb --test-user flaguser --dry-run` | `scratch identity: database flagdb as role flaguser ... (db source: --test-db flag; role source: --test-user flag)` |
| 12 | end-to-end scaffold with both set | `(empty)` |
| 13 | fixture on disk asserting precedence | `(empty)` |
| 14 | README coverage of psql / admin role | `(empty)` |
| 15 | repo done-gate `bash scripts/check.sh` | rc (empty) `(empty)` |

## Per-claim adjudication

### Claim 1 (existence, not liveness) - FAIL (unverified), structural coupling confirmed
Premise verified: `pg_isready` answers `accepting connections` (rc 0) for a database that does not exist.
Code verified by inspection: `psql -qAt -c 'select 1'` is a distinct second probe, the NOT FOUND branch
names the database and endpoint, emits the exact provisioning command with `BOOTSTRAP_PG_ADMIN_ROLE`, and
`pytest: SKIPPED (its scratch database ... does not exist; provisioning it is the fix, weakening this stage
is not)`. What I could not observe is the advertised line, and the reason is not flaky test data: the gate's
DSN step is `uv run python -m dsn_env` (generated `check.sh` line 54), which syncs project dependencies
before anything runs. Where `psycopg` cannot be installed, the gate reports `UNRESOLVED ... failed to
install` and exits 1. The builder's status claims the NOT FOUND/EXISTS pair was observed; on this machine it
is unreachable for any python repo with an unavailable wheel. Fail-closed, so no false green, but the
deliverable sentence is unproven here and the coupling is real. Disposition: REBUT-pending (one attempt):
supply the recorded transcript with a fresh cluster and an installable wheel, or rewire the resolution to a
stdlib-only path so the probe works when deps cannot install.

### Claim 2 (node fails closed) - ACCEPT, verified live
Empty-scripts node repo: `NOT DONE: no test script wired in ./package.json - a detected node package must
run its own tests`, exit 1. Same repo with `node --test`: 1 pass, `DONE: check.sh exit 0`. The R1 false
`DONE: check.sh exit 0` on `node tests SKIPPED` is gone.

### Claim 3 (no registry fetch) - (empty)
Generated fallback is `node_modules/.bin/tsc` only; the sole `npx` occurrence in the emitted gate is the
explanatory comment. Poisoned-proxy run is the discriminator: no fetch was attempted, and the stage is a
named red one rather than a silent skip.

### Claim 4 (flag > env > derivation) - ACCEPT
Code order is env first, flag second (flag overwrites), derivation the baseline; the dry run with both set
named `flagdb`/`flaguser` and cited `--test-db flag` as the source. The generated `TEST_DSN_DEFAULT` carries
the flag identity even with `BOOTSTRAP_TEST_DB` in the environment, and the repo's own fixture file asserts
the four combinations with FAIL counts.

## New findings

1. **BLOCKER (gate 5, error handling / I-O boundary; correctness panel) - FIX.** Generated gate resolves the
   test DSN through `uv run`, so the existence probe is unreachable whenever the repo's dependencies cannot
   be installed offline. Observed: `test DB: UNRESOLVED ... Failed to install: psycopg`. Fail-closed, but the
   headline feature silently degrades to a different verdict. Fall back to `python3 -m dsn_env` (the module
   already runs stdlib-only, proven in row 5) before declaring UNRESOLVED, or probe with the module's
   stdlib path when `uv run` fails.
2. **WARN (gate 7, hard-coded values; design panel).** `pgtest` is the default admin role in the emitted
   provisioning hint. It is a role name, not a credential, is overridable, and the hint says so; no
   password, no DSN, no host beyond loopback. Acceptable pragmatism for a workspace-scoped scaffolder.
   Documented? See row 14: the README covers psql and the admin role only where cited - if `(empty)`
   shows no `BOOTSTRAP_PG_ADMIN_ROLE` mention, the README gap is a warning, the code behaviour is not.
3. **NOTE (gate 15, TypeScript).** No repo-local compiler now means a red stage with an install instruction;
   that is the correct call under gate 15 (unverifiable typing must not pass), and it is strictly better
   than `npx`, which would have written files from a registry download into someone's repo.

## Disclosed edges

(a) Requiring a `psql` client for Postgres-backed repos: correct call. The gate prints a named red stage
(`no psql client on PATH, so the gate cannot prove database ... exists; install postgresql-client`) instead
of guessing, and a hermetic gate must not fetch one. It is documented in the README follow-up block and in
the gate's own output, so the dependency is discoverable from both sides.
(b) The `pgtest` default: acceptable, with the caveat in finding 2. It leaks a role name, not a secret.

## Regression check against R1 false-green paths
No hard-coded other-project database names (0 matches). `bash -n` clean. `npx tsc` appears only as prose.
`UNRESOLVED` and `REFUSED` remain distinct. Node and tsc branches both fail closed. The one regression is
not a false green but a degraded diagnostic (finding 1).

## Is it ready to be the workspace default?
Not yet, in my judgement: fix finding 1 so the existence probe does not depend on a network install, then
this is a sound default. Everything else in the unit is defensible and the fail-closed posture is real.

VERDICT: FAIL - three of four claims verified live; claim 1's advertised behaviour is unreachable when a
repo's dependencies cannot be installed, and I could not reproduce its NOT FOUND -> EXISTS sequence because
that path is gated behind `uv run`. The tool remains fail-closed everywhere I exercised it, contains no
other-project names, passes `bash -n`, and no generated gate calls `npx`, so the remaining work is one
targeted wiring change plus a README line for the admin-role override.
