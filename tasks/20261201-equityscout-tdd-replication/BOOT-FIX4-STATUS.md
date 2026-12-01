# BOOT-FIX4 — tidy the five FIX dispositions from CRITIC-BOOTSTRAP-R4

Run: 20261201-equityscout-tdd-replication · Unit: BOOT-FIX4 · Spec base HEAD `5d9dde9`
Repo HEAD when this unit started: `9dbc047`; HEAD when the acceptance run finished: `db0f1bf` (other
sessions advanced the repo; nothing under `tools/` changed except the eight files below).
Files changed (168 insertions, 45 deletions, from read-only `git diff --stat`):
`tools/bootstrap-tdd.sh`, `tools/check.sh`, `tools/bootstrap-tdd-README.md`,
`tools/fixtures/fixture_lib.sh`, `tools/fixtures/db_existence.sh`, `tools/fixtures/precedence.sh`,
`tools/fixtures/node_fail_closed.sh`, `tools/fixtures/ts_local_compiler.sh`, plus this status file.
No git write command was run by this unit (needs commit: the nine files above).

## Step 1 — read the report and the files under change

CRITIC-BOOTSTRAP-R4.md verdict: PASS-with-notes. FIX items 1-5 as dispatched; finding 6 ACCEPT
(pg-local.sh's own scratch identity), finding 7 no action (`uv run --no-sync`). Every finding was confirmed
on disk before editing: the compound pre-clean DROP, `@PGTOOL@` reaching the generated `scripts/check.sh`
(line 260 of the old file) and the generated constitution header (line 291), the uv exit-2 fall-through,
the four fixtures sharing `mkdir -p /workspace/_scratch_boot_fix3` with only `rm -rf "$TMP"` in their traps,
and the coarse `[0-9]{8}-equityscout-tdd-replication` line exclusion.

## FIX 1 — warn, gate 11 (compound pre-clean DROP): FIX'd

`tools/fixtures/db_existence.sh`: `admin_sql()` now takes exactly ONE statement, runs it in its own `psql`
invocation, captures stderr, prints `psql statement failed (rc=N): <statement>` plus the server message when
it fails, and returns that rc instead of discarding it. The pre-clean and the teardown are both two
invocations, and no `> /dev/null 2>&1` hides a DROP failure anywhere in the fixture.

Proof (grep: no compound statement list left under tools/):

    $ grep -rn 'DROP DATABASE.*;.*DROP ROLE' tools/ | wc -l
    0
    $ grep -rn 'admin_sql ' tools/fixtures/db_existence.sh
    50:    admin_sql "DROP DATABASE IF EXISTS $DB;"        # teardown
    51:    admin_sql "DROP ROLE IF EXISTS $ROLE;"
    114:admin_sql "DROP DATABASE IF EXISTS $DB;"           # pre-clean
    115:admin_sql "DROP ROLE IF EXISTS $ROLE;"

Proof (live, the exact scenario the pre-clean exists for): the debris a SIGKILLed run would leave was planted
first (`CREATE ROLE dbgate_fix3 LOGIN;` + `CREATE DATABASE dbgate_fix3_test OWNER dbgate_fix3;`), then
`bash tools/check.sh` ran. The fixture reported no pre-clean failure, its run 1 still saw the database
absent (`test DB: dbgate_fix3_test NOT FOUND on 127.0.0.1:5433 (role dbgate_fix3 does not exist...)`), its
provisioning step succeeded (`ok provisioning the throwaway role and database succeeds (exit 0)`), and the
gate was green. With the old single-`-c` form the planted role would have survived the aborted implicit
transaction and the next `CREATE ROLE` would have produced a false red.

## FIX 2 — warn, gate 7 (absolute harness path baked into generated files): FIX'd

`tools/bootstrap-tdd.sh` resolves pg-local.sh's own location into a labelled hint at scaffold time
(`PGTOOL_REL`, `PGTOOL_HINT="<this-harness>/tools/pg-local.sh"`, `PGTOOL_HINT_NOTE`) and substitutes those
for `@PGTOOL@` in the generated `scripts/check.sh` (plus a new `@PGTOOLNOTE@`). The generated
CONSTITUTION.md header uses the same labelled hint instead of `$PGTOOL`. The hint is printed only: no
generated stage reads or executes it, so a repo on a host where no such script exists runs the gate
identically. README lines 106-107 were left as-is: they document this harness, not a generated artefact.

Proof (throwaway scaffold, then grep the generated files):

    scaffold rc=0
    grep -c '/workspace/multiagent'  proofrepo/scripts/check.sh: 0
    grep -c '/workspace/multiagent'  proofrepo/CONSTITUTION.md: 0
    the only pg-local mentions in the generated files:
      scripts/check.sh:159:  echo "  bash <this-harness>/tools/pg-local.sh run   # label: the
        scratch-cluster control script of the harness that ran this scaffold. It sits beside
        bootstrap-tdd.sh on that machine, it is not part of this repo, and this gate never runs it;
        on another host point this line at that host's own control script, or start Postgres any
        other way."
      CONSTITUTION.md:20: >   <this-harness>/tools/pg-local.sh. That label sits beside bootstrap-tdd.sh ...

Proof (that generated gate with Postgres down - loopback DSN on a port with no listener):

    TEST_DATABASE_URL='postgres://proofrole@127.0.0.1:55999/proof_test' bash scripts/check.sh  -> exit 1
    test DB: Postgres UNREACHABLE 127.0.0.1:55999 database proof_test (127.0.0.1:55999 - no response)
      bash <this-harness>/tools/pg-local.sh run   # label: ...
    pytest: SKIPPED (no server is answering on 127.0.0.1:55999)

## FIX 3 — note, gate 11 low (refusal reason printed twice): FIX'd

In the generated gate (`tools/bootstrap-tdd.sh` template) the uv attempt now has a third branch: if the rule
ran under uv and the status field of its last line is `refused`, that verdict is terminal, so the stdlib
fallback is skipped and uv's exit code (2) and field line are kept untouched. A new `field_status_of()`
helper reads the status field; the fields are parsed before the verdict is echoed; and the skip is stated
explicitly. Fail-closed behaviour is unchanged: `status=1`, the refusal is still reported as a refusal,
pytest is still skipped, and no path reaches DONE. The ok-path resolver line the fixtures assert
(`test DB: DSN resolved by uv run --no-sync python -m dsn_env`) is unchanged.

Proof (generated gate against a non-loopback target):

    TEST_DATABASE_URL='postgres://someone:S3cret@db.example.com:5432/appdb' bash scripts/check.sh -> exit 1
    test DB: DSN RULE REFUSED (tests/dsn_env.py exit 2 via uv run --no-sync python -m dsn_env): refusing
      production database: TEST_DATABASE_URL points at db.example.com:5432
      (postgres://someone@db.example.com:5432/appdb). Tests only ever run against loopback Postgres ...
    test DB: stdlib fallback skipped: the rule already ran under uv and its refusal (tests/dsn_env.py exit 2)
      is terminal, so re-running it would print the same reason twice
    count of REFUSED lines: 1   count of reason occurrences: 1   count of password leaks: 0
    no "DSN resolved by ... fallback because ..." line: the fallback was skipped as stated

## FIX 4 — warn, gate 1 (empty scratch parent left by every run): FIX'd

`tools/fixtures/fixture_lib.sh` gained `SCRATCH_ROOT` (`BOOT_TDD_SCRATCH_ROOT`, default
`/workspace/_scratch_boot_tdd`), `FIXTURE_NAMES`, `scratch_make <name>` (creates `ROOT/<name>` and a mktemp
directory inside it) and `scratch_remove` (delete the temp dir, `rmdir` the fixture's own parent, then
`rmdir` the root when it is empty; a parent that is not empty is reported rather than deleted). All four
fixtures call `scratch_make` and trap `scratch_remove`, so the shared fixed
`/workspace/_scratch_boot_fix3` is gone from the sources and the stale empty directory earlier runs left was
removed. `tools/check.sh` sources the library (one definition, no second copy of the list) and ends with the
new stage `no fixture scratch left behind`, which fails the gate if any `/workspace/_scratch_boot*` tree
survives the run.

Proof (the gate run twice):

    run 1: no fixture scratch left behind: 0 ... DONE: tools/check.sh exit 0   FINAL1 tools/check.sh exit=0
           scratch trees after run 1: ls: cannot access '/workspace/_scratch_boot*': No such file or directory
    run 2: no fixture scratch left behind: 0 ... DONE: tools/check.sh exit 0   FINAL2 tools/check.sh exit=0
           scratch trees after run 2: ls: cannot access '/workspace/_scratch_boot*': No such file or directory
    final scratch tree check: ls: cannot access '/workspace/_scratch_boot*': No such file or directory

The stage also failed exactly as designed earlier in this unit, while the stale
`/workspace/_scratch_boot_fix3` still existed: `no fixture scratch left behind: 1` produced
`NOT DONE: tools/check.sh exit 1`.

## FIX 5 — note, gate 7 low (run-id exclusion too coarse): FIX'd

`tools/check.sh`: `no_foreign_names()` now greps each candidate line, blanks out ONLY the
`tasks/<run-id>/` path shape (`strip_own_run_paths()`), and re-scans the remainder of that same line, so a
run id travelling with a genuine foreign reference is caught. The exclusion is still declared in the stage
output. Finding worth recording: the narrowing immediately flagged three README section headings that
carried the bare run id outside any path shape, so those headings were rewritten to
`(BOOT-FIXn; provenance: tasks/20261201-equityscout-tdd-replication/)` - the documentation was made to
satisfy the check rather than the check being loosened.

Proof (the stage function extracted verbatim from a throwaway copy of tools/ and run there):

    unplanted copy -> clean bootstrap-tdd.sh / clean bootstrap-tdd-README.md / clean all fixtures ...
                      unplanted stage rc=0
    planted line 273: "Provenance: see tasks/20261201-equityscout-tdd-replication/BOOT-FIX3-STATUS.md,
                      which recorded the clinic_test database and a /workspace/equityscout path."
                   -> FOREIGN NAME in bootstrap-tdd-README.md: 273:Provenance: ...   planted stage rc=1
    throwaway copy deleted: ls: cannot access '/tmp/bootfix5b': No such file or directory

## Acceptance (run end to end)

    $ bash -n on every shell file under tools/ and tools/fixtures/
      bash -n tools/bootstrap-tdd.sh: 0          bash -n tools/check.sh: 0
      bash -n tools/pg-local.sh: 0               bash -n tools/fixtures/db_existence.sh: 0
      bash -n tools/fixtures/fixture_lib.sh: 0   bash -n tools/fixtures/node_fail_closed.sh: 0
      bash -n tools/fixtures/precedence.sh: 0    bash -n tools/fixtures/ts_local_compiler.sh: 0
    $ grep -cEi 'clinic|equityscout|easeapply|koya' tools/bootstrap-tdd.sh
      0
    $ bash tools/check.sh   (Postgres provisioned in the same invocation: tools/pg-local.sh ensure)
      bash -n (tools + fixtures): 0
      no foreign project names: 0
      fixture precedence: 0            (18 assertions green)
      fixture node_fail_closed: 0      (9 assertions green)
      fixture ts_local_compiler: 0     (14 assertions green)
      fixture db_existence: 0          (15 assertions green)
      no fixture scratch left behind: 0
      DONE: tools/check.sh exit 0      (run twice: FINAL1 exit=0, FINAL2 exit=0)

## Gates 1-15 self-certification

1. Single responsibility - PASS: `admin_sql` (one statement, reported), `field_status_of` (status field
   only), `scratch_make` / `scratch_remove`, `strip_own_run_paths`, `no_scratch_leftovers`.
2. Flat logic - PASS: guard clauses and early returns preserved; deepest new nesting is 3
   (`if command -v uv` then `if/elif/else`).
3. Arity <=3 - PASS: every new function takes exactly one argument.
4. Error handling at I/O boundaries - PASS: psql failures surfaced with rc and server text; the
   DROP-swallowing `> /dev/null 2>&1` redirections are gone; probe paths keep explicit verdicts.
5. No hard-coded config, no duplication - PASS with justification: `SCRATCH_ROOT` and `FIXTURE_NAMES` are
   defined once in `fixture_lib.sh` and sourced by `check.sh`; the scratch default is env-overridable
   (`BOOT_TDD_SCRATCH_ROOT`); the hint text exists once in `bootstrap-tdd.sh`.
6. Testability / layering - JUSTIFIED: injection points unchanged (endpoint read from pg-local.sh, stub
   compiler in the TS fixture); no new external dependency constructed inside business logic.
7. Style authority - PASS: matched the files' existing 2-space indent and `func() {  # comment` convention;
   the repo has no shell formatter to obey.
8. Zero-day audit - PASS: each change audited as it was made; no suppression, ignore or per-file exclusion
   added; the net effect is less output hidden and a wider foreign-name scan.
9. Security - PASS: DSN refusal semantics unchanged; the refusal proof shows 0 password leaks
   (`grep -c 'S3cret'` = 0); no new network or file surface introduced.
10. Git provenance - N/A for this lane: no git write command run; the commit belongs to the orchestrator
    ("needs commit" listed at the top). Run id for the commit message: 20261201-equityscout-tdd-replication.
11. Caching - N/A: no cache introduced. The critic filed finding 1 under gate 11 as
    correctness/idempotency; it is closed under gate 12 and the numbering difference is recorded, not glossed.
12. Idempotency / re-run safety - PASS: fixtures are re-runnable and the pre-clean was proven live against
    planted debris; teardown drops database then role in separate invocations and reports any failure.
13. Unicode / strings - N/A with reason: no user-facing comparison changed; the run-path pattern and the
    foreign-name pattern were verified on both the planted and unplanted fixtures (ASCII source paths).
14. Versioning - JUSTIFIED: `tools/` is not a versioned package, so there is no semver field to bump; the
    behaviour change (a new failing stage in `tools/check.sh`, different generated-gate hint wording) is
    disclosed in the README's BOOT-FIX4 section, which is the MAJOR-equivalent notice here.
15. TypeScript compiler - N/A with evidence: no `.ts`/`tsconfig` file was touched, the generated gate's
    gate-15 wiring is unchanged, and `fixture ts_local_compiler` (14 assertions, green) proves it still calls
    `node_modules/.bin/tsc --project ... --noEmit` and refuses to fetch a compiler.

## Cleanup confirmation

- No database left: `select datname from pg_database where datname like 'dbgate%' or datname like 'proof%'
  or datname like 'prec_%'` -> empty. No role left: the matching `pg_roles` query for `dbgate%`,
  `proofrole%`, `prec%`, `tsdemo%` -> empty. The only DB objects this unit created were fixture throwaways
  plus the deliberately planted debris, and both paths dropped them.
- Scratch: `ls -d /workspace/_scratch_boot*` -> No such file or directory after both gate runs and at the
  final check. The proof scaffold lived under `/tmp/bootfix4.*`, the FIX 5 copies under `/tmp/bootfix5` and
  `/tmp/bootfix5b`; each deletion was confirmed with `No such file or directory`.
- Scratch cluster: it was `PG DOWN` when this unit started, was raised with `bash tools/pg-local.sh ensure`
  inside the gate invocations, and was stopped again - final `bash tools/pg-local.sh status` reports
  `PG DOWN 127.0.0.1:5433`.
- `.env` was never read; nothing under `/workspace/clinic-booking-py` or `/workspace/equityscout` was read
  or written; no git write command was run.

## Read-back (what the shipped sources now say)

- `tools/bootstrap-tdd.sh`: `PGTOOL_REL` / `PGTOOL_HINT` / `PGTOOL_HINT_NOTE` (78-85);
  `-e "s|@PGTOOL@|$PGTOOL_HINT|g"` and `-e "s|@PGTOOLNOTE@|$PGTOOL_HINT_NOTE|g"` (268-269); the labelled
  hint in the constitution header (300-303); `field_status_of()` after `try_uv`; the three-branch uv
  resolution with the refusal-is-terminal comment; parse-before-echo plus `$dsn_skip`.
- `tools/check.sh`: sources `fixtures/fixture_lib.sh`; `FOREIGN_NAMES`, `strip_own_run_paths` and the
  per-line re-scan inside `no_foreign_names`; `no_scratch_leftovers`; the final
  `run_stage "no fixture scratch left behind"`.
- `tools/fixtures/fixture_lib.sh`: `SCRATCH_ROOT`, `FIXTURE_NAMES`, `scratch_make`, `scratch_remove`.
- `tools/fixtures/db_existence.sh`: single-statement `admin_sql` with reported failure; two DROPs in
  teardown (50-51) and two in the pre-clean (114-115); `scratch_remove` inside `cleanup`.
- `tools/fixtures/{precedence,node_fail_closed,ts_local_compiler}.sh`:
  `scratch_make <name> || exit 1` plus `trap scratch_remove EXIT`.
- `tools/bootstrap-tdd-README.md`: three headings rewritten to the `tasks/<run-id>/` shape, plus a new
  BOOT-FIX4 section describing all five fixes.

No open finding, no blocker, nothing unfinished.

tools/check.sh exit 0 — stages: bash -n (tools + fixtures): 0; no foreign project names: 0; fixture precedence: 0; fixture node_fail_closed: 0; fixture ts_local_compiler: 0; fixture db_existence: 0; no fixture scratch left behind: 0.
