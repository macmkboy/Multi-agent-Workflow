# bootstrap-tdd.sh - usage and limits

`/workspace/multiagent/tools/bootstrap-tdd.sh` scaffolds the harness TDD done-gate
(AGENTS.md "Definition of done") onto a repo. It is the reusable version of what the
20261130-tdd-adoption pilot proved by hand on clinic-booking-py.

## Usage

```bash
bash /workspace/multiagent/tools/bootstrap-tdd.sh <absolute-repo-path> [--dry-run] [--force]
bash /workspace/multiagent/tools/bootstrap-tdd.sh -h          # usage header only
```

- `--dry-run`: full stack detection and target plan, writes nothing. Run this first
  on any repo.
- `--force`: replaces an existing target. Without it the tool reports
  `exists, skipping` and never clobbers (verified 2026-11-30 against
  clinic-booking-py, which has all three files).
- Exit codes: 0 success (including all-skips), 1 write/IO failure, 2 usage/detection error.

## What it does

1. **Detects the stack** from manifests within depth 2 (pyproject.toml /
   requirements.txt / setup.py / uv.lock / package.json / package-lock.json):
   python vs node/ts vs mixed, uv-managed or not, and Postgres usage (psycopg /
   asyncpg / pg8000 / pglite / postgres evidence lines are reported, not guessed).
   The Python project root among several candidates is the test-ready one
   (pytest configured > requirements.txt > tests/ dir; shallower wins ties).
2. **Writes CONSTITUTION.md** (repo root): a generated per-repo header stating gates
   1-15 are authoritative and that the repo's own existing rules/config win on style
   (gate 7), followed by the reusable constitution body verbatim
   (`knowledge/tdd-constitution.md`).
3. **Writes scripts/check.sh**: the fast done-gate skeleton for the detected stack.
   Python: ruff check, ruff format --check, mypy only where `[tool.mypy]`/mypy.ini is
   configured, then pytest. Node/TS packages: lint, format:check, tsc typecheck
   (gate 15 - explicit `typecheck` script, else `npx tsc --project tsconfig.json
   --noEmit --pretty false`), then the package's test script. Every stage echoes its
   exit code; skips print `SKIPPED`/`N/A` with a reason; final line is
   `DONE: check.sh exit 0` or `NOT DONE: check.sh exit 1`. No Docker, no network.
4. **Writes tests/dsn_env.py** (Python+Postgres repos only): the proven single-DSN
   test rule - `TEST_DATABASE_URL` (refused unless loopback or unix socket) ->
   ambient `DATABASE_URL` (accepted only if already loopback AND `*_test`) -> scratch
   default from `pg-local.sh dsn` (`postgres://clinic@127.0.0.1:5433/clinic_test`,
   overridable via `TEST_DSN_DEFAULT`). Non-loopback is refused as production
   (structural test, not vendor-name matching - critic finding F-2), refused targets
   are printed with the password redacted, and the module/gate exchange uses
   UNIT-SEPARATOR (0x1f) fields so empty fields never shift columns (the 0x1f lesson;
   critic finding F-1 parity: the gate asks the module, it never re-parses a URL).
   The gate names the DB backend it actually probed (`test DB: Postgres host:port
   database name (accepting connections)` / `test DB: none`).

## What it deliberately does NOT do

- Never overwrites an existing target without `--force` (detect + report instead).
- Never reads or writes `.env` or any secret file; never prints credentials
  (refused DSNs are redacted; the scratch DSN it embeds is credential-free).
- Runs **no git commands** - commits/pushes stay orchestrator-only.
- Installs no dependencies and invents no test commands beyond detected scripts.
- Touches nothing else in the repo; existing gate-like scripts (e.g. equityscout's
  pre-push-gates.sh) are listed and left untouched.
- Does not wire conftest fixtures, seed data, or repo CI - see follow-ups below.

## Manual follow-ups the tool cannot automate

1. **Pick the repo's real test command.** The skeleton uses `uv run pytest -q -x` /
   `npm run test` as defaults. Repos like equityscout (backend/core/data split,
   frontend `npm run qa`) need the stage commands edited to the real ones - edit the
   stages, never delete them.
2. **Dev-dependencies for the gate.** Add ruff / mypy / pytest (or eslint / prettier
   / typescript / vitest) to the repo's dev group so `uv run` / `npm` fallbacks are
   reproducible offline.
3. **Wire conftest to the DSN rule.** `tests/dsn_env.py` is only half the rule:
   `tests/conftest.py` must call `resolve_test_dsn()` so suite and gate share one
   precedence. (The skeleton refuses outright if the module is missing.)
4. **Seed data / schema.** Disposable scratch schema per run (`TRUNCATE ... RESTART
   IDENTITY`); start the cluster as a persistent background task:
   `bash /workspace/multiagent/tools/pg-local.sh run`.
5. **Which release-check phases apply.** `scripts/release-check.sh` is opt-in per repo
   (contract fuzzing when an OpenAPI contract exists; sampled mutation testing of
   pure functions) with dev-only deps and wall-clock budgets - the fast gate never
   runs them. See clinic-booking-py/scripts/release-check.sh as the working model.
6. **Typecheck config.** Turn mypy on (`[tool.mypy]`) or add a `typecheck` npm script
   when the repo should be typed; the skeleton then runs those stages automatically.

## Verified 2026-11-30 (builder run, outputs pasted in the run record)

- Dry-run on `/workspace/equityscout`: mixed stack (python root `backend`, TS package
  `frontend`, psycopg evidence) - would write 3 targets, existing scripts untouched.
- Dry-run on `/workspace/clinic-booking-py`: all three targets `exists, skipping`.
- Real scaffold + generated gate run on a throwaway uv Python repo and on a
  Python+Postgres variant: lint/format/pytest stages green, mypy SKIPPED with reason,
  `test DB: none` or `test DB: Postgres 127.0.0.1:5433 database clinic_test
  (accepting connections)`, `DONE: check.sh exit 0`; production-DSN refusal exits the
  gate with the DSN redacted; re-run idempotent; `--force` replaces on demand.
