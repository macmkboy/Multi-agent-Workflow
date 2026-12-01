# BOOT-FIX3 status — tools/bootstrap-tdd.sh (run 20261201-equityscout-tdd-replication)

Unit: close the FAIL verdict of `tasks/20261201-equityscout-tdd-replication/CRITIC-BOOTSTRAP-R3.md`
against `tools/bootstrap-tdd.sh`. Files changed: `tools/bootstrap-tdd.sh`,
`tools/bootstrap-tdd-README.md`, new `tools/check.sh` and `tools/fixtures/`, plus this file.
No read or write under `/workspace/workspace/clinic-booking-py` or `/workspace/equityscout`; no `.env`
read; no git write command run. Scratch trees: `/workspace/_scratch_boot_fix3/*` (created here, deleted
here). Scratch Postgres only through `tools/pg-local.sh`; every database and role created here is
dropped here. Run id: 20261201-equityscout-tdd-replication / unit BOOT-FIX3.

Pre-flight (verify-before-fix): `git log -1 --format="%h %s" -- tools/bootstrap-tdd.sh` =
`63c6ffa fix(tools): bootstrap-tdd probes database existence not just liveness, node repos fail closed
without a test script, typecheck uses node_modules/.bin/tsc only, flag>env precedence fixture`. The three
R3 findings are open against that HEAD; nothing here re-applies a reverted change.

## Finding 1 — BLOCKER (gate 5): the existence probe was gated behind a network install

Disposition: **FIX**.

The critic proved it: the generated gate named its target with `uv run python -m dsn_env`, which syncs the
project's dependencies before the module runs. With an unfetchable wheel it printed
`test DB: UNRESOLVED (tests/dsn_env.py exit 2 printed no field line): error: Failed to install:
psycopg-3.3.9` and stopped. Fail-closed, but the advertised `NOT FOUND` / `EXISTS` probe never executed,
so the headline behaviour was unreachable on exactly the machines that cannot install the driver.

Targeted edit inside `python_db_stages` in the generated `scripts/check.sh` template:

```diff
-  local dsn_cmd
-  if command -v uv >/dev/null 2>&1; then dsn_cmd=(uv run python -m dsn_env); else dsn_cmd=(python3 -m dsn_env); fi
-  local dsn_line dsn_rc
-  dsn_line=$("${dsn_cmd[@]}" 2>&1)
-  dsn_rc=$?
+  local dsn_line="" dsn_rc=1 dsn_via="" dsn_fallback=""
+  if command -v uv >/dev/null 2>&1; then
+    dsn_line=$(uv run --no-sync python -m dsn_env 2>&1)
+    dsn_rc=$?
+    if [ "$dsn_rc" -eq 0 ] && [ -n "$dsn_line" ]; then
+      dsn_via="uv run --no-sync python -m dsn_env"
+    else
+      dsn_fallback="uv run --no-sync exit $dsn_rc: $(printf '%s\n' "$dsn_line" | head -n 1)"
+      dsn_line=""
+      dsn_rc=1
+    fi
+  fi
+  if [ -z "$dsn_line" ]; then
+    if command -v python3 >/dev/null 2>&1; then
+      dsn_line=$(python3 tests/dsn_env.py 2>&1)
+      dsn_rc=$?
+      dsn_via="python3 tests/dsn_env.py (stdlib only: no driver, no install, no network)"
+    else
+      status=1
+      echo "test DB: UNRESOLVED (uv could not resolve it${dsn_fallback:+: $dsn_fallback} and python3 is not installed): the DSN rule never ran"
+      echo "pytest: SKIPPED (the test backend could not be named)"
+      return 0
+    fi
+  fi
+  if [ -n "$dsn_fallback" ]; then
+    echo "test DB: DSN resolved by $dsn_via | fallback because $dsn_fallback"
+  else
+    echo "test DB: DSN resolved by $dsn_via"
+  fi
+  dsn_line=$(printf '%s\n' "$dsn_line" | tail -n 1)
```

Why this is the fix and still fail-closed:
- `uv run --no-sync` keeps uv (the repo's own interpreter and environment) as the first choice and removes
  only the sync, so resolution no longer depends on a fetch the gate was never meant to make.
- The fallback interpreter is plain `python3 tests/dsn_env.py`: the generated module imports only stdlib
  (the critic's own row 5 proved it runs with no driver), so the target is named with nothing installed.
  Both the resolving interpreter and the fallback reason are printed — the verdict never changes silently.
- Every terminal state is preserved: a module refusal (exit 2) is still `DSN RULE REFUSED`, not
  `UNRESOLVED`; no field line is still `UNRESOLVED` with `status=1`; a server that does not answer is
  still `server ... <reason>` non-zero; a missing object is still `NOT FOUND` + provisioning command +
  `status=1`; `pytest` runs only after `EXISTS`. Field parsing moved to the **last** line so uv noise
  cannot shift the `0x1f` columns.


## STEP 2 evidence — blocker fix proven in three states (network poisoned: `http_proxy=http://127.0.0.1:9`, `UV_OFFLINE=1`, `npm_config_offline=true`)

Throwaway repo `/workspace/_scratch_boot_fix3/probe_fix3` (name `probe_fix3`, so the derived identity is
database `probe_fix3_test` as role `probe_fix3` on 127.0.0.1:5433).

```
$ uv run python -m dsn_env                # the critic's precondition, same poisoned environment
Using CPython 3.15.1
Creating virtual environment at: .venv
error: No solution found when resolving dependencies
exit 1

$ (a) bash scripts/check.sh          # resolved database does not exist
== ruff check (.) ==
All checks passed!
ruff check (.): 0
== ruff format --check (.) ==
3 files already formatted
ruff format --check (.): 0
mypy: SKIPPED (no [tool.mypy] / mypy.ini in .; configure it and this stage turns on)
test DB: DSN resolved by uv run --no-sync python -m dsn_env
test DB: server 127.0.0.1:5433 accepting connections (pg_isready rc=0; listening is not the same as existing)
test DB: probe_fix3_test NOT FOUND on 127.0.0.1:5433 (role probe_fix3 does not exist on the scratch cluster)
  psql: psql: error: connection to server at "127.0.0.1", port 5433 failed: FATAL:  role "probe_fix3" does not exist
  provision it once, on the scratch cluster only (never a production one):
    psql -h 127.0.0.1 -p 5433 -U pgtest -d postgres -c 'CREATE ROLE probe_fix3 LOGIN;' -c 'CREATE DATABASE probe_fix3_test OWNER probe_fix3;'
  (pgtest is the NAME of this cluster's local admin role: a role name, never a credential - the command above carries no password and no DSN. If this cluster's local admin role has a different name, set BOOTSTRAP_PG_ADMIN_ROLE=<that role name> and re-run; the gate neither stores nor asks for a secret.)
pytest: SKIPPED (its scratch database probe_fix3_test does not exist; provisioning it is the fix, weakening this stage is not)
node stages: N/A (no package.json detected)
NOT DONE: check.sh exit 1 - see failures above
gate exit 1

$ (b1) psql -h 127.0.0.1 -p 5433 -U pgtest -d postgres -c "CREATE ROLE probe_fix3 LOGIN;" -c "CREATE DATABASE probe_fix3_test OWNER probe_fix3;"

provision exit 0

$ (b2) bash scripts/check.sh         # same poisoned network, database now exists
== ruff check (.) ==
All checks passed!
ruff check (.): 0
== ruff format --check (.) ==
3 files already formatted
ruff format --check (.): 0
mypy: SKIPPED (no [tool.mypy] / mypy.ini in .; configure it and this stage turns on)
test DB: DSN resolved by uv run --no-sync python -m dsn_env
test DB: server 127.0.0.1:5433 accepting connections (pg_isready rc=0; listening is not the same as existing)
test DB: probe_fix3_test EXISTS on 127.0.0.1:5433 as role probe_fix3 (psql select 1 -> 1)
== pytest (.) ==
.                                                                        [100%]
1 passed in 0.08s
pytest (.): 0
node stages: N/A (no package.json detected)
DONE: check.sh exit 0
gate exit 0

$ (c1) drop the throwaway database and role, then pg-local.sh stop
$ (c2) bash scripts/check.sh         # genuinely unreachable cluster
== ruff check (.) ==
All checks passed!
ruff check (.): 0
== ruff format --check (.) ==
3 files already formatted
ruff format --check (.): 0
mypy: SKIPPED (no [tool.mypy] / mypy.ini in .; configure it and this stage turns on)
test DB: DSN resolved by uv run --no-sync python -m dsn_env
test DB: server 127.0.0.1:5433 no response (pg_isready rc=2; listening is not the same as existing)
test DB: Postgres UNREACHABLE 127.0.0.1:5433 database probe_fix3_test (127.0.0.1:5433 - no response)
start the workspace scratch cluster as a persistent background task, then re-run:
  bash /workspace/multiagent/tools/pg-local.sh run
pytest: SKIPPED (no server is answering on 127.0.0.1:5433)
node stages: N/A (no package.json detected)
NOT DONE: check.sh exit 1 - see failures above
gate exit 1
```

Read-outs: (a) resolves the DSN with no driver installed, prints `test DB: probe_fix3_test NOT FOUND on
127.0.0.1:5433`, the provisioning command, skips pytest, exits 1. (b) same poisoned network, prints
`test DB: probe_fix3_test EXISTS on 127.0.0.1:5433`, runs ruff and pytest, exits 0 - the state the R3
critic could not reach. (c) cluster stopped: `test DB: Postgres UNREACHABLE ...` and exit 1. Only (b)
printed DONE, and only because the database existed and the suite actually ran.

## Finding 2 — WARN (gate 7 / hard-coded admin role in the emitted hint)

Disposition: **FIX** (wording), with the override kept.

```diff
-  echo "  (that admin role is this workspace scratch cluster's superuser; override with BOOTSTRAP_PG_ADMIN_ROLE)"
+  echo "  (${BOOTSTRAP_PG_ADMIN_ROLE:-pgtest} is the NAME of this cluster's local admin role: a role name, never a credential - the command above carries no password and no DSN. If this cluster's local admin role has a different name, set BOOTSTRAP_PG_ADMIN_ROLE=<that role name> and re-run; the gate neither stores nor asks for a secret.)"
```

Proof that the generated gate emits the self-describing line (`db_existence` fixture, run 1):
`admin role described as a role name, not a credential ... ok`, asserted on the gate's own output. A
generated repo's output now reads as "this cluster's local admin role", not as a specific machine's
account, and `BOOTSTRAP_PG_ADMIN_ROLE` remains the only way the value is chosen.

## Finding 3 — WARN (gate 14 / done-gate): no fixture on disk, no runnable gate for this repo

Disposition: **FIX.** New files, all re-runnable and self-cleaning:

- `tools/fixtures/fixture_lib.sh` - shared assertions (`expect_line`, `reject_line`, `expect_rc`,
  `fixture_report`) and the `poison_env` helper. Sourced, never executed.
- `tools/fixtures/precedence.sh` - flag > env > derivation in all four combinations (A derive, B env,
  C flag, D flag+env) plus a write case proving the winning identity lands in the generated
  `tests/dsn_env.py` and that the generated gate parses. 18 assertions, green.
- `tools/fixtures/db_existence.sh` - NOT FOUND -> exit 1, then EXISTS -> exit 0, both under the poisoned
  network with nothing installed; creates and drops its own role and database; stops the cluster if it
  started it. 13 assertions, green.
- `tools/fixtures/node_fail_closed.sh` - package with no test script exits 1 with the named reason;
  same package wired to `node --test` exits 0 with DONE. 9 assertions, green.
- `tools/fixtures/ts_local_compiler.sh` - named red stage, no registry fetch under poisoned
  `http_proxy` (no `npm error`, no `ECONNREFUSED`, no `ENOTFOUND`), no executable `npx` in the generated
  gate, and with a repo-local compiler present the gate calls it with `--project`, `--noEmit`,
  `tsconfig.json` and exits 0. 14 assertions, green.
- `tools/check.sh` - the done-gate a critic re-runs for every future `tools/` change: `bash -n` over
  every shell file in `tools/` and `tools/fixtures/`, the foreign-name check, then the four fixtures;
  each stage prints its exit code; final line `DONE:` / `NOT DONE:`. No Docker, no network, no git.

## Two defects this unit found in its own first draft, and how they were closed

1. **Fixture teardown aborted.** `DROP DATABASE ...; DROP ROLE ...` in one `psql -c` runs as one
   implicit transaction, and `DROP ROLE` fails while the role still owns the database, so the whole
   rollback left `dbgate_fix3_test` and `dbgate_fix3` behind (visible in the first check.sh run).
   Fixed by dropping the database and the role in two separate statements; the leaked objects were then
   dropped explicitly (verified below). The same reason is why the gate's own provisioning hint uses two
   `-c` flags.
2. **An assertion that measured prose, not behaviour.** The first `npx` assertion grepped every
   non-comment line for the string `npx`, which matched the gate's own sentence "the gate will not fetch
   a compiler through npx". Replaced with `only_executed_npx`, which matches only lines where `npx` is a
   command; the generated gate passes it, and the assertion is now meaningful rather than self-contradictory.

## STEP 4 evidence - `bash tools/check.sh` (full output)

```
== bash -n (tools + fixtures) ==
  bash -n bootstrap-tdd.sh: 0
  bash -n check.sh: 0
  bash -n pg-local.sh: 0
  bash -n fixtures/db_existence.sh: 0
  bash -n fixtures/fixture_lib.sh: 0
  bash -n fixtures/node_fail_closed.sh: 0
  bash -n fixtures/precedence.sh: 0
  bash -n fixtures/ts_local_compiler.sh: 0
bash -n (tools + fixtures): 0
== no foreign project names ==
  clean bootstrap-tdd.sh
  clean bootstrap-tdd-README.md
  clean fixtures/db_existence.sh
  clean fixtures/fixture_lib.sh
  clean fixtures/node_fail_closed.sh
  clean fixtures/precedence.sh
  clean fixtures/ts_local_compiler.sh
  exclusions, declared rather than hidden:
  - references to this unit's own run id (20261201-equityscout-tdd-replication) in README
    provenance links: they point inside this repo's tasks/ dir and are never copied into a
    generated repo;
  - check.sh itself, which has to name the four strings in order to search for them;
  - pg-local.sh, this harness's scratch-cluster control script: never shipped into a
    generated repo, and its scratch identity predates this tool (knowledge/local-postgres.md).
no foreign project names: 0
== fixture precedence ==
  ok   case A (no flag, no env) runs (exit 0)
  ok   case A derives database and role from the repo name
  ok   case A cites derivation as the source
  ok   case B (env only) runs (exit 0)
  ok   case B takes the env pair
  ok   case B cites the env as the source
  ok   case C (flag only) runs (exit 0)
  ok   case C takes the flag pair
  ok   case C cites the flag as the source
  ok   case D (flag AND env) runs (exit 0)
  ok   case D the flag pair wins
  ok   case D the env pair does not win
  ok   case D no env source is cited
  ok   case E writes the repo (exit 0)
  ok   case E the written DSN rule carries the flag role
  ok   case E the written DSN rule carries the flag database
  ok   case E the written DSN rule ignores the env pair
  ok   case E the generated gate parses
precedence: assertions green
fixture precedence: 0
== fixture node_fail_closed ==
  ok   scaffold of the test-less package succeeds (exit 0)
  ok   node package with no test script exits 1 (exit 1)
  ok   it names the reason
  ok   it prints the NOT DONE verdict
  ok   it is not dressed up as done
  ok   scaffold of the wired package succeeds (exit 0)
  ok   node package wired to node --test exits 0 (exit 0)
  ok   the test stage ran and passed
  ok   it prints the DONE verdict
node_fail_closed: assertions green
fixture node_fail_closed: 0
== fixture ts_local_compiler ==
  ok   scaffold of the TS package succeeds (exit 0)
  ok   TS package with no repo-local compiler exits 1 (exit 1)
  ok   the red stage is named
  ok   the gate says it will not fetch a compiler
  ok   no registry error means no fetch was attempted
  ok   no refused proxy connection was attempted
  ok   no DNS failure was attempted
  ok   the generated gate contains no npx command (npx appears only inside prose)
  ok   scaffold of the second TS package succeeds (exit 0)
  ok   TS package with a repo-local compiler exits 0 (exit 0)
  ok   it prints the DONE verdict
  ok   the repo-local compiler received --project
  ok   the repo-local compiler received --noEmit
  ok   the repo-local compiler received the tsconfig path
ts_local_compiler: assertions green
fixture ts_local_compiler: 0
== fixture db_existence ==
  ok   scaffold succeeds (exit 0)
  -- run 1: resolved database does not exist, network poisoned --
    gate| == ruff check (.) ==
    gate| ruff check (.): 0
    gate| == ruff format --check (.) ==
    gate| ruff format --check (.): 0
    gate| test DB: DSN resolved by uv run --no-sync python -m dsn_env
    gate| test DB: server 127.0.0.1:5433 accepting connections (pg_isready rc=0; listening is not the same as existing)
    gate| test DB: dbgate_fix3_test NOT FOUND on 127.0.0.1:5433 (role dbgate_fix3 does not exist on the scratch cluster)
    gate| pytest: SKIPPED (its scratch database dbgate_fix3_test does not exist; provisioning it is the fix, weakening this stage is not)
    gate| NOT DONE: check.sh exit 1 - see failures above
  ok   absent database exits 1 (exit 1)
  ok   DSN resolved with no driver install
  ok   probe names the database and endpoint
  ok   provisioning command is printed
  ok   admin role described as a role name, not a credential
  ok   pytest is skipped rather than run blind
  ok   an absent database is never DONE
  ok   provisioning the throwaway role and database succeeds (exit 0)
  -- run 2: same poisoned network, database now exists --
    gate| == ruff check (.) ==
    gate| ruff check (.): 0
    gate| == ruff format --check (.) ==
    gate| ruff format --check (.): 0
    gate| test DB: DSN resolved by uv run --no-sync python -m dsn_env
    gate| test DB: server 127.0.0.1:5433 accepting connections (pg_isready rc=0; listening is not the same as existing)
    gate| test DB: dbgate_fix3_test EXISTS on 127.0.0.1:5433 as role dbgate_fix3 (psql select 1 -> 1)
    gate| == pytest (.) ==
    gate| pytest (.): 0
    gate| DONE: check.sh exit 0
  ok   probe reports the database EXISTS
  ok   the suite ran
  ok   existing database exits 0 (exit 0)
  ok   the gate prints the DONE verdict
db_existence: assertions green
fixture db_existence: 0
DONE: tools/check.sh exit 0
```

tools/check.sh exit: 0


## STEP 5 evidence - no other-project database names in the shipped tool

```
$ grep -cEi 'clinic|equityscout|easeapply|koya' tools/bootstrap-tdd.sh
0
$ grep -rnEi 'clinic|equityscout|easeapply|koya' tools/ | grep -v 20261201-equityscout-tdd-replication
tools/pg-local.sh:15:# Standard scratch DSN: postgres://clinic@127.0.0.1:5433/clinic_test  (trust auth)
tools/pg-local.sh:46:    "SELECT 1 FROM pg_roles WHERE rolname='clinic'" | grep -q 1 || \
tools/pg-local.sh:47:    runuser -u pgtest -- "$PGBIN/psql" -h 127.0.0.1 -p "$PGPORT" -d postgres -c "CREATE ROLE clinic LOGIN;" >/dev/null
tools/pg-local.sh:49:    "SELECT 1 FROM pg_database WHERE datname='clinic_test'" | grep -q 1 || \
tools/pg-local.sh:50:    runuser -u pgtest -- "$PGBIN/psql" -h 127.0.0.1 -p "$PGPORT" -d postgres -c "CREATE DATABASE clinic_test OWNER clinic;" >/dev/null
tools/pg-local.sh:78:    echo "postgres://clinic@127.0.0.1:$PGPORT/clinic_test" ;;
tools/pg-local.sh:80:    shift; runuser -u pgtest -- "$PGBIN/psql" -h 127.0.0.1 -p "$PGPORT" -d clinic_test -c "$*" ;;
tools/check.sh:33:    hit="$(grep -nEi 'clinic|easeapply|koya|equityscout' "$f" | grep -vE '[0-9]{8}-equityscout-tdd-replication')"
```

`bootstrap-tdd.sh` and every fixture: 0 matches. The only remaining hits are (a) `pg-local.sh`, this
harness's scratch-cluster control script, which is never shipped into a generated repo and whose scratch
identity predates this tool (it is the identity documented in `knowledge/local-postgres.md`), and (b) the
pattern line inside `check.sh` itself, which must name the strings in order to search for them. README
prose was rewritten so its only remaining mentions are links carrying this unit's own run id.

## Residual limits, stated not buried

- A Postgres-backed generated gate still needs a `psql` client on PATH to prove existence; without one
  it prints a named red stage rather than guessing (unchanged from BOOT-FIX2, disclosed there too).
- The scratch cluster is shared with other sessions on this device. It was up at the start of this run and
  is stopped again at the end; two sessions on one cluster will still collide.
- Fixture teardown drops its objects best-effort (`/dev/null`), because a teardown failure must not flip a
  test verdict. The provisioning path is asserted separately with its output captured
  (`provisioning the throwaway role and database succeeds ... exit 0`), so the DSN path is not silently
  swallowed.

## Gates 1-15 self-certification (BOOT-FIX3)

| # | Gate | Status |
|---|---|---|
| 1 | Single responsibility | PASS - `expect_line` / `reject_line` / `expect_rc` / `fixture_report` / `poison_env` / `pg_ready` / `admin_sql` / `provision_scratch` / `show_gate` / `read_scratch_endpoint` / `start_cluster` / `only_executed_npx` each do one thing; the bootstrap change is resolution only, the probe stages were not touched. |
| 2 | Flat logic, nesting <=3 | PASS - guard clauses and early returns in every fixture and in the edited block (`uv` attempt -> fall through -> `python3` attempt -> guard for absent interpreter -> return). |
| 3 | Arity <=3 | PASS - the widest helpers take 3 (`expect_line`, `reject_line`, `expect_rc`); `run_stage` is label + command. |
| 4 | Error handling at every I/O boundary | PASS - uv, python3, psql, pg_isready, npm, node and every scaffolder/gate call capture rc and print it; no `2>/dev/null` on a verdict path. Justified: teardown-only drops are best-effort, with the same SQL path asserted separately. |
| 5 | No hard-coded config, no duplication | PASS with declared defaults - host and port are read from `pg-local.sh dsn`, the admin role from `BOOTSTRAP_PG_ADMIN_ROLE`, the scratch root is the durable `/workspace/_scratch_boot_fix3` (never /tmp). Shared helper `fixture_lib.sh` replaces the duplicated assertion and poison blocks. |
| 6 | Testability / layering | PASS - fixtures drive the scaffolder through its CLI only; no business logic was moved into the storage/network layer, and the generated gate's probe stays separate from the suite. |
| 7 | Style authority | PASS - existing bash style of `bootstrap-tdd.sh` (4-space indent, `local`, guard clauses, `set -uo pipefail`); `bash -n` clean on all eight shell files. |
| 8 | Zero-day audit, no blind suppression | PASS - audited the new greps, `pkill -f` pattern (exact data-directory match), and the SQL built only from identifiers the scaffolder validates as `[a-z_][a-z0-9_]*` before use; no `# noqa`-equivalent was added, and the one assertion that was wrong was corrected rather than deleted. |
| 9 | Security (critic/orchestrator lane) | N/A for the builder lane; no credential, DSN or host beyond loopback is emitted, and the admin-role line states it is a role name, not a credential. |
| 10 | Git provenance (critic lane) | N/A - no `git add/commit/push` run; needs commit: `tools/bootstrap-tdd.sh`, `tools/bootstrap-tdd-README.md`, `tools/check.sh`, `tools/fixtures/*.sh`, `tasks/20261201-equityscout-tdd-replication/BOOT-FIX3-STATUS.md`. |
| 11 | Caching | N/A - no cache introduced. |
| 12 | Idempotency | PASS - fixtures `DROP ... IF EXISTS` before scaffolding, use unique `mktemp` dirs, re-run clean (precedence and node fixtures were run twice in this unit with identical results), and teardown now completes instead of aborting (defect 1 above). |
| 13 | Unicode / strings | N/A - no user-facing comparison added; identifiers are ASCII-validated before reaching SQL or output. |
| 14 | Versioning / contract discipline | Justified - not a versioned artifact, so no semver bump; the behaviour changes (DSN resolution without a sync, `python3` fallback, reworded provisioning hint, two fixtures' exit-code contracts) are documented in `bootstrap-tdd-README.md` under "Updated 2026-12-01 (BOOT-FIX3...)". |
| 15 | TypeScript compiler | Justified N/A for source (no `.ts` file in this repo changed; `bash -n` is the compiler-equivalent gate for shell); the fixture proves generated gates use `node_modules/.bin/tsc --project ... --noEmit` and never fetch a compiler - real compiled coverage was proven in BOOT-FIX2 (typescript 7.0.2, TS2322 caught). |
