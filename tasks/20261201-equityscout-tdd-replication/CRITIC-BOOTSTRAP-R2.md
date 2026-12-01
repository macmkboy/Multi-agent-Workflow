# CRITIC R2 - tools/bootstrap-tdd.sh fix unit

Reviewed: `tools/bootstrap-tdd.sh` (709 lines), `tools/bootstrap-tdd-README.md`, `BOOT-FIX-STATUS.md`.
Prior report: `CRITIC-BOOTSTRAP.md` (PASS-with-notes). No git writes, no `.env` read, no touching
`/workspace/clinic-booking-py` or `/workspace/equityscout`. All scratch under
`/workspace/_scratch_boot_crit`, deleted before finishing (confirmed absent).

## Verification table

| # | Command / check | Result |
|---|---|---|
| 1 | `grep -c clinic tools/bootstrap-tdd.sh` | `0` |
| 2 | Scaffold `/workspace/_scratch_boot_crit/My-Cool.Repo!` (psycopg pyproject) | identity: `my_cool_repo_test` as role `my_cool_repo`, source "derived from repo name"; `TEST_DSN_DEFAULT = .../my_cool_repo_test`, `SCRATCH_DATABASE = "my_cool_repo_test"`; gate `test DB:` branch present |
| 3 | Scaffold `9lead` (leading digit) | exit 2: "test database name is not a valid Postgres identifier (derived from repo name): 9lead_test" |
| 4 | `BOOTSTRAP_TEST_DB=envdb BOOTSTRAP_TEST_USER=envuser` on `Override-Repo` | env wins over derivation, source named in log |
| 5 | `--test-db=flagdb --test-user flaguser` on same repo | `TEST_DSN_DEFAULT = postgres://flaguser@127.0.0.1:5433/flagdb`; flag wins (code order 95-98: env then flag) |
| 6 | Real gate run, broken toolchain (uv cannot install psycopg) | `test DB: UNRESOLVED (tests/dsn_env.py exit 2 printed no field line)` then `NOT DONE` |
| 7 | Direct `python3 tests/dsn_env.py` with non-loopback DSN + password | verdict field `refused`, note names `my_cool_repo_test`, password hits `0`, rc 2 |
| 8 | Direct module, default | `ok\x1f127.0.0.1\x1f5433\x1fmy_cool_repo_test\x1fmy_cool_repo\x1f\x1f`, rc 0 |
| 9 | TS throwaway, typescript 5.9.3 installed (1 package, 9s) | stack `node/ts`; gate ran `tsc --noEmit (.; gate 15)`; `--listFilesOnly` matched `src/index.ts` (1) |
| 10 | RED with `const n: number = s.toUpperCase()` | `error TS2322`, stage line `tsc --noEmit: 2`, `gate_exit=1` |
| 11 | GREEN after fix | `tsc --noEmit: 0`, `DONE: check.sh exit 0` |
| 12 | Bare TS repo, no lint/format/test scripts | `eslint SKIPPED`, `prettier SKIPPED`, `node tests SKIPPED`, `DONE: check.sh exit 0` |
| 13 | `bash -n tools/bootstrap-tdd.sh` | OK |

## Per-claim adjudication

### Claim 1 (FINDING 1, hard-coded `clinic`) - ACCEPT, fixed
Zero occurrences. Derivation, prettification, validation, precedence and consistency across log /
`dsn_env.py` / gate / refusal text all reproduced. Leading-digit names exit 2 with the offending
value and the accepted pattern, not a silent sanitise. The non-loopback probe refusal cannot be
reached by a bad derived name because validation runs at parse time. Note (gate 13, correctness):
`My-Cool.Repo!` -> `my_cool_repo` collapses and trims correctly.

### Claim 2 (FINDING 3, TS proof) - ACCEPT, real
Installed typescript 5.9.3 myself (npm, local). Detection, repo-local `tsc -p tsconfig.json
--noEmit`, non-empty root (`src/index.ts` in `--listFilesOnly`), genuine TS2322 RED naming the
stage with gate exit 1, GREEN exit 0. Gate 15 satisfied for the node/ts branch of this tool.

### Claim 3 (FINDING 2 rebuttal, "bare repo can never be falsely green") - REBUTTAL PARTLY UPHELD
The python path holds: zero-test python repo -> pytest exit 5 -> `NOT DONE`. The node/ts path does
NOT hold: a bare TS repo with a tsconfig and no lint/format/test scripts goes
`DONE: check.sh exit 0` with `node tests SKIPPED` (verification row 12). The rebuttal's universal
claim is false; it is true only for python (and TS repos carrying a `test` script). Filed as
finding 1 below, warn.

### Claim 4 (new defect: verdict-field branching) - ACCEPT, fixed
Gate parses the module's own `refused` field, skips pytest and prints `DSN RULE REFUSED`; any other
non-zero exit prints `UNRESOLVED`, never "refused". Observed live: a real toolchain failure
(psycopg install error) printed UNRESOLVED; a real non-loopback DSN produced `refused` with the
repo's own scratch DB named and the password absent. The one path not exercised end-to-end is
gate-printed REFUSED (inside the throwaway uv run installs psycopg, which fails offline), so the
gate's REFUSED branch is verified structurally against the exact field format the module emits.
That is honest evidence, not a skip: both ends verified, only the wiring between them is by
inspection.

### Claim 5 (admitted gap: derived DB never physically created) - JUDGEMENT: keep it manual, but make the failure loud
Recommendation: do NOT have `bootstrap-tdd.sh` create the database or role. A generator that
mutates a shared cluster needs admin credentials it should not hold, and a silent CREATE DATABASE
is a side effect far beyond "write three files". Accept the documented manual step, but tighten it
two ways:
1. the generated gate must distinguish "DSN resolved but database absent" from a passing probe
   (today `pg_isready` only proves the server listens) - print an explicit
   `test DB: <db> NOT FOUND on <host:port>` and exit 1;
2. the note must be a numbered README step whose completion is a listed pre-flight item in the
   adoption unit's spec, not a footnote.
For EquityScout's adoption unit this is a must-do-first: `equityscout_test` (role `equityscout`)
must exist on the scratch cluster before the first gate run, else the unit's first gate goes red
for an environmental reason and looks like a tool regression.

## New findings

1. **warn / gate 15, gate 1 (test-value panel) / FIX before the next non-test TS repo** - node/ts
   gate is green with zero tests because `npm test` absence is a SKIPPED stage, not a failure
   (python treats pytest exit 5 as red). EquityScout does ship a test script, so this does not
   block the adoption unit, but the tool should fail closed when a detected node repo has no
   `test` script (or print `NOT DONE: no test script wired`).
2. **note / gate 6 (design panel)** - the gate calls `npx tsc`; when no local typescript is
   installed npx will fetch from the registry, making a hermetic gate depend on the network.
   Prefer `./node_modules/.bin/tsc` when present and treat a missing local compiler as a named,
   red stage.
3. **note / gate 12** - precedence is flag > env > derivative in code and in the two live cases
   tried, but no test asserts flag-beats-env with both set at once; a one-line fixture would close
   it.

## Bottom line

**Is bootstrap-tdd.sh now safe to use as the adoption unit for EquityScout, and what must be done first?**
Yes for EquityScout specifically - prerequisite: create `equityscout_test` (role `equityscout`) on
the scratch cluster and record it in the unit's pre-flight, and wire EquityScout's real
`typecheck`/`test`/`lint` scripts so the gate has something to run; no code change to the tool is
required first, finding 1 is a follow-up for future non-test TS repos.

## Closing

All three builder claims stand: the hard-coded `clinic` identity is gone and replaced by a
validated, overridable derivation that I reproduced for awkward and leading-digit names including
the exit-2 refusal; the TypeScript branch is real, with a locally installed tsc 5.9.3 proving
non-empty source coverage, a TS2322 red at exit 1 and a green exit 0 after the fix; and the gate
now separates a genuine DSN refusal (redacted, names the repo's own database) from a broken
toolchain, which I saw print UNRESOLVED instead of a false refusal. The Finding 2 rebuttal is only
half right: python repos cannot go falsely green, but a bare node/ts repo with no test script can,
which I recorded as a warned follow-up rather than a blocker since EquityScout ships tests. Verdict:
PASS-with-notes. The builder's admitted provisioning gap should stay manual (a scaffolder must not
create shared-cluster databases), but the adoption unit must create `equityscout_test` first and
the gate should report a resolved-but-missing database distinctly from a listening server.