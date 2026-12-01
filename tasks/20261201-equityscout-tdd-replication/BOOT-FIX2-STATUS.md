# BOOT-FIX2 status - tools/bootstrap-tdd.sh (run 20261201-equityscout-tdd-replication)

Unit: close the follow-up findings of CRITIC-BOOTSTRAP-R2.md (verdict PASS-with-notes) against
tools/bootstrap-tdd.sh. Files this unit may change: tools/bootstrap-tdd.sh,
tools/bootstrap-tdd-README.md, this file. No project repo was touched (no /workspace/clinic-booking-py,
no /workspace/equityscout), no .env was read, no git write command was run.
Scratch trees: /workspace/_scratch_boot_fix2/* (deleted at the end of this unit).
Scratch cluster: /workspace/multiagent/tools/pg-local.sh run as a persistent workspace background task
(127.0.0.1:5433); every database and role this unit created is dropped again before finishing.

## Environment note (proof tooling, not a repo change)

uv run / uv sync into /workspace fails on this device (failed to hardlink ... Operation not
permitted, plus a corrupt cached wheel for ruff). To prove the generated gate end to end I installed
two test runners as uv tools in the device tool directory (uv tool install pytest,
UV_LINK_MODE=copy uv tool install ruff -> /root/.local/bin/{pytest,ruff}), so the generated
try_uv helper resolves installed binaries instead of building a project venv. Nothing inside any
project repo or /workspace/multiagent/tools/ depends on that; the fixture's own .venv was created
with dependencies = [] and UV_LINK_MODE=copy.

# FINDING 1 (critic judgement: "DSN resolved" is not "database exists") - disposition = FIX

## Why the old gate was wrong (measured, not assumed)

pg_isready returns "accepting connections" for a database that does not exist:

    $ pg_isready -h 127.0.0.1 -p 5433 -U pgtest -d definitely_absent_db
    127.0.0.1:5433 - accepting connections
    pg_isready rc=0
    $ psql -h 127.0.0.1 -p 5433 -U pgtest -d definitely_absent_db -qAt -c 'select 1'
    psql: error: connection to server at "127.0.0.1", port 5433 failed:
    FATAL:  database "definitely_absent_db" does not exist
    psql rc=2

## Implementation (in the generated scripts/check.sh, python_db_stages)

Two named steps instead of one:

1. Liveness - pg_isready as before (with the one retry for a freshly started cluster), but the
   printed line now says server <host:port> accepting connections (pg_isready rc=0; listening is not
   the same as existing). If the server is not answering: UNREACHABLE, the pg-local.sh run
   instruction, pytest: SKIPPED, status=1, return.
2. Existence - psql against the resolved target built from the probe's own fields (-h/-p/-U/-d from
   tests/dsn_env.py, never a re-parsed URL): psql ... -qAt -c 'select 1'.
   - rc 0 -> test DB: <db> EXISTS on <host:port> as role <user> (psql select 1 -> 1) and pytest runs.
   - does not exist -> test DB: <db> NOT FOUND on <host:port> (with a (role <user> does not exist on
     the scratch cluster) qualifier when the error names the role instead), the psql error quoted, the
     exact copy-pasteable provisioning command, pytest: SKIPPED, status=1.
   - anything else -> test DB: <db> NOT REACHABLE on <host:port> (psql rc=N), same fail-closed path.
   - no db/user field, or no psql on PATH -> named red stages; the gate never fetches a client and
     never runs tests against an unproven backend.

The provisioning line uses the scratch cluster's own superuser (pgtest, created by pg-local.sh
initdb -U pgtest with trust auth on loopback), overridable through BOOTSTRAP_PG_ADMIN_ROLE. It is
printed only; the tool never runs it (a scaffolder must not create shared-cluster databases - the
critic's position, kept).

## Proof A - scaffold whose derived database does not exist -> exact line + exit 1

Fixture /workspace/_scratch_boot_fix2/dbgate_demo (pyproject whose manifest evidence names the
postgres backend, tests/test_dsn_and_db.py). Scaffolder identity:

    scratch identity: database dbgate_demo_test as role dbgate_demo on 127.0.0.1:5433
      (db source: derived from repo name; role source: derived from repo name)
    ...
    summary: stack=python written=3 skipped=0 dry_run=0

Gate run 1 (nothing provisioned - neither role nor database):

    test DB: server 127.0.0.1:5433 accepting connections (pg_isready rc=0; listening is not the same as existing)
    test DB: dbgate_demo_test NOT FOUND on 127.0.0.1:5433 (role dbgate_demo does not exist on the scratch cluster)
      psql: psql: error: connection to server at "127.0.0.1", port 5433 failed: FATAL:  role "dbgate_demo" does not exist
      provision it once, on the scratch cluster only (never a production one):
        psql -h 127.0.0.1 -p 5433 -U pgtest -d postgres -c 'CREATE ROLE dbgate_demo LOGIN;' -c 'CREATE DATABASE dbgate_demo_test OWNER dbgate_demo;'
      (that admin role is this workspace scratch cluster's superuser; override with BOOTSTRAP_PG_ADMIN_ROLE)
    pytest: SKIPPED (its scratch database dbgate_demo_test does not exist; provisioning it is the fix, weakening this stage is not)
    node stages: N/A (no package.json detected)
    NOT DONE: check.sh exit 1 - see failures above
    check.sh exit=1

Gate run 2 (role created, database still absent - the plain required wording):

    test DB: server 127.0.0.1:5433 accepting connections (pg_isready rc=0; listening is not the same as existing)
    test DB: dbgate_demo_test NOT FOUND on 127.0.0.1:5433
      psql: psql: error: connection to server at "127.0.0.1", port 5433 failed: FATAL:  database "dbgate_demo_test" does not exist
      provision it once, on the scratch cluster only (never a production one):
        psql -h 127.0.0.1 -p 5433 -U pgtest -d postgres -c 'CREATE ROLE dbgate_demo LOGIN;' -c 'CREATE DATABASE dbgate_demo_test OWNER dbgate_demo;'
    pytest: SKIPPED (its scratch database dbgate_demo_test does not exist; ...)
    NOT DONE: check.sh exit 1 - see failures above
    check.sh exit=1

## Proof B - create the database with exactly that command, re-run, gate proceeds

    $ psql -h 127.0.0.1 -p 5433 -U pgtest -d postgres -c 'CREATE ROLE dbgate_demo LOGIN;' -c 'CREATE DATABASE dbgate_demo_test OWNER dbgate_demo;'
    CREATE ROLE
    CREATE DATABASE

    ruff check (.): 0
    ruff format --check (.): 0
    mypy: SKIPPED (no [tool.mypy] / mypy.ini in .; configure it and this stage turns on)
    test DB: server 127.0.0.1:5433 accepting connections (pg_isready rc=0; listening is not the same as existing)
    test DB: dbgate_demo_test EXISTS on 127.0.0.1:5433 as role dbgate_demo (psql select 1 -> 1)
    == pytest (.) ==
    ..                                                                       [100%]
    2 passed in 0.58s
    pytest (.): 0
    node stages: N/A (no package.json detected)
    DONE: check.sh exit 0
    check.sh exit=0

The two passing tests are the fixture's own: the DSN rule resolves to a loopback *_test database on
5433, and a live select 1 through that same resolved target - the backend the gate named is the
backend the tests used.

# FINDING 2 (warn, gate 15: bare node repo could go falsely green) - disposition = FIX

Implementation (`node_stages` in the generated check.sh): the SKIPPED branch for a missing
`test` script is replaced by a red one, matching how the python path treats "no tests collected"
(pytest exit 5) as red:

    if grep -q '"test":' package.json; then
      stage "node tests ($root)" npm run test
    else
      # Fail closed, like the python path treats "no tests collected" as red: a detected
      # node/TS package that runs no tests cannot certify itself as done (CRITIC-BOOTSTRAP-R2).
      status=1
      echo "NOT DONE: no test script wired in $root/package.json - a detected node package must run its own tests (add a test script; the gate will not call an untested package done)"
    fi

eslint / prettier / tsc stay SKIPPED-with-reason (they are optional toolchains); the test runner is
not optional in a repo whose own manifest declares it as a node package.

## Proof - red: node repo with no test script

Fixture `/workspace/_scratch_boot_fix2/bare_node` (package.json only). Scaffold:
`summary: stack=node/ts written=2 skipped=0 dry_run=0`.

    python stages: N/A (no pyproject.toml / requirements.txt detected)
    -- node package: . --
    eslint (.): SKIPPED (no lint script in package.json)
    prettier (.): SKIPPED (no format:check script)
    tsc (.): SKIPPED (no typecheck script and no tsconfig.json - repo is not TS)
    NOT DONE: no test script wired in ./package.json - a detected node package must run its own tests (add a test script; the gate will not call an untested package done)
    NOT DONE: check.sh exit 1 - see failures above
    check.sh exit=1

Before this change the same repo printed `node tests (.): SKIPPED` and then `DONE: check.sh exit 0`.

## Proof - green: the same kind of repo with a real test script

Fixture `/workspace/_scratch_boot_fix2/tested_node` (`"test": "node --test test/smoke.test.js"`,
one real node:test assertion):

    == node tests (.) ==
    > tested-node@0.1.0 test
    > node --test test/smoke.test.js
    ✔ arithmetic stays honest (11.457846ms)
    ℹ tests 1  ℹ pass 1  ℹ fail 0
    node tests (.): 0
    DONE: check.sh exit 0
    check.sh exit=0

# FINDING 3 (note, gate 6: `npx tsc` reaches the network) - disposition = FIX

Implementation (`node_stages`): the fallback typecheck now uses the repo-local compiler only.

    elif [ -f tsconfig.json ]; then
      # Gate 15 (compiler) x gate 6 (no network): use the repo-local compiler only.
      # `npx tsc` silently downloads typescript from the registry when it is not installed,
      # which turns a hermetic done-gate into a network-dependent one (CRITIC-BOOTSTRAP-R2).
      if [ -x node_modules/.bin/tsc ]; then
        stage "tsc --noEmit ($root; gate 15, repo-local compiler)" node_modules/.bin/tsc --project tsconfig.json --noEmit --pretty false
      else
        status=1
        echo "tsc ($root): NOT DONE: no repo-local TypeScript compiler (node_modules/.bin/tsc missing) and no typecheck script wired - install typescript in this package; the gate will not fetch a compiler through npx"
      fi

A repo that wires its own `typecheck` script is unchanged (it is the preferred branch and the repo
decides how it gets its compiler).

## Proof - red: TS repo with no typescript installed, named stage, no fetch attempted

Fixture `/workspace/_scratch_boot_fix2/ts_no_tsc` (package.json with a test script, tsconfig.json,
`src/index.ts`, no node_modules). Occurrences of `npx` left in the **generated** check.sh: 2, both
prose (line 206 comment, line 212 the failure message) - `grep -n 'tsc' scripts/check.sh` shows the
only compiler command is `node_modules/.bin/tsc`:

    209:        stage "tsc --noEmit ($root; gate 15, repo-local compiler)" node_modules/.bin/tsc --project tsconfig.json --noEmit --pretty false

Gate run:

    tsc (.): NOT DONE: no repo-local TypeScript compiler (node_modules/.bin/tsc missing) and no typecheck script wired - install typescript in this package; the gate will not fetch a compiler through npx
    ...
    NOT DONE: check.sh exit 1 - see failures above
    check.sh exit=1

Runtime evidence that no fetch was attempted: the same run with a poisoned proxy environment
(`http_proxy=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 npm_config_offline=true bash scripts/check.sh`)
prints the identical named stage and exit 1 - nothing tried to reach a registry.

## Proof - green + real coverage once a local compiler exists

`npm install --save-dev typescript` in the fixture (`node_modules/.bin/tsc -> ../typescript/bin/tsc`,
`Version 7.0.2`), then:

    == tsc --noEmit (.; gate 15, repo-local compiler) ==
    tsc --noEmit (.; gate 15, repo-local compiler): 0
    node tests (.): 0
    DONE: check.sh exit 0

Coverage of the stage's config (tsconfig.json: strict, noEmit, target ES2022, module NodeNext,
include src/**/*.ts) is proven by a deliberate type error appended to `src/index.ts`:

    src/index.ts(3,14): error TS2322: Type 'string' is not assignable to type 'number'.
    tsc --noEmit (.; gate 15, repo-local compiler): 1
    NOT DONE: check.sh exit 1 - see failures above

Error removed -> `tsc --noEmit (.; gate 15, repo-local compiler): 0` and `DONE: check.sh exit 0`.

# FINDING 4 (note, gate 12: no fixture asserted flag-beats-env with both set) - disposition = FIX

Precedence code (`tools/bootstrap-tdd.sh` lines 93-98) is env first then flag, so the flag wins;
what was missing was a test. Added a fixture run (scratch script
`/workspace/_scratch_boot_fix2/prec_fixture_test.sh`, deleted with the scratch tree) that drives the
tool with `--dry-run` (writes nothing) and asserts the reported `scratch identity:` line, exiting 1
on any mismatch:

    PASS  both set: flag beats env        scratch identity: database flagdb as role flaguser on 127.0.0.1:5433 (db source: --test-db flag; role source: --test-user flag)
    PASS  env only: env beats derivation  scratch identity: database envdb as role envuser on 127.0.0.1:5433 (db source: env BOOTSTRAP_TEST_DB; role source: env BOOTSTRAP_TEST_USER)
    PASS  neither: derivation used        scratch identity: database prec_fixture_test as role prec_fixture on 127.0.0.1:5433 (db source: derived from repo name; role source: derived from repo name)
    PASS  mixed: flag for db, env for role scratch identity: database flagdb as role envuser on 127.0.0.1:5433 (db source: --test-db flag; role source: env BOOTSTRAP_TEST_USER)
    PRECEDENCE FIXTURE: all 4 cases pass
    fixture exit=0

So the derived name loses to the env, and the env loses to the flag, and the two knobs resolve
independently.

End-to-end flow of the winning name into the gate (fixture `/workspace/_scratch_boot_fix2/flagflow`,
scaffolded with `--test-db flagdb --test-user flaguser`):

    generated tests/dsn_env.py:
      TEST_DSN_DEFAULT = os.environ.get("TEST_DSN_DEFAULT", "postgres://flaguser@127.0.0.1:5433/flagdb")
      SCRATCH_PORT = 5433
      SCRATCH_DATABASE = "flagdb"

Gate run with `BOOTSTRAP_TEST_DB=should_not_win` in the environment (the flag value baked at scaffold
time is what the gate probes):

    test DB: server 127.0.0.1:5433 accepting connections (pg_isready rc=0; listening is not the same as existing)
    test DB: flagdb NOT FOUND on 127.0.0.1:5433 (role flaguser does not exist on the scratch cluster)
    pytest: SKIPPED (its scratch database flagdb does not exist; provisioning it is the fix, weakening this stage is not)
    NOT DONE: check.sh exit 1 - see failures above
    exit=1

`flagdb` / `flaguser` were never created on the scratch cluster, so there was nothing to drop for
this fixture.

# Verification and cleanup

    $ bash -n tools/bootstrap-tdd.sh
    FINAL bash -n: OK (760 lines)                      # clean after all four edits
    $ grep -ci clinic tools/bootstrap-tdd.sh -> 0
    $ grep -ciE 'equityscout|easeapply' tools/bootstrap-tdd.sh -> 0
    $ grep -n 'npx' tools/bootstrap-tdd.sh
    511:      # `npx tsc` silently downloads typescript ...          (comment)
    517:        echo "tsc ($root): NOT DONE: ... will not fetch a compiler through npx"   (message)
    $ git status --porcelain -- tools/ tasks/20261201-equityscout-tdd-replication/
     M tools/bootstrap-tdd-README.md
     M tools/bootstrap-tdd.sh
    ?? tasks/20261201-equityscout-tdd-replication/BOOT-FIX2-STATUS.md

Only the three permitted paths changed. No git write command was run (git status is read-only), no
`.env` was read, and no project repo was opened for writing.

Final end-to-end run of the finished tool (fixture re-scaffolded with `--force`):

    test DB: server 127.0.0.1:5433 accepting connections (pg_isready rc=0; listening is not the same as existing)
    test DB: dbgate_demo_test EXISTS on 127.0.0.1:5433 as role dbgate_demo (psql select 1 -> 1)
    pytest (.): 0        DONE: check.sh exit 0

Extra verdict proven by the environment rather than by me: partway through this unit the scratch
cluster was stopped by the concurrent session and a gate run reported the distinct liveness verdict
instead of a false "exists" - `test DB: server 127.0.0.1:5433 no response (pg_isready rc=2; ...)` /
`test DB: Postgres UNREACHABLE ... database dbgate_demo_test` / `start the workspace scratch cluster
... bash /workspace/multiagent/tools/pg-local.sh run` / `pytest: SKIPPED (no server is answering ...)`
/ exit 1.

Cleanup, in order, with the cluster up:

    $ psql ... -c 'DROP DATABASE IF EXISTS dbgate_demo_test;' -c 'DROP ROLE IF EXISTS dbgate_demo;'
    DROP DATABASE
    DROP ROLE
    $ psql ... -tAc "select datname from pg_database order by 1"
    clinic_test  equityscout_e2e  postgres  template0  template1     # unchanged from before this unit
    $ psql ... -tAc "select rolname from pg_roles where rolname in ('dbgate_demo','flaguser')"
    (no rows)
    $ rm -rf /workspace/_scratch_boot_fix2
    ls: cannot access '/workspace/_scratch_boot_fix2': No such file or directory
    $ bash /workspace/multiagent/tools/pg-local.sh stop
    waiting for server to shut down.... done / server stopped
    $ bash /workspace/multiagent/tools/pg-local.sh status -> PG DOWN 127.0.0.1:5433

Scratch databases created by this unit: `dbgate_demo_test` only (`flagdb`/`flaguser` were named by a
fixture but deliberately never created, so nothing to drop). All dropped; scratch cluster stopped as
knowledge/local-postgres.md requires; the persistent background postmaster task was killed.

# Gates 1-15 self-certification

1. **Single-responsibility** - PASS. Each proof exercises one verdict: DB-existence red, DB-existence
   green, missing test script red, wired test script green, missing local compiler red, local compiler
   green/covering, precedence in four cases.
2. **Flat logic, guard clauses <=3 nesting** - PASS. The new existence check is a sequence of early
   returns (no db/user -> no psql -> rc 0 -> verdict); the deepest block is function/if/case.
3. **Arity <=3 params (Python <=4)** - PASS. No new function takes parameters; the probe reuses the
   already-built `probe_args` array.
4. **Error handling at I/O boundaries** - PASS. Every network/IO path has a named verdict: server not
   answering, resolved DSN naming nothing, no psql client, database absent, role absent, anything else
   (`NOT REACHABLE` with the rc). No probe failure is swallowed and none is dressed up as a refusal.
5. **No hard-coded config / no >=5-line duplication** - PASS with one named default. The only new
   literal is the scratch cluster's administrative role in the printed hint (`pgtest`, from
   `pg-local.sh initdb -U pgtest`), documented in README follow-up 4 and overridable through
   `BOOTSTRAP_PG_ADMIN_ROLE`; host, port, database and role all come from the probe fields, and the
   psql probe reuses `probe_args` rather than repeating a block.
6. **DI / layer separation, hermetic gate** - PASS. The gate still gets its endpoint from the repo's
   single DSN module (no URL re-parsing), and finding 3 removed the only remaining network dependency
   in the gate (no `npx` invocation anywhere in a generated check.sh).
7. **Style authority** - PASS. Bash follows the surrounding file's conventions; the generated Python
   and the fixture both pass `ruff check` and `ruff format --check`.
8. **Security audit before suppress** - PASS. Nothing was suppressed. The one lint finding raised on my
   own fixture (`PLW1510 subprocess.run without explicit check`) was fixed in the fixture rather than
   silenced or ignored.
9. **Security critic** - PASS. No credential is printed anywhere (DSNs stay credential-free, refused
   targets remain redacted); the provisioning hint is printed, never executed, and names a loopback
   trust-auth scratch cluster; the tool still never reads `.env`, and the derived-name validation
   prevents an injected identifier reaching the printed command.
10. **Git provenance** - N/A for a builder (no git write command run; orchestrator commits with the
    run id 20261201-equityscout-tdd-replication). Provenance of the change is this file plus the
    README verification section.
11. **Cache correctness** - N/A. No cache introduced.
12. **Idempotency** - PASS. The probes are read-only; re-running the gate after provisioning converges
    to green; the scaffolder re-run with `--force` was proven (written=3, generated file re-parses,
    gate green again); the printed provisioning command is only shown when the object is missing, and
    a duplicated `CREATE ROLE`/`CREATE DATABASE` errors rather than acting silently.
13. **Unicode/string contract** - PASS. No new user-facing string comparison; identifiers are already
    validated as `[a-z_][a-z0-9_]*` (max 63) before they can reach the printed command; classification
    uses case-insensitive matching over Postgres's own ASCII error text.
14. **Version/contract discipline** - N/A for semver (this is a tool, not a versioned artifact), with
    the breaking-tightening note on record: two previously-green cases now exit 1 (bare node package
    with no test script; resolved-but-absent database), documented in README "What it does" items 3-4
    and follow-ups 1, 4 and 6.
15. **TypeScript compiler checks** - PASS. The gate runs `node_modules/.bin/tsc --project tsconfig.json
    --noEmit --pretty false` (project mode, single tsconfig documented), proved against real source:
    typescript 7.0.2 installed as a dev dependency in the fixture, TS2322 at `src/index.ts(3,14)` made
    the stage exit 1, and the stage exited 0 after the fix. No `@ts-ignore`/`--nocheck` anywhere; the
    empty-solution-root risk is avoided because the stage only runs where a tsconfig exists and coverage
    was demonstrated by an injected error. Repos with project references still wire `tsc -b` into their
    own `typecheck` script (README follow-up 6).

## Not fully closed

Nothing in the four findings is left open. Two honest edges stay on record instead of being papered
over: (a) the gate now requires a `psql` client on PATH to prove existence, and a machine without one
gets a named red stage rather than a fallback probe - that is fail-closed by design, but it is a new
prerequisite for Postgres-backed gates; (b) the provisioning hint hard-codes this workspace scratch
cluster's superuser name (`pgtest`, overridable), because a copy-pasteable command cannot name a
generic one. The concurrency incident worth the orchestrator's attention: the scratch cluster is shared
with the concurrent TDD session and was stopped out from under a gate run twice during this unit - the
gate reported it correctly, but two sessions on one cluster will keep colliding.
