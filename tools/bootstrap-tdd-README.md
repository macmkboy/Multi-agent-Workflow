# bootstrap-tdd.sh - usage and limits

`/workspace/multiagent/tools/bootstrap-tdd.sh` scaffolds the harness TDD done-gate
(AGENTS.md "Definition of done") onto a repo. It is the reusable version of what the
20261130-tdd-adoption pilot proved by hand on clinic-booking-py.

## Usage

```bash
bash /workspace/multiagent/tools/bootstrap-tdd.sh <absolute-repo-path> [--dry-run] [--force] \
    [--test-db NAME | --test-db=NAME] [--test-user NAME | --test-user=NAME]
bash /workspace/multiagent/tools/bootstrap-tdd.sh -h          # usage header only
```

- `--dry-run`: full stack detection and target plan, writes nothing. Run this first
  on any repo.
- `--force`: replaces an existing target. Without it the tool reports
  `exists, skipping` and never clobbers (verified 2026-11-30 against
  clinic-booking-py, which has all three files).
- `--test-db NAME` / `--test-user NAME`: override the scratch database and Postgres role
  the generated `tests/dsn_env.py` points at (accepted as `--flag NAME` or `--flag=NAME`).
  Values must be Postgres identifiers (`[a-z_][a-z0-9_]*`, at most 63 characters); anything
  else is a usage error (exit 2), never a silent sanitise.
- **Scratch identity is derived per repo.** By default the database is the repo name
  lowercased, each run of non-alphanumerics collapsed to `_` and trimmed, with `_test`
  appended; the role is the same name without the suffix - `Demo-App` becomes
  `demo_app_test` as role `demo_app`. One precedence: flag > `BOOTSTRAP_TEST_DB` /
  `BOOTSTRAP_TEST_USER` environment > derivation. The generated module keeps its own runtime
  override `TEST_DSN_DEFAULT`, so a repo can retarget without re-scaffolding. Host and port
  still come from `pg-local.sh dsn` (and a non-loopback host reported there is refused
  outright, so no remote endpoint can be baked into a test gate). No scaffolded repo names
  another project's database - not in the default, not in the refusal message.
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
4. **Provision the named scratch database, then seed it.** The scaffold names a database
   that belongs to the repo (`<repo>_test`), while `pg-local.sh ensure` provisions only its
   own default pair, so create the derived role and database once:
   `runuser -u pgtest -- /usr/lib/postgresql/18/bin/psql -h 127.0.0.1 -p 5433 -d postgres -c
   "CREATE ROLE <repo> LOGIN; CREATE DATABASE <repo>_test OWNER <repo>;"`. `pg_isready`
   proves only that the server accepts connections - the gate prints "accepting
   connections", never "the database exists". Disposable scratch schema per run
   (`TRUNCATE ... RESTART IDENTITY`); start the cluster as a persistent background task:
   `bash /workspace/multiagent/tools/pg-local.sh run`. On this proot workspace export
   `UV_LINK_MODE=copy` before a uv stage: uv's default hardlink install fails there.
5. **Which release-check phases apply.** `scripts/release-check.sh` is opt-in per repo
   (contract fuzzing when an OpenAPI contract exists; sampled mutation testing of
   pure functions) with dev-only deps and wall-clock budgets - the fast gate never
   runs them. See clinic-booking-py/scripts/release-check.sh as the working model.
6. **Typecheck config.** Turn mypy on (`[tool.mypy]`) or add a `typecheck` npm script
   when the repo should be typed; the skeleton then runs those stages automatically. The
   fallback runs `npx tsc --project tsconfig.json` at each detected package root only, so a
   repo with project references or several tsconfigs wires `tsc -b` into its own `typecheck`
   script (gate 15 needs every affected project compiled, not just the root).

## Verified 2026-11-30 (builder run, outputs pasted in the run record)

- Dry-run on `/workspace/equityscout`: mixed stack (python root `backend`, TS package
  `frontend`, psycopg evidence) - would write 3 targets, existing scripts untouched.
- Dry-run on `/workspace/clinic-booking-py`: all three targets `exists, skipping`.
- Real scaffold + generated gate run on a throwaway uv Python repo and on a
  Python+Postgres variant: lint/format/pytest stages green, mypy SKIPPED with reason,
  `test DB: none` or `test DB: Postgres 127.0.0.1:5433 database clinic_test
  (accepting connections)` - the pilot cluster's own name, before the derivation below -
  `DONE: check.sh exit 0`; production-DSN refusal exits the gate with the DSN redacted;
  re-run idempotent; `--force` replaces on demand.

## Verified 2026-12-01 (BOOT-FIX run 20261201-equityscout-tdd-replication)

Full outputs: `tasks/20261201-equityscout-tdd-replication/BOOT-FIX-STATUS.md`.

- **Derivation + both override paths** on throwaway uv Python+Postgres repos: `Demo-App`
  produced `demo_app_test` as role `demo_app` in the tool log, in the generated
  `TEST_DSN_DEFAULT`, in the 0x1f probe fields, in the gate's `test DB:` line and in the
  refusal text; `--test-db myapp_test --test-user myapp_role` and
  `BOOTSTRAP_TEST_DB` / `BOOTSTRAP_TEST_USER` each won in turn; `--test-db "Bad Name!"` was
  rejected with exit 2 and an explanatory message.
- **Refusal unchanged**: a non-loopback `TEST_DATABASE_URL` exits the module 2 and the gate
  1, naming the refused target redacted - 0 occurrences of its password in module output or
  in gate output (grep leak scan).
- A Python+Postgres throwaway reached `DONE: check.sh exit 0` with
  `test DB: Postgres 127.0.0.1:5433 database demo_app_test (accepting connections)`.
- **Node/TS branch proven end to end** (finding 3): a throwaway with a `typecheck` script, a
  `strict` + `noEmit` tsconfig and one `src/greeter.ts` (typescript 5.9.3 installed locally)
  was detected as `node/ts`, packages `.`, `postgres: no`; the gate ran the repo-local
  compiler as stage `tsc typecheck (.; gate 15)` over real source - `tsc --listFilesOnly`
  counted 1 file under `src/`, so it is not an empty solution root; the deliberate
  `src/greeter.ts(5,14): error TS2322` made that stage exit 2 and the gate exit 1 naming the
  stage; after the fix the stage exited 0 and the gate printed `DONE: check.sh exit 0`.
  eslint / prettier / node-tests printed SKIPPED with reasons. The generated CONSTITUTION.md
  header adapted for a TS-only stack (`Python: none detected`, `Node/TS packages: .`,
  `Postgres test backend: no`, and no `tests/dsn_env.py`).
- **Gate hardening found by this run**: a broken toolchain (uv failing to install a wheel)
  used to be reported as `DSN RULE REFUSED` because refusal is exit 2. The gate now branches
  on the module's own verdict field - `refused` means refusal, anything else prints
  `test DB: UNRESOLVED ... printed no field line` and still fails the gate, but is never
  mislabelled as a refusal.
- Scratch trees `/workspace/_scratch_boot_fix` and `/workspace/_scratch_boot_ts` were deleted
  after verification; `bash -n tools/bootstrap-tdd.sh` is clean and `grep -c clinic` over the
  tool returns 0.
