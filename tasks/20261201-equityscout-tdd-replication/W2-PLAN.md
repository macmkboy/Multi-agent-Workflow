# W2-BOOTSTRAP-AUTOWIRE — Planner Spec

## Goal

Upgrade `tools/bootstrap-tdd.sh` so that its emitted `scripts/check.sh` auto-wires real commands
from signals in the target repo, instead of leaving @VAR@ template placeholders a human must patch.
The scaffolded gate must be correct on the first run in the common case, fail closed honestly
(never a fabricated passing stage) in the rare case where no signal is found, and keep every
existing fixture and the canonical `bash tools/check.sh` green.

## Detection Rules

### Python test command (pytest stage)
Priority order:
1. `pyproject.toml` → `[tool.pytest.ini_options]` present → `uv run pytest` (args from any
   `addopts`).
2. `setup.cfg` with `[tool:pytest]` → `uv run pytest`.
3. `pytest.ini` present → `uv run pytest`.
4. `tox.ini` with `[pytest]` section → `uv run pytest`.
5. No signal → @VAR@ template slot line: `echo "pytest not wired - no pytest config detected; add pyproject.toml [tool.pytest.ini_options]"`.

### Dev-deps provisioning (uv group / extra)
Priority:
1. `pyproject.toml` has `[dependency-groups] dev` → `uv run --group dev`.
2. `pyproject.toml` has `[tool.uv]` with `dev-dependencies` → `uv run --group dev` (uv 0.2+ auto).
3. `requirements-dev.txt` exists → `pip install -r requirements-dev.txt` then `python -m pytest`.
4. Neither → emit @VAR@ template slot: `echo "dev-deps not wired - no [dependency-groups] dev or requirements-dev.txt found"`.

### mypy gating
Turn mypy ON only when:
- `pyproject.toml` has `[tool.mypy]`, OR `mypy.ini` exists, OR `.mypy.ini` exists.
Otherwise skip the stage with a printed reason: `echo "mypy skipped - not configured in this repo"`.

### Node/TS test command
Priority:
1. `package.json` `scripts.test` exists → `npm run test`.
2. `jest.config.*` or `vitest.config.*` present → `npx jest` / `npx vitest run` respectively.
3. No signal → @VAR@ template slot: `echo "node test not wired - no test script or jest/vitest config found"`.

### TS typecheck (gate 15)
1. `package.json` `scripts.typecheck` → use it.
2. `tsconfig.json` present → `node_modules/.bin/tsc --noEmit` (project --noEmit for single config,
   -b --force for solution refs).
3. Neither → @VAR@ template slot: `echo "typecheck not wired - no typecheck script and no tsconfig.json"`.

### Named test DB provisioning
- Python+Postgres stack → call `pg-local.sh ensure <derived-db-name>` once at top of generated
  check.sh (idempotent, existing pattern). The DSN in `tests/dsn_env.py` is already wired; add the
  ensure step so the DB exists before tests run.
- Emit `echo "test-db <NAME> ensured" | pg-local.sh ensure <NAME>` at the top of the pytest stage.

## Files to Change

| File | Change |
|---|---|
| `tools/bootstrap-tdd.sh` | Add detection functions (`detect_pytest`, `detect_dev_deps`, `detect_mypy`, `detect_node_test`, `detect_typecheck`); wire results into `write_check_sh`; update the @VAR@ template slots to the exact fail-closed wording above. |
| `tools/bootstrap-tdd-README.md` | Add a "Detection rules" section documenting each signal → command mapping and the fail-closed wording. |
| `tools/fixtures/ts_local_compiler.sh` | Extend the existing fixture with an additional scaffolded-check.sh scenario that has a `typecheck` script and one without, to prove both paths. |
| `tools/fixtures/node_fail_closed.sh` | Extend with a repo that has no test signal, asserting the "not wired" line appears and exit code is still 0 (fail-closed, not a red gate). |
| `tools/fixtures/db_existence.sh` | Add assertion that `pg-local.sh ensure` is invoked before the pytest stage in the generated check.sh. |

## Verification / Acceptance

- [ ] Scaffold a throwaway Python repo with `pyproject.toml [tool.pytest.ini_options]` + `[dependency-groups] dev` + `[tool.mypy]` → generated check.sh has `uv run --group dev pytest` and mypy stage ON.
- [ ] Scaffold the same repo with no mypy config → mypy stage prints "skipped - not configured".
- [ ] Scaffold a throwaway Node repo with `jest.config.js` → generated check.sh has `npx jest`.
- [ ] Scaffold a Node repo with no jest/vitest/test-script → "node test not wired" line present, gate still exits 0 (fail-closed).
- [ ] All existing fixtures (`db_existence.sh`, `ts_local_compiler.sh`, `node_fail_closed.sh`, `precedence.sh`, `scratch_symlink_guard.sh`) still pass.
- [ ] `bash tools/check.sh` (canonical multiagent repo) exits 0.
- [ ] No fabricated passing stage: every @VAR@ template slot line is a printed echo, not a no-op that passes.

## RED/Green Matrix

RED (before change — the gap):
- Existing `ts_local_compiler.sh` and `node_fail_closed.sh` fixtures only test single scenarios; extend them first so they FAIL with @VAR@ template slots, proving the gap.

GREEN (after change):
- All extended fixtures pass; the new detection functions emit correct commands for each signal combination.

## Gates

All 15 gates from `knowledge/code-quality.md` apply. Key gates for this unit:
- Gate 1: shellcheck clean (bash -n + shellcheck if available).
- Gate 5: no fabricated passing stage — fail-closed honesty.
- Gate 8: zero-day audit (N/A — no new dependencies).
- Gate 15: TypeScript typecheck rules (project --noEmit / -b --force).

## Out of Scope

- No real `uv`/`npm` installation during planning or fixture runs.
- No changes to `clinic-booking-py` or any other repo.
- No new third-party dependencies.
- No changes to `pg-local.sh` or `tools/check.sh` (canonical).
