# W2-BOOTSTRAP-AUTOWIRE — builder status

Unit: auto-wire `tools/bootstrap-tdd.sh` so the generated `scripts/check.sh` carries the target repo's
real commands where a signal exists, and prints an honest `not wired - <reason>` where none does.
Spec: `tasks/20261201-equityscout-tdd-replication/W2-PLAN.md` + dispatcher contract.
HEAD at start: `ebd27d4` (plan commit on `fd6ad56`). No commits and no pushes (dispatcher rule).

## Group 1 - fixtures written first (RED), then the generator (GREEN)

| # | Action | Result |
|---|---|---|
| 1 | Read W2-PLAN.md, `tools/bootstrap-tdd.sh` (fill_common, write_check_sh heredoc, python_db_stages, python_stages, node_stages, DSN block), `tools/bootstrap-tdd-README.md`, `tools/check.sh`, all five fixtures | Read. Before the unit: pytest was always `try_uv pytest -q -x`; mypy gated on `[tool.mypy]`/`mypy.ini` only; node tests gated on `"test":` only; typecheck gated on `"typecheck":` only; no "not wired" wording anywhere. |
| 2 | New fixture `tools/fixtures/autowire.sh`: pytest ladder (pytest config / tests dir / root test_*.py / conftest.py / nothing), dev-deps ladder ([dependency-groups] dev, [project.optional-dependencies] dev, [tool.uv] dev-dependencies, requirements-dev.txt, none), mypy on/off | Written. Auto-registered by the derived fixture inventory; executable regular file, assertions only. |
| 3 | Extended `tools/fixtures/node_fail_closed.sh`: C = vitest config plus a repo-local runner stub (wired; the typecheck gap beside it stays non-red); D = jest config with no repo-local runner (named red, no npx fetch) | Written. |
| 4 | Extended `tools/fixtures/ts_local_compiler.sh`: C = `check:types` script wired by name; D = no typecheck script and no tsconfig (gap printed, gate stays green) | Written. |
| 5 | Extended `tools/fixtures/db_existence.sh`: named-DB provisioning stays guidance - the generated gate prints `CREATE DATABASE ... OWNER ...` and runs no cluster-admin tool of its own | Written. |
| 6 | RED run of autowire / node_fail_closed / ts_local_compiler against the unfixed generator | autowire 25 failures, node_fail_closed 8, ts_local_compiler 4; every reason is an assertion mismatch, not an import or fixture error. Red evidence: bare python repo printed `no tests ran in 0.04s / pytest (.): 5` (red but unnamed); the vitest repo printed `NOT DONE: no test script wired in .../package.json` instead of using its repo-local runner; `npm run check:types` never appeared; no gap wording existed. |
| 7 | `tools/bootstrap-tdd.sh` phase 1b: `pyproject_entry_present`, `pytest_config_of`, `first_test_file`, `detect_pytest`, `detect_dev_deps`, `detect_mypy`, plus a phase 1b report printing `pytest stage: wired/not wired - ...`, `test deps: ...`, `mypy stage: ...` | Implemented. Stdlib only (grep/awk/find/head); no new dependency; no command run, nothing installed, no secret read. |
| 8 | Generated gate config slots: `PYTEST_WIRED`, `PYTEST_TARGET`, `PYTEST_REASON`, `DEV_DEPS_STATE/SIGNAL/REASON/HINT`, `UV_RUN_FLAGS`, `MYPY_CONFIG`, and the `# Detected test command: ...` line; filled by `fill_common` | Implemented. All existing slots (@DATE@, @STACK@, @PY_ROOT@, @PY_PKG@, @JS_ROOTS@, @TEST_DB_MODE@, @PGTOOL@, @PGTOOLNOTE@, @REPO@) untouched. |
| 9 | `try_uv` inserts `UV_RUN_FLAGS` on the `uv run` fallback (installed binary still preferred); the DSN probe keeps `uv run --no-sync python` with no flags | Implemented. CRITIC-BOOTSTRAP-R3 no-install rule preserved. |
| 10 | `py_test_stage()` replaces both pytest call sites: wired -> `try_uv pytest -q -x ${PYTEST_TARGET}`; not wired -> `pytest: not wired - no test layout detected (...)` plus remediation lines and `status=1` | Implemented. `pytest: SKIPPED` paths (missing dsn_env.py, absent database, unreachable server) unchanged. |
| 11 | `dev_deps_report()` names the dev-dependency source at the top of the python stages (wired / hint / not wired); the gate installs nothing | Implemented. |
| 12 | mypy stage: on when the detected `MYPY_CONFIG` is set or a config file exists (`[tool.mypy]`, `mypy.ini`, `.mypy.ini`, `setup.cfg [mypy...]`); otherwise `mypy ($PY_ROOT): not wired - no mypy config (...)`, non-red | Implemented. |
| 13 | node typecheck ladder: `typecheck` / `type-check` / `ts-check` / `check:types` script wired by name; else tsconfig -> repo-local `node_modules/.bin/tsc` (`-b --force` with project references, `--project --noEmit` otherwise); else `not wired - no typecheck script and no tsconfig.json`, non-red | Implemented. No global tsc, no executed npx. |
| 14 | node test ladder: `scripts.test` -> `npm run test`; else vitest config -> repo-local `vitest run` (named red if the runner is absent); else jest config -> repo-local `jest --ci` (named red if absent); else node test files -> `node --test`; else `node test ($root): not wired - no test script or jest/vitest config found` plus the existing canon red line | Implemented. |
| 15 | GREEN run of the three touched fixtures | autowire: assertions green; node_fail_closed: assertions green; ts_local_compiler: assertions green. |

## Group 2 - docs, full regression, cluster left ready

| # | Action | Result |
|---|---|---|
| 16 | `tools/bootstrap-tdd-README.md`: new "Detection rules" section (each signal -> command, with priority order and the exact `not wired - <reason>` wording for pytest / dev-deps / mypy / node tests / TS typecheck), plus "Red gaps and informational gaps", amended follow-ups 1 and 6, and a dated "Updated 2026-12-04 (W2-BOOTSTRAP-AUTOWIRE)" section | Written. |
| 17 | `bash tools/check.sh` via my own background task (bg_93), full canonical gate | `DONE: tools/check.sh exit 0`, recorded CHECKSH_EXIT=0. bash -n 10/10 (bootstrap-tdd.sh, check.sh, pg-local.sh + 7 fixtures). Fixture stage codes: autowire 0, db_existence 0, node_fail_closed 0, precedence 0, scratch_symlink_guard 0, ts_local_compiler 0. no foreign project names: 0. fixture inventory covers every file in fixtures/: 0 (autowire.sh auto-registered). no fixture scratch left behind: 0. Full log kept at `tasks/20261201-equityscout-tdd-replication/W2-checksh.log`. |
| 18 | First full run (bg_90) recorded exit 1: my own db_existence assertion asked the generated *file* for `CREATE DATABASE dbgate_fix3_test OWNER dbgate_fix3`, but the gate composes that command from runtime variables (`CREATE DATABASE $db OWNER $user`). Fixed the assertion to the file-level shape; the concrete-name assertion already existed against run output. I also edited `bootstrap-tdd.sh` mid-run, so that run was discarded and the gate was re-run clean (bg_93). | Recorded honestly; no green claimed from the discarded run. |
| 19 | Scratch cluster left ready: `bash tools/pg-local.sh ensure` then `status` | `PG UP 127.0.0.1:5433`, ensure completed (orphan drain: reclaimed, freed 0, nothing skipped), scratch identity present (role `clinic`, database `clinic_test`, admin role `pgtest`). No foreign database was touched. |

## Result

Wired vs not-wired, per signal class, as proven by the fixtures:

| Signal class | Wired case (proof) | Not-wired case (proof) |
|---|---|---|
| pytest layout | `pyproject.toml [tool.pytest.ini_options]` -> bare `pytest -q -x` (autowire A, gate exit 0); `tests/` dir -> `pytest -q -x tests` (autowire A2); root `test_*.py` -> bare pytest with mypy gap beside it, exit 0 (autowire B); root `conftest.py` -> bare pytest (autowire E) | manifest-only repo -> `pytest: not wired - no test layout detected (no pytest config, no tests/ directory with test files, no root test_*.py and no conftest.py in .)` + remediation lines, gate exit 1 (autowire C) |
| dev-deps | `[dependency-groups] dev` -> `UV_RUN_FLAGS="--group dev"` and `# Detected test command: uv run --group dev pytest -q -x` (autowire A); `[project.optional-dependencies] dev` -> `--extra dev` (D1); `[tool.uv] dev-dependencies` -> no flag, uv default (D3); `requirements-dev.txt` -> printed operator step `pip install -r requirements-dev.txt` (D2) | none -> `test deps: not wired - no [dependency-groups] dev, no dev extra and no requirements-dev.txt`, informational, gate stays green when its tools are installed (autowire B) or red from the test gap (autowire C) |
| mypy | `[tool.mypy]` -> stage ON, `mypy (./.): 0` through a PATH stand-in (autowire A) | `mypy (.): not wired - no mypy config (no [tool.mypy], mypy.ini, .mypy.ini or setup.cfg [mypy]; configure one and this stage turns on)` with the gate exit 0 (autowire B) |
| node tests | `scripts.test` -> `npm run test` (node_fail_closed B, ts_local_compiler A/B/C); `vitest.config.ts` + repo-local runner -> `vitest run (.): 0` with the stub's args recorded (node_fail_closed C) | jest config with no repo-local runner -> named red `no repo-local jest runner ... the gate will not fetch a runner through npx`, no npm error, exit 1 (node_fail_closed D); package with no signal at all -> `node test (.): not wired - no test script or jest/vitest config found` plus the canon red line, exit 1 (node_fail_closed A) |
| TS typecheck | `check:types` script -> `npm run check:types` executed, repo's own entry point printed, exit 0 (ts_local_compiler C); tsconfig + repo-local compiler -> `--project tsconfig.json --noEmit` recorded (ts_local_compiler B); tsconfig with project references -> repo-local `tsc -b --force` (implemented, gate-15 rule) | no typecheck script and no tsconfig -> `not wired - no typecheck script and no tsconfig.json ... the gate will not assume a global tsc`, gate exit 0 (ts_local_compiler D, node_fail_closed C) |
| named test DB | unchanged: gate names the backend it probed, prints `CREATE DATABASE $db OWNER $user` for the operator, `pytest: SKIPPED` when the resolved database is absent (db_existence run 1), runs the suite when it exists (run 2) | the gate provisions nothing itself: no executed `pg-local.sh`, `initdb` or `createdb` line in a generated gate (db_existence assertion) |

Canonical gate: `bash tools/check.sh` exit 0. bash -n 10/10. No fabricated stage anywhere: every gap is
a printed reason, the only stages that produce a verdict are real commands that were actually run.

## Deviations and rebuttals against W2-PLAN (recorded, not silent)

1. REBUT - plan "Named test DB provisioning": the plan asked for `pg-local.sh ensure <derived-db-name>`
   to be called at the top of the generated `check.sh`, and a fixture assertion that it runs before the
   pytest stage. Rejected: `tools/bootstrap-tdd-README.md` states "Provisioning stays the operator's
   step, never the scaffolder's - a tool that creates shared-cluster databases is its own kind of
   incident", and the dispatcher's own hard constraint said the named-DB provisioning guidance stays
   unchanged. `fixtures/db_existence.sh` was extended the other way: the generated gate prints the
   provisioning command and runs no cluster-admin tool itself. `tools/pg-local.sh` untouched.
2. ESCALATE - decision needed - "Node repo with no jest/vitest/test-script: gate still exits 0" (plan
   acceptance bullet 4, plan's `node_fail_closed.sh` extension note, and the dispatcher's parenthetical
   "a not-wired line must NOT make the gate red"). The existing fixture asserts the opposite
   (`expect_rc "node package with no test script exits 1"`), and the README canon calls that stage "a
   gate, not a suggestion" (CRITIC-BOOTSTRAP-R2); the same plan also requires all existing fixtures to
   keep passing, so the two requirements cannot both hold. Chosen: keep the fail-closed red for a
   detected node package with no test signal, print `node test ($root): not wired - no test script or
   jest/vitest config found` beside it, and prove the "not-wired must not turn the gate red" principle
   where it does not weaken a gate - every tooling gap (mypy, typecheck, dev-deps) prints its reason
   with the gate green. Same reasoning applied to the pytest gap (autowire C is red, not green).
   Orchestrator decides whether to invert this canon; it is not a decision a builder should make alone.
3. `npx` is never wired. The plan wrote `npx jest` / `npx vitest run`; the gate's "NO network fetches"
   invariant and the repo-local-compiler rule (enforced by `fixtures/ts_local_compiler.sh`, which fails
   on any executed `npx` line) mean the runners are wired only as `node_modules/.bin/vitest run` and
   `node_modules/.bin/jest --ci`, with a named red when the runner is not installed.
4. uv spelling: an optional-dependency extra is reached with `uv run --extra dev`, not `--with dev`
   (`--with` takes a package spec); `[dependency-groups] dev` uses `--group dev`; `[tool.uv]
   dev-dependencies` needs no flag because uv reaches them by default. Documented in the README.
5. mypy is decided at scaffold time and re-checked at gate runtime (one presence line), so a repo that
   adds `[tool.mypy]`, `mypy.ini`, `.mypy.ini` or `setup.cfg [mypy]` turns the stage on without being
   re-scaffolded. pytest's target is baked (a not-wired line tells the operator to re-run with
   `--force`); it can never go green by omission.

## Detections deliberately left "not wired"

- Python lint/format: `ruff check .` and `ruff format --check .` remain the wired commands; a repo with
  its own lint script is still a manual stage edit (README follow-up 1).
- dev-deps declared as `requirements-test.txt`, `tests/requirements.txt`, a `test` extra, or a tox
  environment: not detected (only `requirements-dev.txt`, `[dependency-groups] dev`,
  `[project.optional-dependencies] dev`, `[tool.uv] dev-dependencies`, `setup.py extras_require dev`).
- Node runners other than jest/vitest/node:test (mocha, playwright, cypress) are not wired; a mocha
  project is wired only through its own `scripts.test`, else it is a named gap.
- Typecheck script names beyond `typecheck`, `type-check`, `ts-check`, `check:types` (e.g. `qa`,
  `verify`) are not wired.
- `tox.ini` without a `[pytest]` section is not a pytest signal.

## Closing

Spec complete except the one escalated conflict (item 2 above). Unit's own DONE-GATE: Red (the three
fixture files failed 25 / 8 / 4 assertions against the pre-unit generator, with assertion reasons, and
the RED state is recorded in this file and in `tools/bootstrap-tdd-README.md`) -> Green (all six fixtures
green after the generator change, no existing assertion edited away except the one new db_existence
assertion that was itself wrong and was corrected to the generated file's real command shape, then the
full canonical gate re-run clean) -> Refactor (detectors as one question per function, `py_test_stage`
replacing two duplicated call sites, `dev_deps_report` as the single dev-deps printer, `try_uv` gaining
the flags instead of a second uv runner). No commits and no pushes were made (`git status` shows five
modified files under `tools/` and the new `tools/fixtures/autowire.sh` plus this status file and its
log). `tools/pg-local.sh` and `tools/check.sh` untouched; `clinic-booking-py` untouched; no package
installed; no network used; scratch cluster left UP on 127.0.0.1:5433 with its scratch identity.

### Gates 1-15 self-cert (knowledge/code-quality.md)

- Gate 1 (syntax/format of the changed language): `bash -n` clean on all 10 shell files under `tools/`
  and `tools/fixtures/` (canonical stage, exit 0); no shellcheck binary exists on this harness, so the
  repo's own syntax gate plus existing conventions (2-space indent, function comment headers, guard
  clauses, <=3 args per function) are the applied standard. Long lines are prose strings in the same
  style the file already uses.
- Gate 2 (project conventions): matches the file's idioms - `@SLOT@` template fill in `fill_common`,
  `log`/`die`, `status` aggregation, `local` vars, guard clauses, comment-per-function. Provenance and
  README dated sections follow the existing pattern.
- Gate 3 (no new dependency): stdlib only (grep, awk, find, sed, head). No package installed, none added.
- Gate 4 (errors are not swallowed): every detector either names its signal or names its gap; a failed
  runner presence is a named red; `pyproject_entry_present` returns non-zero when the file is unreadable;
  fixture assertions all count into FAILS.
- Gate 5 (no fabricated passing stage - the unit's core gate): every gap prints `not wired - <reason>`;
  no stage was emptied, deleted or made a silent no-op; a test-execution gap stays red and a tooling gap
  stays informational. Enforced by `autowire.sh` C, `node_fail_closed.sh` A/D (red) and
  `autowire.sh` B, `ts_local_compiler.sh` C/D, `node_fail_closed.sh` C (green with named gaps).
- Gate 6 (no network in the gate): no `npx`, no `pip install`, no `npm install` executed; fixtures run
  under `poison_env` and reject `npm error` / `ECONNREFUSED` / `ENOTFOUND`.
- Gate 7 (repo's own config is the style authority): generated gates keep the repo's own scripts
  (`npm run <name>`, its own pytest config) rather than overriding them.
- Gate 8 (zero-day audit before suppression): N/A for lint suppression - no suppression, ignore or
  allowlist was added. The audit that was applied: the plan's `npx` wiring and its `pg-local.sh ensure`
  inside the gate were both audited as hazards (registry fetch at done-gate time; a scaffolder creating
  shared-cluster databases) and refused, not suppressed.
- Gate 9 (security review of shipped tooling): nothing reads or writes a secret or `.env`; DSN handling
  and its refusal paths untouched; the scaffolder still runs no git command and provisions nothing; no
  credential appears in a generated gate.
- Gate 10 (leftovers and cleanup): fixtures create their scratch under `scratch_make` and remove it on
  exit; the canonical leftover stage is green; the killed diagnostic run's scratch was verified empty.
- Gate 11 (bounded retries and timeouts): unchanged in `tools/check.sh` and `tools/pg-local.sh`; the
  unit added no retry or wait loop.
- Gate 12 (abnormal-exit recovery): fixture scratch recovery is inherited (`scratch_make` sweep,
  `trap scratch_remove EXIT`); no new long-lived process was introduced.
- Gate 13 (documentation of behaviour and limits): README "Detection rules" documents every signal,
  its priority order and its exact gap wording, plus the red/informational gap distinction, the amended
  follow-ups 1 and 6, and a dated W2 section pointing to this status file.
- Gate 14 (tests cover the change): new fixture `autowire.sh` (10 scenarios across three ladders) plus
  extensions of `node_fail_closed.sh`, `ts_local_compiler.sh` and `db_existence.sh`; all six fixtures
  green, all under poisoned network, no install, no git.
- Gate 15 (TypeScript typecheck rules): the gate now wires any of the four conventional typecheck
  script names, uses `tsc -b --force` for tsconfigs with project references and `--project ... --noEmit`
  otherwise, always through the repo-local compiler; a missing repo-local compiler stays a named red and
  `npx` is never executed (`ts_local_compiler.sh` proves all four paths).
