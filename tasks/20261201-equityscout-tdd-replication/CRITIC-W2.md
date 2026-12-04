# CRITIC-W2 — W2-BOOTSTRAP-AUTOWIRE (blind adversarial re-review)

Verdict: PASS

## Verification table

| # | Check | Command / method | Result |
|---|-------|-----------------|--------|
| 1 | Scope: HEAD is the W2 unit; only tools/ + task logs touched | `git show --stat HEAD` | PASS — bootstrap-tdd.sh, README, autowire.sh (new), db_existence/node_fail_closed/ts_local_compiler extended; no clinic-booking-py, no pg-local.sh, no tools/check.sh |
| 2 | Py `tests/` + pyproject -> real pytest | own repo `_w2critic/py_tests` (tests/test_ok.py, pyproject, [dependency-groups] dev, [tool.mypy]) | PASS — `PYTEST_WIRED="wired"`, `PYTEST_TARGET="tests"`, `# Detected test command: uv run --group dev pytest -q -x tests` |
| 3 | Dev-deps `[dependency-groups] dev` | py_tests | PASS — `DEV_DEPS_STATE="wired"`, `UV_RUN_FLAGS="--group dev"` |
| 4 | Dev-deps `[project.optional-dependencies] dev` | own repo p2 | PASS — `--extra dev`, signal "project.optional-dependencies dev extra" |
| 5 | Dev-deps `[tool.uv] dev-dependencies` | own repo p3 | PASS — `UV_RUN_FLAGS=""` (no invented flag), signal named |
| 6 | Dev-deps `requirements-dev.txt` | own repo p4 | PASS — state `hint`, prints `pip install -r requirements-dev.txt`, `UV_RUN_FLAGS=""` (no uv flag invented) |
| 7 | No-signal python dev-deps prints exact fallback | own repo bare_py | PASS — literal `test deps: not wired - no [dependency-groups] dev, no dev extra and no requirements-dev.txt` |
| 8 | pytest config in root wins (pytest.ini) | own repo p1 (pytest.ini + tests/) | PASS — signal `pytest config: pytest.ini`, `PYTEST_TARGET=""` (config supplies testpaths; no path invented) |
| 9 | mypy via `[tool.mypy]` | py_tests | PASS — `MYPY_CONFIG="pyproject.toml [tool.mypy]"`, stage named |
| 10 | mypy via `mypy.ini` | own repo my1 | PASS — `MYPY_CONFIG="mypy.ini"` |
| 11 | mypy via `.mypy.ini` | own repo my2 | PASS — `MYPY_CONFIG=".mypy.ini"` |
| 12 | mypy via `setup.cfg [mypy]` | own repo my3 | PASS — `MYPY_CONFIG="setup.cfg [mypy]"` |
| 13 | mypy absent prints named gap, gate stays green | bare_py | PASS — `mypy (.): not wired - no mypy config (...)`; gate rc=1 only because pytest is unwired (test-exec gap), not mypy |
| 14 | Node `scripts.test` -> npm run test | own repo n1 (scripts.test=node --test + a.test.js) | PASS — `node tests (.): 0`, real 1-passing-test run, gate rc=0 |
| 15 | vitest config + repo-local bin -> `node_modules/.bin/vitest run` | own repo n2 (vitest.config.ts + stub bin) | PASS — `VITEST_STUB run`, stage `vitest run (.): 0`, rc=0 |
| 16 | jest config + repo-local bin -> `node_modules/.bin/jest --ci` | own repo n3 (jest.config.js + stub bin) | PASS — `JEST_STUB --ci`, rc=0 |
| 17 | node test files, no runner named -> `node --test` | own repo n4 (smoke.test.mjs) | PASS — `node --test (.): 0`, rc=0 |
| 18 | typecheck alias script -> `npm run <script>` | own repo n5 (`check:types`) | PASS — `== tsc typecheck (.; gate 15; npm run check:types) ==`; stage ran the repo's own entry point (exits 127 here only because tsc is genuinely not installed, which correctly reddens — wiring is correct) |
| 19 | tsconfig + repo-local tsc -> `tsc --project ... --noEmit` | own repo n6 (tsconfig + stub node_modules/.bin/tsc) | PASS — `TSC_STUB --project tsconfig.json --noEmit --pretty false`, rc=0 |
| 20 | No test signal -> exact fallback, nothing fabricated | own repo n7 | PASS — `node test (.): not wired - no test script or jest/vitest config found` + NOT DONE; no invented command |
| 21 | Tooling-absence keeps gate exit 0 | n2/n3/n4/ts fixture D | PASS — typecheck gap printed, gate DONE exit 0 |
| 22 | Wired test that fails stays red (fail-closed) | own repos fail_py, fail_node | PASS — pytest (.): 1 -> rc=1; node test failing -> rc=1; no DONE line |
| 23 | Generated gate has no executable `npx` | grep npx py_tests/n1/n2 scripts/check.sh | PASS — 3 hits, all inside `echo "... will not fetch ... through npx"` prose strings; no command position |
| 24 | Generated gate never calls `pg-local.sh ensure` | grep -E 'pg-local\.sh (ensure|run)' on generated gates | PASS — only an `echo` label line describing the operator's `run` step; no execution |
| 25 | No new heavy 3rd-party dep; no pip/npm install in generator | grep tools/*.sh for installs/imports; git show --stat | PASS — only `DEV_DEPS_HINT` prose strings (`pip install -r ...`); nothing installed |
| 26 | clinic-booking-py untouched | `git show --stat HEAD | grep -i clinic` | PASS — no match (rc=1) |
| 27 | `bash tools/check.sh` exit 0 (own background task) | bg_96 `bash check.sh` in tools/ | PASS — `DONE: tools/check.sh exit 0`, EXIT=0 at 04:15:40 |
| 28 | All 6 fixtures green | within check.sh output | PASS — autowire, db_existence, node_fail_closed, precedence, scratch_symlink_guard, ts_local_compiler each `fixture <name>: 0` |
| 29 | `bash -n` all shell files | check.sh bash-n stage | PASS — 10/10 rc 0 (bootstrap, check, pg-local, all fixtures) |
| 30 | FIXTURE_HELPERS single declaration | `grep -rn FIXTURE_HELPERS= tools/` | PASS — exactly one (fixture_lib.sh:181) |
| 31 | no-foreign-names clean | check.sh stage | PASS — every tools/ file "clean" |
| 32 | Fixture inventory covers every fixtures/ file | check.sh stage | PASS — rc 0, no undeclared file |
| 33 | Escalation: node repo, no test signal -> fail-closed RED | own repo n7 + node_fail_closed fixture A | KEPT-RED — see Findings F-1 (my call: correct) |

## Findings

### F-1 (note, design, gate 1 — no action) — Escalation resolved in the unit's favour
The plan wanted a node repo with no test signal to exit 0; the unit kept it RED. I judge the unit
correct, independently: `node_fail_closed.sh` case A asserts exactly `no test script wired in`, a
`NOT DONE` verdict, and `reject_line "DONE: check.sh exit 0"`, and CRITIC-BOOTSTRAP-R2 canon is
"a detected node/TS package that runs no tests cannot certify itself as done". A done-gate that calls
an untested package done is vacuous; the plan's exit-0 was the weaker position. Keeping RED is the
honest, canonical behaviour and is consistent with the python path (unwired pytest also red). No fix
wanted; the plan text, not the code, is the stale artefact.

### F-2 (note, lookahead, gate 1) — Deliberately-not-wired runners are a named residual, not a defect
mocha / playwright / cypress / ava are not wired: a package whose only signal is e.g. a
`playwright.config.ts` and no `scripts.test` has no recognised runner, so it falls to
`not wired - no test script or jest/vitest config found` (or, if test files exist, `node --test`).
This is documented in the README's "What it deliberately does NOT do" style and is the conservative
choice (never invent a runner); it is a residual limitation, not a fabrication or a silent pass.

### F-3 (note, design, gate 1) — Typecheck alias set is fixed at four names
`typecheck | type-check | ts-check | check:types` is the whole alias set. A repo whose script is named
e.g. `types` or `tsc` gets the tsconfig fallback (or the named gap) instead of its own script. Documented
in the README; acceptable scope, residual noted for the next wave.

### F-4 (note, test-value, gate 1) — Fixture coverage of the source-signal ladder is strong
autowire.sh carries pytest ladder A/A2/B/C/E and dev-deps D1/D2/D3 plus mypy on/off; combined with my
independent repos (p1-p4, my1-my3, n1-n7) every documented detection rule fires on a real signal and
every gap prints its named reason. No vacuous suite found: gaps and wired cases are both asserted, and
RED cases assert the `reject_line` that DONE must be absent.

## Rebuttals

None — the builder did not file a rebuttal against this review (blind re-review of a fixed HEAD).

## Closing

The W2-BOOTSTRAP-AUTOWIRE unit does what it says: the generator reads the target repo's own test
layout, dev-dependency source, mypy config, node scripts and tsconfig and bakes the corresponding real
command into the generated gate, and prints an honest `not wired - <reason>` for every class that has no
signal — never a placeholder, never a fabricated flag, never an `npx` fetch. I re-derived this on 17 of my
own throwaway repos (python pytest-config/tests/conftest/root-file ladders, all four dev-deps sources,
all four mypy config shapes, node scripts.test/vitest/jest/node-test-files, typecheck alias, tsconfig +
repo-local tsc) and confirmed each wired command is the one a human would have typed; no-signal repos
print the exact documented fallback and fabricate nothing; tooling gaps stay green while a genuinely
failing wired test stays red. Invariants hold: no executable `npx`, no `pg-local.sh ensure` in any
generated gate, no new dependency, clinic-booking-py untouched, `tools/check.sh` and `pg-local.sh`
unmodified. `bash tools/check.sh` (my own background task) exits 0 at 04:15:40 with all six fixtures
green, bash -n 10/10, FIXTURE_HELPERS single, no-foreign-names clean. The escalated design conflict is
resolved in the unit's favour: keeping a test-less node package RED is the canonical, non-vacuous
choice, and the plan's exit-0 was the stale artefact. Residuals are the documented non-wired runners
(mocha/playwright/cypress/ava) and the four-name typecheck alias set — both conservative, both named.
Verdict: PASS.
