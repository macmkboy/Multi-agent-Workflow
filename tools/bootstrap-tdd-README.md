# bootstrap-tdd.sh - usage and limits

`/workspace/multiagent/tools/bootstrap-tdd.sh` scaffolds the harness TDD done-gate
(AGENTS.md "Definition of done") onto a repo. It is the reusable version of what the
20261130-tdd-adoption pilot proved by hand on the pilot repo.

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
  the pilot repo, which has all three files).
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
   configured, then the two-step test-DB check (see 4), then pytest. Node/TS packages: lint,
   format:check, tsc typecheck (gate 15 - an explicit `typecheck` script, else the **repo-local**
   compiler `node_modules/.bin/tsc --project tsconfig.json --noEmit --pretty false`; never `npx`,
   which would download a compiler in the middle of a hermetic gate), then the package's test
   script. A detected node package with no `test` script is red - `NOT DONE: no test script
   wired` - exactly as the python path treats "no tests collected" as red: an untested package is
   never reported done. Every stage echoes its exit code; skips print `SKIPPED`/`N/A` with a
   reason; final line is `DONE: check.sh exit 0` or `NOT DONE: check.sh exit 1`. No Docker, no
   network.
4. **Writes tests/dsn_env.py** (Python+Postgres repos only): the proven single-DSN
   test rule - `TEST_DATABASE_URL` (refused unless loopback or unix socket) ->
   ambient `DATABASE_URL` (accepted only if already loopback AND `*_test`) -> scratch
   default derived for this repo (`postgres://<repo>@127.0.0.1:5433/<repo>_test`,
   overridable via `TEST_DSN_DEFAULT`). Non-loopback is refused as production
   (structural test, not vendor-name matching - critic finding F-2), refused targets
   are printed with the password redacted, and the module/gate exchange uses
   UNIT-SEPARATOR (0x1f) fields so empty fields never shift columns (the 0x1f lesson;
   critic finding F-1 parity: the gate asks the module, it never re-parses a URL).
   The gate names the backend it actually tested, in two steps: liveness via `pg_isready`
   (`test DB: server host:port accepting connections (pg_isready rc=0; listening is not the same
   as existing)`) and existence via `psql -qAt -c 'select 1'` against the resolved database
   (`test DB: <db> EXISTS on <host:port> as role <user> (psql select 1 -> 1)`). A resolved but
   absent database is its own red verdict - `test DB: <db> NOT FOUND on <host:port>` plus the
   exact provisioning command (follow-up 4, step 3) - and pytest is skipped with that reason
   instead of being run against a backend that does not exist. `test DB: none` when the repo has
   no Postgres dependency.

## Detection rules (what the generator wires, and what it names as a gap)

Phase 1b of `bootstrap-tdd.sh` reads the target repo's own layout and bakes the result into the
generated `scripts/check.sh` config block (`PYTEST_*`, `DEV_DEPS_*`, `UV_RUN_FLAGS`, `MYPY_CONFIG`,
plus a `# Detected test command: ...` line). A signal wires a real command; no signal prints
`not wired - <reason>`. Nothing is installed, fetched or guessed to make a stage look green.

**Python test command (pytest stage)** - first signal wins:

1. pytest config in the project root (`pyproject.toml [tool.pytest.ini_options]`,
   `setup.cfg [tool:pytest]`, `pytest.ini`, `tox.ini [pytest]`) -> `pytest -q -x`; the config itself
   supplies `testpaths`/`addopts`, so no path is invented.
2. a `tests/` directory holding `test_*.py` / `*_test.py` -> `pytest -q -x tests`.
3. a root `test_*.py` / `*_test.py` file -> bare `pytest -q -x` in the project root.
4. a root `conftest.py` -> bare `pytest -q -x`.
5. none -> `pytest: not wired - no test layout detected (...)`. The gate stays red with the reason
   named; add a `tests/` directory or a pytest config and re-run with `--force` to re-detect.

**Dev-dependency source (how `uv run` reaches ruff/pytest/mypy)** - first signal wins:

1. `[dependency-groups] dev` -> `uv run --group dev`.
2. `[project.optional-dependencies] dev` -> `uv run --extra dev` (the uv spelling of an extra:
   `--with` takes a package spec, an extra name needs `--extra`).
3. `[tool.uv] dev-dependencies` -> plain `uv run`; uv reaches them by default, so no flag is invented.
4. `requirements-dev.txt` -> the line `pip install -r requirements-dev.txt` is printed as the
   operator's step; the gate itself installs nothing.
5. `setup.py` with `extras_require["dev"]` -> `pip install -e .[dev]`, same rule.
6. none -> `test deps: not wired - no [dependency-groups] dev, no dev extra and no
   requirements-dev.txt`. Informational: the ruff/pytest stages stay red if their tool is missing.

**mypy stage** turns on only when a mypy config actually exists: `pyproject.toml [tool.mypy]`,
`mypy.ini`, `.mypy.ini`, or `setup.cfg` `[mypy]`/`[mypy.*]`. Otherwise
`mypy (<root>): not wired - no mypy config (...)` and the gate stays green - an unconfigured repo is
not a failing one, and the stage turns itself on as soon as the config exists.

**Node test command** (per detected `package.json` root) - first signal wins:

1. `scripts.test` -> `npm run test`.
2. `vitest.config.{ts,js,mjs,cjs}` - or a `vitest` entry in the package's own dependency list ->
   `node_modules/.bin/vitest run`.
3. `jest.config.{js,ts,mjs,cjs}` or a `jest` entry in the package's own dependency list ->
   `node_modules/.bin/jest --ci`.
4. node test files (`*.test.js`, `*.test.mjs`, `*.test.ts`, `test_*.js`) -> `node --test`
   (node's own runner: no install, no network).
5. none -> `node test (<root>): not wired - no test script or jest/vitest config found`, and the
   package stays red: a detected node package that runs no tests cannot certify itself as done
   (CRITIC-BOOTSTRAP-R2; `fixtures/node_fail_closed.sh` proves it).

A jest/vitest config whose runner is not installed in the package is a named red
(`no repo-local jest runner`, `no repo-local vitest runner`, "the gate will not fetch a runner
through npx"), never an `npx` download - the same rule the compiler already follows.

**TS typecheck (gate 15)** - first signal wins:

1. a `typecheck`, `type-check`, `ts-check` or `check:types` script -> `npm run <that name>`.
2. a `tsconfig.json` -> the repo-local compiler only: `node_modules/.bin/tsc -b --force` when the
   config carries project references, else `node_modules/.bin/tsc --project tsconfig.json --noEmit
   --pretty false`. No repo-local compiler is a named red; the gate never assumes a global `tsc`.
3. neither -> `tsc (<root>): not wired - no typecheck script and no tsconfig.json`, informational
   (nothing in that package is TypeScript).

**Named test-database provisioning is unchanged.** The gate still names the backend it probed, prints
the one provisioning command (`CREATE ROLE ... LOGIN` / `CREATE DATABASE ... OWNER ...`) for the
operator, and refuses to run tests against a database that does not exist. Neither the scaffolder nor
the generated gate provisions anything: `pg-local.sh` appears in a generated gate only as a printed
label for the harness script, never as a command it runs (`fixtures/db_existence.sh` asserts both).

**Red gaps and informational gaps.** Two kinds of `not wired` line exist on purpose. A *tooling* gap
(mypy, typecheck, dev-dependency source, lint/format script) prints its reason and leaves the gate
green. A *test-execution* gap (no pytest layout, no node test signal, a runner config with no
repo-local runner) prints its reason and keeps the gate red, because a repo whose tests never ran is
not done. Fixtures hold the line both ways: `ts_local_compiler.sh` C/D and `node_fail_closed.sh` C
are green cases with named gaps; `autowire.sh` C and `node_fail_closed.sh` A/D are red cases.

## What it deliberately does NOT do

- Never overwrites an existing target without `--force` (detect + report instead).
- Never reads or writes `.env` or any secret file; never prints credentials
  (refused DSNs are redacted; the scratch DSN it embeds is credential-free).
- Runs **no git commands** - commits/pushes stay orchestrator-only.
- Installs no dependencies and invents no test commands beyond detected scripts.
- Touches nothing else in the repo; existing gate-like scripts (e.g. the mixed-stack reference repo's
  pre-push-gates.sh) are listed and left untouched.
- Does not wire conftest fixtures, seed data, or repo CI - see follow-ups below.

## Manual follow-ups the tool cannot automate

1. **Pick the repo's real test command when its layout is unusual.** Phase 1b wires the common
   layouts by itself (see "Detection rules"): a pytest config, a `tests/` directory, a root
   `test_*.py`, a `conftest.py`, a `scripts.test`, a jest/vitest config or node test files all become
   real stage commands, and anything without a signal prints `not wired - <reason>` instead of a
   guessed command. Repos with a split like the mixed-stack reference (backend/core/data split,
   frontend `npm run qa`) still need the stage commands edited to the real ones - edit the
   stages, never delete them. A detected node package with no test signal at all is red until one
   is wired (`node --test`, vitest, or the repo's own runner): that stage is a gate, not a
   suggestion, and it is the unit's own test script that makes it green.
2. **Dev-dependencies for the gate.** Add ruff / mypy / pytest (or eslint / prettier
   / typescript / vitest) to the repo's dev group so `uv run` / `npm` fallbacks are
   reproducible offline.
3. **Wire conftest to the DSN rule.** `tests/dsn_env.py` is only half the rule:
   `tests/conftest.py` must call `resolve_test_dsn()` so suite and gate share one
   precedence. (The skeleton refuses outright if the module is missing.)
4. **Provision the named scratch database, then seed it.** The scaffold names a database that
   belongs to the repo (`<repo>_test` as role `<repo>`), while `pg-local.sh ensure` provisions only
   its own default pair, so the operator creates the derived pair once. Numbered:

   1. Start the scratch cluster as a persistent workspace background task (a detached start does
      not survive this container): `bash /workspace/multiagent/tools/pg-local.sh run`
   2. Confirm it answers: `bash /workspace/multiagent/tools/pg-local.sh status` ->
      `PG UP 127.0.0.1:5433`
   3. Create the repo's role and database with the exact command the gate prints when they are
      missing (the admin role shown is this scratch cluster's own superuser, `pgtest`, created by
      `pg-local.sh initdb -U pgtest` with trust auth on loopback; override the printed name with
      `BOOTSTRAP_PG_ADMIN_ROLE`):
      `psql -h 127.0.0.1 -p 5433 -U pgtest -d postgres -c 'CREATE ROLE <repo> LOGIN;' -c 'CREATE DATABASE <repo>_test OWNER <repo>;'`
   4. Re-run `bash scripts/check.sh`: it now prints `test DB: <repo>_test EXISTS on
      127.0.0.1:5433 as role <repo> (psql select 1 -> 1)` and runs the tests. Reset the schema per
      run (`TRUNCATE ... RESTART IDENTITY`) and stop the cluster when the unit is done.

   `pg_isready` alone is never proof: it answers `accepting connections` for a database that does
   not exist (measured 2026-12-01 - `pg_isready -h 127.0.0.1 -p 5433 -U pgtest -d
   definitely_absent_db` exits 0, while `psql -d definitely_absent_db -c 'select 1'` exits 2 with
   `FATAL: database "definitely_absent_db" does not exist`). The gate therefore probes the resolved
   database itself and refuses to run tests against one that is absent. Provisioning stays the
   operator's step, never the scaffolder's - a tool that creates shared-cluster databases is its own
   kind of incident. On this proot workspace export `UV_LINK_MODE=copy` before a uv stage: uv's
   default hardlink install fails there.
5. **Which release-check phases apply.** `scripts/release-check.sh` is opt-in per repo
   (contract fuzzing when an OpenAPI contract exists; sampled mutation testing of
   pure functions) with dev-only deps and wall-clock budgets - the fast gate never
   runs them. See the pilot repo scripts/release-check.sh as the working model.
6. **Typecheck config.** Turn mypy on (`pyproject.toml [tool.mypy]`, `mypy.ini`, `.mypy.ini` or
   `setup.cfg [mypy]`) or add a `typecheck` / `type-check` / `ts-check` / `check:types` npm script
   when the repo should be typed; the gate wires those stages as soon as the config exists and names
   the gap (`not wired - no mypy config`, `not wired - no typecheck script and no tsconfig.json`)
   while it does not. The typecheck fallback runs the **repo-local**
   `node_modules/.bin/tsc --project tsconfig.json --noEmit` at each detected package root only - a
   package with no local typescript is a named red stage
   (`tsc (<root>): NOT DONE: no repo-local TypeScript compiler`), never an `npx` download - so
   typescript belongs in the package's dev dependencies, and a tsconfig with project references is
   compiled with the repo-local `tsc -b --force` (gate 15 needs every affected project compiled, not
   just the root).

## Verified 2026-11-30 (builder run, outputs pasted in the run record)

- Dry-run on `a mixed-stack reference repo`: mixed stack (python root `backend`, TS package
  `frontend`, psycopg evidence) - would write 3 targets, existing scripts untouched.
- Dry-run on `the pilot repo`: all three targets `exists, skipping`.
- Real scaffold + generated gate run on a throwaway uv Python repo and on a
  Python+Postgres variant: lint/format/pytest stages green, mypy SKIPPED with reason,
  `test DB: none` or `test DB: Postgres 127.0.0.1:5433 database <repo>_test
  (accepting connections)` - the pilot cluster's own name, before the derivation below -
  `DONE: check.sh exit 0`; production-DSN refusal exits the gate with the DSN redacted;
  re-run idempotent; `--force` replaces on demand.

## Verified 2026-12-01 (BOOT-FIX; provenance: tasks/20261201-equityscout-tdd-replication/)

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
  after verification; `bash -n tools/bootstrap-tdd.sh` is clean and `grep for foreign database names` over the
  tool returns 0.

## Verified 2026-12-01 (BOOT-FIX2; provenance: tasks/20261201-equityscout-tdd-replication/)

Full outputs: `tasks/20261201-equityscout-tdd-replication/BOOT-FIX2-STATUS.md`. Four critic
follow-ups closed on throwaway fixtures under `/workspace/_scratch_boot_fix2` (all deleted, and every
scratch database and role created on 127.0.0.1:5433 dropped again).

- **"DSN resolved" is no longer read as "database exists.** `pg_isready` was measured to answer
  `accepting connections` (rc 0) for `definitely_absent_db`, while `psql -d definitely_absent_db
  -c 'select 1'` exits 2 with `FATAL: database ... does not exist`. The generated gate now probes the
  resolved database itself: a fixture whose derived pair was never created printed
  `test DB: dbgate_demo_test NOT FOUND on 127.0.0.1:5433` (with the `(role ... does not exist ...)`
  qualifier when the error named the role), quoted the psql error, printed the exact provisioning
  command, skipped pytest with that reason and exited 1; running exactly that command made the next
  run print `test DB: dbgate_demo_test EXISTS on 127.0.0.1:5433 as role dbgate_demo (psql select 1
  -> 1)` and go on to `DONE: check.sh exit 0` with the fixture's 2 tests passing through the same
  resolved target. A server that is down is still its own verdict (`UNREACHABLE` + `pg-local.sh run`).
- **Node path fails closed.** A node repo with no `test` script now prints
  `NOT DONE: no test script wired in ./package.json ...` and exits 1 (it used to print
  `node tests (.): SKIPPED` then `DONE: check.sh exit 0`); the same fixture kind with
  `node --test test/smoke.test.js` ran 1 passing test and exited 0.
- **No implicit compiler download.** The fallback typecheck is `node_modules/.bin/tsc` only. A TS
  fixture with no typescript printed `tsc (.): NOT DONE: no repo-local TypeScript compiler ...` and
  exit 1 - identical under a poisoned `http_proxy`/`https_proxy` and `npm_config_offline=true`, so
  nothing tried the registry; the only `npx` left in a generated check.sh is prose (comment plus that
  message). With `typescript@7.0.2` installed locally the stage ran green, caught a deliberate
  `src/index.ts(3,14): error TS2322` (exit 1), and went green again after the fix.
- **Precedence fixture.** A dry-run fixture asserted flag > env > derivation in four cases
  (both set -> `flagdb`/`flaguser` with source `--test-db flag`; env only -> `envdb`/`envuser`;
  neither -> derived; mixed -> flag db with env role), all PASS, plus an end-to-end scaffold whose
  generated `TEST_DSN_DEFAULT` carried the flag names (`postgres://flaguser@127.0.0.1:5433/flagdb`)
  and whose gate probe reported `test DB: flagdb NOT FOUND on 127.0.0.1:5433` even with
  `BOOTSTRAP_TEST_DB=should_not_win` in the environment.

## Updated 2026-12-01 (BOOT-FIX3; provenance: tasks/20261201-equityscout-tdd-replication/)

Full outputs: `tasks/20261201-equityscout-tdd-replication/BOOT-FIX3-STATUS.md`.

1. **The test-DB probe no longer depends on a network install.** The generated gate resolves its
   DSN with `uv run --no-sync python -m dsn_env`, i.e. uv without the project sync; if uv is absent
   or that attempt fails it falls back to plain `python3 tests/dsn_env.py`, which imports stdlib
   only and therefore names the target with no driver installed. The gate prints which interpreter
   resolved the DSN and, when it fell back, the reason. Fail-closed states are unchanged: refusal
   is still `DSN RULE REFUSED`, an unnameable backend is still `UNRESOLVED` with exit 1, an
   unanswered server is still a named failure, an absent database is `NOT FOUND` plus the
   provisioning command, and the suite runs only after `EXISTS`.
2. **Provisioning hint wording.** The emitted command names
   `${BOOTSTRAP_PG_ADMIN_ROLE:-pgtest}` explicitly as *this cluster's local admin role*: a role
   name, never a credential - the printed command carries no password and no DSN. If your cluster's
   local admin role has a different name, set `BOOTSTRAP_PG_ADMIN_ROLE=<that role name>` and re-run.
3. **`tools/check.sh` is the done-gate for these tools.** Run `bash tools/check.sh` from
   `multiagent/` after ANY change under `tools/`; it is what a critic re-runs. Stages, each printing
   its own exit code: `bash -n` over every shell file in `tools/` and `tools/fixtures/`,
   `no foreign project names`, then the four fixtures. Invariants: no Docker, no network, no git
   writes. Last line is `DONE: tools/check.sh exit 0` or `NOT DONE: ...`.
4. **Fixtures (`tools/fixtures/`), all re-runnable and self-cleaning (normal exits remove everything
   they created; abnormal exits are recovered by `scratch_make`'s parent sweep, see the TOOLS-GATE1
   note below):**
   - `precedence.sh` - flag > env > derivation in all four combinations, and proof the winning
     identity is what lands in the generated `tests/dsn_env.py`.
   - `db_existence.sh` - absent object -> `NOT FOUND` + exit 1, then provisioned -> `EXISTS` + exit
     0, both with the network poisoned and nothing installed.
   - `node_fail_closed.sh` - node package with no test script exits 1; the same package wired to
     `node --test` exits 0.
   - `ts_local_compiler.sh` - no repo-local compiler is a named red stage with no registry fetch
     under a poisoned `http_proxy`; with a repo-local compiler present the gate calls
     `node_modules/.bin/tsc --project tsconfig.json --noEmit`.
   - `fixture_lib.sh` - shared assertions and the poisoned-environment helper; sourced, never run.
## Updated 2026-12-01 (BOOT-FIX4; provenance: tasks/20261201-equityscout-tdd-replication/)

Five tidy-ups from CRITIC-BOOTSTRAP-R4, all inside `tools/` (note the headings above: the run id now
appears only in the `tasks/<run-id>/` path shape, because `tools/check.sh` blanks out that shape and
scans the rest of the line).

- `tools/fixtures/db_existence.sh`: every `DROP` is its own `psql` invocation, in the pre-clean as in the
  teardown, and a failing statement is reported instead of discarded. Two statements in one `-c` form a
  single implicit transaction, where a failing `DROP DATABASE` aborts the `DROP ROLE` with it (gate 11).
- Generated `scripts/check.sh` and `CONSTITUTION.md` no longer carry the scaffolding machine's absolute
  path. The scratch-cluster hint is a labelled placeholder (`<this-harness>/tools/pg-local.sh`) plus a note
  that it belongs to the machine that ran the scaffold and that another host points it at its own. No
  generated stage reads it, so the gate behaves identically where it does not exist.
- A `tests/dsn_env.py` refusal (exit 2) prints its reason once: it is a terminal verdict, so the stdlib
  fallback is skipped and the gate says why. Fail-closed behaviour and the exit 2 semantics are unchanged.
- Fixtures own their scratch: each creates `<root>/<fixture>` under `BOOT_TDD_SCRATCH_ROOT` (default
  `/workspace/_scratch_boot_tdd`) and removes all of it - temp dir, its own parent, and the root when left
  empty. The shared fixed parent that used to survive every run is gone, and `tools/check.sh` ends with a
  `no fixture scratch left behind` stage that fails the gate if any scratch tree survives.
- `tools/check.sh` no longer exempts whole lines that carry this unit's run id: the `tasks/<run-id>/` shape
  is blanked out first and the rest of the line is still scanned, so a run id travelling with a genuine
  foreign reference is caught.
Full outputs: `tasks/20261201-equityscout-tdd-replication/BOOT-FIX4-STATUS.md`.

## TOOLS-GATE2 guard rails (CRITIC-TOOLS-GATE1 follow-ups, all four closed)

- Inventory completeness: a dedicated stage names every file under `fixtures/` that the derived `*.sh`
  inventory cannot run (wrong extension, or hidden in a subdirectory) and fails the gate until the file
  is renamed, moved or deleted. Nothing fixture-shaped sits unrecognised.
- Scratch namespace: the scratch root must be a directory named `_scratch_boot*`. `scratch_make` refuses
  a root outside that namespace, naming the fixture and the root, so a fixture that overrides its own
  scratch root can no longer hide debris from the leftover stage or put foreign directories in reach.
- Sweep blast radius: `scratch_make` refuses an empty or malformed fixture name (`fixture_name_ok`) before
  creating or sweeping anything, so the sweep target is always strictly one fixture's own parent.
- Sweep failure fails the stage: a sweep that cannot complete makes `scratch_make` return 1 (the fixture
  exits 1, the stage prints its non-zero code) instead of only printing FAIL.

- Warm-up stage: `tools/check.sh` runs `pg-local.sh ensure` (idempotent, bounded, retried as below) before
  any fixture scaffolds, closing the cold-start race that made the first gate run after a cluster stop red
  (TOOLS-GATE2 flake capture).

## TOOLS-GATE3 guard rails (CRITIC-TOOLS-GATE2 notes closed)

- Cold-start readiness is a named, bounded stage, not a silent one. `warm_scratch_cluster` now runs
  `pg-local.sh ensure` up to `WARM_MAX_ATTEMPTS=4` times, each under `timeout 90s`, with a fixed
  `WARM_RETRY_SLEEP_S=10` between attempts, and confirms readiness with `pg-local.sh status` instead of
  trusting ensure's own message. No attempt is unbounded and a cluster that still cannot come up stays
  a red stage. What `pg-local.sh ensure` actually does now (TOOLS-GATE4 + TOOLS-GATE4R closed the root
  cause that this bullet used to defer to a follow-up): it polls `port_alive` every `PG_READY_POLL_S=0.5 s`
  up to `PG_READY_TIMEOUT_S=60 s` - no fixed `sleep 4`, no single probe - and then, before it issues any
  SQL, polls `pg_isready` for "accepting connections", because a port that merely LISTENS opens before
  recovery is finished and every statement made in that gap is rejected with `FATAL: the database system is
  starting up` (SQLSTATE 57P03). Both polls share one budget and every sleep inside it is clamped to the
  time remaining, so `ensure` names its own failure before this stage's `timeout 90s` can kill it, and the
  scratch role/db provisioning's exit status is acted on: a failed provision is `PG FAILED ... provisioning
  FAILED`, never `PG UP`. The bound governs SLEEPING only: total wall time = bound + probe cost (each
  `python3` probe measures ~0.8 s), and the 10 s headroom exists to absorb that probe cost - the bound is
  not a hard wall-clock guarantee (TOOLS-GATE4F, CRITIC-TOOLS-GATE4R warn 4). The 4 x 90 s gate-level
  retry below is kept as defense-in-depth, not as the fix.
  Three genuinely cold boots (cluster fully stopped between each) all exited 0 on attempt 1 in this run.
- Scratch root is an exact path, not a basename pattern. `scratch_root_ok` accepts exactly the declared root -
  nothing deeper - which must itself sit directly inside `SCRATCH_PARENT_DIR` (derived from the default root,
  so an override cannot move it) and still match the `_scratch_boot*` namespace. The wording here used to say
  "the declared root or a descendant of it", but the `SCRATCH_PARENT_DIR` depth rule already rejected every
  descendant, so the README described a permission the guard did not grant; TOOLS-GATE5 corrected the claim
  rather than loosening the guard. A fixture that re-roots its scratch into another directory - even one whose
  basename still matches the namespace - is refused before anything is created, so its debris can no longer
  hide from the leftover stage. `no_scratch_leftovers` scans both the declared root's contents and every
  namespace sibling, and names a namespace entry that is a symlink rather than listing what it points at.
- Scratch is never created through a symlink (TOOLS-GATE5, closing the note CRITIC-TOOLS-GATE3 finding 2 owed
  forward). Before `scratch_make` creates anything, `scratch_symlink_free` refuses - by name, printing the link
  and its target - a scratch root or a fixture's scratch child that is a symlink, or any scratch path with a
  symlinked component above it. `scratch_declared_location` then asks the filesystem (`cd … && pwd -P`) where a
  created directory actually is and refuses if it is not directly inside its declared parent. A symlink found
  among a fixture parent's stale entries is named, removed as a link only (`rm` never follows a symlink
  operand), the rest of the sweep runs so the refusal leaves no debris, and the fixture fails instead of
  running through it. No path is dereferenced to make it look contained: the refusal is printed and nothing is
  created at the link's target.
- The stale sweep removes exactly what it lists (FIXTURES-RESIDUALS W-1/W-2, CRITIC-TOOLS-GATE5 warns 1-2).
  It used to list with `find -mindepth 1 -maxdepth 1` and remove with `"$SCRATCH_PARENT"/*`, and a glob cannot
  see a name that starts with a dot: a `.hidden` leftover was counted as swept, survived, made the rollback's
  `rmdir` fail on a non-empty parent, and left a `_scratch_boot*` entry for the gate's own leftover stage to
  name. One `find … -exec rm -rf {} +` now does both, the printed number is `listed - left` measured from the
  parent after the sweep (so a link removed by name is never counted as swept), and a sweep that leaves
  anything behind is a named FAIL that fails the fixture rather than a claim.
- A shim-table clear asks, then verifies, before it removes (FIXTURES-RESIDUALS F1, CRITIC-SHIM-RESIDUALS
  warn). `db_existence.sh`'s post-recovery path used to run `rm -f "$(bash pg-local.sh shim-dir)"/*`; because
  `pg-local.sh`'s `fail()` prints `PG FAILED: …` to **stdout** and exits 1, `2>/dev/null` could not suppress it
  and the failure message became the glob - nothing was cleared and nothing was said. `resolve_shim_var_dir`
  (in `tools/fixtures/fixture_lib.sh`) now returns the table directory only if `shim-dir` exited 0 and answered
  with one path that contains no whitespace, sits inside the declared table dir, and exists; otherwise it names
  which condition fired (`shim-dir-refused`, `-empty`, `-multiline`, `-malformed`, `-outside-expected`,
  `-not-a-directory`) and the fixture clears **nothing**. `clear_shim_table_segments` then removes the stale
  segments and reports how many, keeping the `.meta` table header - it clears segments, not the shim's table.
- One declaration for helpers. `FIXTURE_HELPERS` (in `tools/fixtures/fixture_lib.sh`) is the single place
  that names files under `fixtures/` that are sourced, never run; both the inventory stage and the fixture
  runner read it. A README or shared helper placed in `fixtures/` is legitimate once declared there, an
  undeclared stray file is still named and fails, and an executable declared helper is called out as a
  fixture hiding behind the declaration (a helper is sourced, never run, so it must not carry an
  executable bit). The library itself (`fixture_lib.sh`) is the one declared exception.
- A fixture must be able to assert something. An empty or whitespace-only fixture, a non-executable
  `*.sh`, and a symlinked fixture are each a named failure of their stage and are never executed. A
  symlinked fixture is refused rather than resolved-and-reported: the gate's contract is that every line
  it runs lives in the tree it governs, and resolving a symlink to a target outside `fixtures/` would let a
  fixture silently execute code the gate never listed, reviewed or cleaned up; refusing keeps the leftover
  and ownership model sound. The alternative (resolve and report) was rejected because it still runs
  out-of-tree code.

## Updated 2026-12-04 (W2-BOOTSTRAP-AUTOWIRE; provenance: tasks/20261201-equityscout-tdd-replication/)

- Phase 1b detection was added: the generator now reads the target repo's test layout, dev-dependency
  source and mypy config, and the generated gate carries the commands those signals name instead of
  template placeholders. The rules and their priority order are the "Detection rules" section above.
- Honest gaps replaced placeholders: every stage with no signal prints `not wired - <reason>`. A
  tooling gap (mypy, typecheck, dev-deps source) leaves the gate green; a test-execution gap keeps it
  red, because a repo whose tests never ran is not done. No stage was invented, emptied or made a
  silent no-op.
- Proved by `fixtures/autowire.sh` (new: pytest ladder A/A2/B/C/E, dev-deps ladder D1/D2/D3, mypy
  on/off), `fixtures/node_fail_closed.sh` (vitest config wired through its repo-local runner; jest
  config without a runner named red, no npx), `fixtures/ts_local_compiler.sh` (a `check:types` script
  wired by name; no-script-no-tsconfig gap stays green) and `fixtures/db_existence.sh` (the gate
  prints the named provisioning command and runs no cluster-admin tool itself). RED state first: the
  same fixtures failed 25 / 8 / 4 assertions against the pre-unit generator.
- Preserved unchanged: the named-DB provisioning guidance (pg-local.sh stays a printed label, the
  derived test database is provisioned once by the operator), the single DSN rule, `pytest: SKIPPED`
  when the resolved database is absent, and the repo-local-compiler rule. `pg-local.sh` and the
  canonical `tools/check.sh` were not touched.
- Out of scope, respected: no package installed, no network, no git command, no change to any repo
  other than `tools/`.
