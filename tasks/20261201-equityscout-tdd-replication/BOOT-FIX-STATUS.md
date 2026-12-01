# BOOT-FIX status - tools/bootstrap-tdd.sh (run 20261201-equityscout-tdd-replication)

Unit: close the critic findings of CRITIC-BOOTSTRAP.md (verdict PASS-with-notes) against
`tools/bootstrap-tdd.sh` as shipped in commit 1147218. Files changed by this unit:
`tools/bootstrap-tdd.sh`, `tools/bootstrap-tdd-README.md`, this file. No project repo was
touched (no `/workspace/clinic-booking-py`, no `/workspace/equityscout`), no `.env` was read,
no git write command was run (`git status --porcelain -- tools/` -> ` M tools/bootstrap-tdd.sh`
only; needs commit: tools/bootstrap-tdd.sh, tools/bootstrap-tdd-README.md,
tasks/20261201-equityscout-tdd-replication/BOOT-FIX-STATUS.md).

## FINDING 1 (warn, gate 10 - hard-coded pilot values): disposition = FIX

Implementation, all in `tools/bootstrap-tdd.sh` (10 targeted edits, no file re-emitted):

1. Flags parsed: `--test-db NAME`, `--test-db=NAME`, `--test-user NAME`, `--test-user=NAME`;
   a missing value hits `usage_die` (exit 2). USAGE string lists them.
2. Derivation: `normalise_ident()` lowercases the repo basename, collapses each run of
   non-alphanumerics to a single `_`, trims leading/trailing `_`; database = ident + `_test`,
   role = ident. `is_pg_ident()` validates `[a-z_][a-z0-9_]*` and <= 63 characters (Postgres
   identifier limit) for derived and flag-supplied names alike.
3. One precedence, documented in the tool header, the README and the generated module:
   flag > `BOOTSTRAP_TEST_DB` / `BOOTSTRAP_TEST_USER` env > derivation. The generated module
   keeps its own runtime override `TEST_DSN_DEFAULT`.
4. `pg-local.sh dsn` is now the host/port source only (it used to supply the whole DSN), so
   the cluster's own scratch names are no longer inherited; `SCRATCH_DSN` is composed as
   `postgres://ROLE@HOST:PORT/DB` with the derived role and database. A non-loopback host
   reported by pg-local.sh is refused outright, so a remote endpoint cannot be baked in.
5. Generated `tests/dsn_env.py`: the SCRATCH_DSN / SCRATCH_PORT / SCRATCH_DB placeholders now
   carry derived values; precedence item 3 explains derivation and both override paths; the
   provenance line names the pilot, not another project's repo.
6. Generated refusal text names the repo's own database. Generated CONSTITUTION.md header names
   the derived database, role and endpoint instead of the borrowed scratch-cluster DSN. The tool
   logs the derived identity plus an honesty note that `pg_isready` proves only that the server
   listens, so the named database must be provisioned once (README follow-up 4).

Proven behaviour preserved: single precedence, loopback/unix-socket only, non-loopback refused
as production with the password redacted, 0x1f field exchange, exit 2 on refusal.

### Verification (a) default derivation, repo `Demo-App` (throwaway uv Python+Postgres repo)

    $ bash tools/bootstrap-tdd.sh /workspace/_scratch_boot_fix/Demo-App
      scratch identity: database demo_app_test as role demo_app on 127.0.0.1:5433 (db source: derived from repo name; role source: derived from repo name)
      note: pg_isready proves only that the server listens - create demo_app_test once on the scratch cluster before its first database test (bootstrap-tdd-README.md follow-up 4)
      postgres: yes (evidence: pyproject.toml)
      wrote: .../CONSTITUTION.md ; wrote: .../scripts/check.sh (stages: postgres test-DB mode; python=yes; node=none)
      wrote: .../tests/dsn_env.py (single DSN precedence; loopback/unix-socket only; non-loopback refused as production; credentials redacted)
    summary: stack=python written=3 skipped=0 dry_run=0

    $ grep -n 'TEST_DSN_DEFAULT", \|SCRATCH_DATABASE = ' Demo-App/tests/dsn_env.py
    38:    "TEST_DSN_DEFAULT", "postgres://demo_app@127.0.0.1:5433/demo_app_test"
    41:SCRATCH_DATABASE = "demo_app_test"

    $ python3 Demo-App/tests/dsn_env.py | sed 's/\x1f/|/g'      # 0x1f fields shown with |
    ok|127.0.0.1|5433|demo_app_test|demo_app||
    probe exit=0

    $ bash Demo-App/scripts/check.sh        # tests/test_dsn.py asserts the resolved DSN ends with /demo_app_test
    ruff check (.): 0
    ruff format --check (.): 0
    test DB: Postgres 127.0.0.1:5433 database demo_app_test (127.0.0.1:5433 - accepting connections)
    1 passed in 0.10s
    pytest (.): 0
    DONE: check.sh exit 0

### Verification (b) flag override, repo `flagapp`

    $ bash tools/bootstrap-tdd.sh flagapp --test-db myapp_test --test-user myapp_role
      scratch identity: database myapp_test as role myapp_role on 127.0.0.1:5433 (db source: --test-db flag; role source: --test-user flag)
    $ grep -n 'TEST_DSN_DEFAULT", ' flagapp/tests/dsn_env.py
    38:    "TEST_DSN_DEFAULT", "postgres://myapp_role@127.0.0.1:5433/myapp_test"
    $ python3 flagapp/tests/dsn_env.py | sed 's/\x1f/|/g'
    ok|127.0.0.1|5433|myapp_test|myapp_role||

    Env override (documented): BOOTSTRAP_TEST_DB=envwin_test BOOTSTRAP_TEST_USER=envwin_role ... --dry-run
      scratch identity: database envwin_test as role envwin_role on 127.0.0.1:5433 (db source: env BOOTSTRAP_TEST_DB; role source: env BOOTSTRAP_TEST_USER)
    Invalid identifier rejected, not sanitised:
      $ ... --dry-run --test-db "Bad Name!"
      ERROR: test database name is not a valid Postgres identifier (--test-db flag): Bad Name! - use --test-db with [a-z_][a-z0-9_]*, max 63 chars
      exit=2

### Verification (c) non-loopback DSN still refused, password redacted

    $ TEST_DATABASE_URL='postgresql://appuser:S3cr3tPassw0rd@db.example.com:5432/app_prod' python3 tests/dsn_env.py
    refused||||||refusing production database: TEST_DATABASE_URL points at db.example.com:5432 (postgresql://appuser@db.example.com:5432/app_prod). Tests only ever run against loopback Postgres (127.0.0.1, localhost, ::1) or a unix socket. Point TEST_DATABASE_URL at this repo's own scratch database demo_app_test via postgres://demo_app@127.0.0.1:5433/demo_app_test - never a database belonging to another project; see knowledge/local-postgres.md.
    module exit=2          leak scan (grep -c 'S3cr3tPassw0rd'): 0

    ... same env through the generated gate:
    test DB: DSN RULE REFUSED (tests/dsn_env.py exit 2): refusing production database: ... demo_app_test ...
    pytest: SKIPPED (the DSN rule refused before any test could run)
    NOT DONE: check.sh exit 1      gate exit=1   leak scan (gate output): 0

## FINDING 2 (note, gate 1 / test value - bare repo starts red): disposition = REBUT (false positive against the gate's contract; documented follow-up)

The gate is designed to be red until the repo's real commands and dev dependencies are wired,
and it can never be falsely green. Evidence: (i) critic Check 2 showed a zero-test repo reporting
"no tests ran", pytest exit 5, "NOT DONE: check.sh exit 1"; (ii) in this run the Demo-App gate
stayed exit 1 while ruff could not install, and only reached `DONE: check.sh exit 0` once the
stages genuinely passed; (iii) README follow-ups 1-2 tell the adopting builder to wire the real
test command and add dev deps. No code change was appropriate; a stage that silently passes on an
unconfigured repo would be the actual defect.

## FINDING 3 (note, gate 15 - TS branch never exercised): disposition = FIX (proven end to end)

Throwaway `/workspace/_scratch_boot_ts`: package.json with a `typecheck` script
(`tsc --noEmit -p tsconfig.json`), tsconfig.json (`strict`, `noEmit`, nodenext,
`include: ["src/**/*.ts"]`), one `src/greeter.ts` carrying a deliberate type error, and
typescript 5.9.3 installed locally (`npm install --save-dev typescript@5` -> "added 1 package in
11s"; `tsc --version` -> 5.9.3).

    (i) detection:
    $ bash tools/bootstrap-tdd.sh /workspace/_scratch_boot_ts
      manifests found (2): package.json, package-lock.json
      python: no ; node/ts: yes (packages: .) ; postgres: no ; stack: node/ts
      tests/dsn_env.py: N/A (no Python+Postgres stack detected)
    summary: stack=node/ts written=2 skipped=0 dry_run=0

    (ii) gate 15 real coverage (repo-local compiler, not an empty solution root):
    $ node_modules/.bin/tsc -p tsconfig.json --noEmit --listFilesOnly | grep -c '/workspace/_scratch_boot_ts/src'
    1

    (iii) deliberate type error -> gate RED, named stage, non-zero exit:
    $ bash scripts/check.sh
    python stages: N/A (no pyproject.toml / requirements.txt detected)
    -- node package: . --
    eslint (.): SKIPPED (no lint script in package.json)
    prettier (.): SKIPPED (no format:check script)
    == tsc typecheck (.; gate 15) ==
    > tsc --noEmit -p tsconfig.json
    src/greeter.ts(5,14): error TS2322: Type 'string' is not assignable to type 'number'.
    tsc typecheck (.; gate 15): 2
    node tests (.): SKIPPED (no test script; see bootstrap-tdd-README.md follow-ups)
    NOT DONE: check.sh exit 1 - see failures above
    gate exit=1

    (iv) after the fix (`volume: number = shout("attention").length`):
    tsc typecheck (.; gate 15): 0
    DONE: check.sh exit 0
    gate exit=0

    (v) CONSTITUTION.md adaptation for a TS-only stack (generated header lines):
    > Adopted 2026-12-01 into /workspace/_scratch_boot_ts by multiagent/tools/bootstrap-tdd.sh (detected stack: node/ts).
    > - Python: none detected
    > - Node/TS packages: . (gate 15: the generated check.sh runs tsc for these)
    > - Postgres test backend: no (no Postgres dependency found in the manifests)

Open caveat recorded, not hidden: the fallback typecheck stage compiles each detected package's
root tsconfig only. A repo with project references or several tsconfigs must wire `tsc -b` into its
own `typecheck` script - now stated in README follow-up 6. Scratch tree deleted after the proof.

## Additional hardening found while verifying (in-scope, fixed)

The generated gate treated any non-zero exit from `tests/dsn_env.py` as a DSN refusal. A broken
toolchain (uv failed to install a wheel here) was therefore printed as "DSN RULE REFUSED", which
is a false label. The gate now branches on the module's own verdict field: `refused` is a refusal;
otherwise it prints `test DB: UNRESOLVED (tests/dsn_env.py exit N printed no field line): <output>`
and `pytest: SKIPPED (the test backend could not be named)`, still failing the gate. Observed live
before the fix: `test DB: DSN RULE REFUSED ... error: Failed to install: iniconfig-2.3.1 ...`.

## Idempotency re-run (verification iii)

    $ bash tools/bootstrap-tdd.sh /workspace/_scratch_boot_ts
      CONSTITUTION.md: exists, skipping (use --force to replace)
      scripts/check.sh: exists, skipping (use --force to replace)
    summary: stack=node/ts written=0 skipped=2 dry_run=0
    $ bash tools/bootstrap-tdd.sh /workspace/_scratch_boot_fix/Demo-App
      CONSTITUTION.md / scripts/check.sh / tests/dsn_env.py: exists, skipping (use --force to replace)
    summary: stack=python written=0 skipped=3 dry_run=0
    TS md5s unchanged after re-run: YES
    Python md5s unchanged after re-run: YES

## Static checks (verification iv)

    $ bash -n tools/bootstrap-tdd.sh
    bash -n: OK
    $ grep -c clinic tools/bootstrap-tdd.sh
    0        (no occurrence at all, comments included; no hard-coded default anywhere)
    $ grep -n 'postgres://[^ ]*@' tools/bootstrap-tdd.sh
    SCRATCH_DSN is composed from variables only (TEST_USER / SCRATCH_HOST / SCRATCH_PORT / TEST_DB).

Scratch trees `/workspace/_scratch_boot_fix` and `/workspace/_scratch_boot_ts` deleted
(`ls: cannot access ...: No such file or directory` for both). Scratch Postgres at
127.0.0.1:5433 was used only through pg-local.sh for the `dsn` probe and `pg_isready`; the
derived databases were never created (the tests assert the resolved DSN string only), so no
project database was touched.

## Gates 1-15 self-certification

1. Single responsibility: `normalise_ident` (name normalisation), `is_pg_ident` (validation),
   arg parsing, DSN composition and each generated stage do one thing. PASS.
2. Flat logic: guard clauses / early returns in the new bash branches and in the gate's
   refusal-vs-unresolved branches; nesting <= 3. PASS.
3. Arity: no function gained parameters; new inputs come from named variables/flags. PASS.
4. Error handling at I/O boundaries: `pg-local.sh dsn` probe failure falls back to
   127.0.0.1:5433; non-loopback probed host is refused; invalid identifiers exit 2 with a
   message; the gate no longer mislabels a toolchain failure as a refusal; sed/chmod/parse
   failures `die`. PASS (improved).
5. No hard-coded configuration: the pilot DSN is gone from the tool (grep 0); names derive from
   the repo with flag + env overrides. PASS (this was the finding).
6. Testability/layering: `resolve_test_dsn(env=...)` remains injectable; the gate asks the module
   rather than re-parsing URLs. PASS (unchanged).
7. Style authority: bash kept in the file's existing style (no formatter for shell in this repo);
   generated Python follows the pilot file's conventions and passes ruff check + ruff format
   --check in the throwaway gate. PASS.
8. Zero-day audit: every failure path inspected before any suppression; nothing suppressed - no
   `noqa`, no per-file ignore, no `|| true`. The redaction path was re-verified (0 leaks). PASS.
9. Security (critic lane): the tool still reads no .env, prints no credentials, runs no git, and
   now refuses a non-loopback scratch host. PASS for builder-side scope.
10. Git provenance: no git write commands run by this unit; commit needed by orchestrator
    (run id 20261201-equityscout-tdd-replication). N/A for builder by contract; the finding it
    covered (hard-coded values) is fixed.
11. Caching: N/A - no cache introduced.
12. Idempotency: scaffolder re-run proven idempotent (skipped=2/3, md5s unchanged); no retryable
    mutation introduced. PASS.
13. Unicode/strings: `normalise_ident` maps any non-alphanumeric (including accented or
    punctuation-separated repo names) to `_`, so derived identifiers are ASCII-stable; no
    user-facing comparison added. PASS (with the note that exotic names collapse to `_`, which
    `--test-db` can override).
14. Versioning: no semver-managed artifact; behaviour change is a tool change recorded here and
    documented in the README. N/A.
15. TypeScript compiler: proven for the branch this unit covers - repo-local `tsc` 5.9.3 run with
    `-p tsconfig.json --noEmit` (project mode), real source coverage verified by `--listFilesOnly`
    (1 file under src/), RED on TS2322 with non-zero stage and gate exit, GREEN after the fix.
    Commands/configs recorded above. PASS for the scaffolder's TS branch; no TypeScript source of
    mine to compile elsewhere (changes are bash + docs). PASS.

## Closing

Files changed: `tools/bootstrap-tdd.sh` (derived per-repo scratch database/role with
`--test-db`/`--test-user` + `BOOTSTRAP_TEST_DB`/`BOOTSTRAP_TEST_USER` overrides, id validation,
host/port-only pg-local.sh probe, refusal text naming the repo's own database, gate branch that
separates a DSN refusal from a toolchain failure) and `tools/bootstrap-tdd-README.md` (flags,
derivation, provisioning follow-up, 2026-12-01 verification section including the TS proof), plus
this status file. The TS branch is now proven end to end (detection, repo-local tsc with real
coverage, RED on a deliberate type error naming the stage, GREEN after the fix, TS-only
CONSTITUTION.md header) and the tool is cleared for a TypeScript repo, with the one recorded
caveat that multi-tsconfig/project-reference repos must wire `tsc -b` into their own `typecheck`
script. Needs commit: tools/bootstrap-tdd.sh, tools/bootstrap-tdd-README.md,
tasks/20261201-equityscout-tdd-replication/BOOT-FIX-STATUS.md.
