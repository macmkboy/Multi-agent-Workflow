# CRITIC R4 — BOOT-FIX3 (tools/bootstrap-tdd.sh + tools/check.sh + tools/fixtures/)

Blind review of HEAD `fix(tools): DSN resolution needs no driver install (uv --no-sync then stdlib python3
fallback); tools/check.sh done-gate + 5 re-runnable fixtures`. Read: CRITIC-BOOTSTRAP-R3.md,
BOOT-FIX3-STATUS.md, tools/bootstrap-tdd-README.md, AGENTS.md "Definition of done", knowledge/local-postgres.md.
Scope respected: no git writes, no `.env` read, nothing under /workspace/clinic-booking-py or
/workspace/equityscout touched. Scratch /workspace/_scratch_boot_r4 deleted; probe role/database dropped.

## Verdict: PASS-with-notes

The R3 blocker is fixed and proven live, not argued from code. Every claim in the unit's status that I could
execute reproduced here: the gate names the resolved database with no driver install and no network, refuses
to reach DONE when it is absent or the cluster is down, and still reports a non-loopback DSN as a refusal
with the password redacted. `bash tools/check.sh` is green end to end and its five fixtures assert behaviour
rather than prose. The two self-caught defects are genuinely fixed in the fixture source. The admitted
pg-local.sh exclusion is honest. What remains are four warn/note items, none of which let a red gate be read
as done.

## Verification table

| # | Command / check | Result |
|---|---|---|
| 1 | `bash tools/pg-local.sh ensure` | `PG UP 127.0.0.1:5433`, rc 0 |
| 2 | `bash tools/bootstrap-tdd.sh /workspace/_scratch_boot_r4/probe_r4` (python+psycopg manifest) | rc 0, `summary: stack=python written=3 skipped=0` |
| 3 | RUN1 gate, database absent, `http_proxy=https_proxy=127.0.0.1:9 UV_OFFLINE=1 npm_config_offline=true` | rc 1; `test DB: DSN resolved by uv run --no-sync python -m dsn_env`; `ruff check: 0`; `ruff format --check: 0`; `test DB: probe_r4_test NOT FOUND on 127.0.0.1:5433 (role probe_r4 does not exist on the scratch cluster)`; provisioning `psql ... -c 'CREATE ROLE probe_r4 LOGIN;' -c 'CREATE DATABASE probe_r4_test OWNER probe_r4;'`; `pytest: SKIPPED ...`; `NOT DONE` |
| 4 | `CREATE ROLE probe_r4` + `CREATE DATABASE probe_r4_test` (two `-c`, separate transactions) | rc 0 |
| 5 | RUN2 gate, database now exists, same poisoned network | rc 0; `test DB: probe_r4_test EXISTS on 127.0.0.1:5433 as role probe_r4 (psql select 1 -> 1)`; `== pytest (.) ==` `pytest (.): 0`; `DONE: check.sh exit 0` |
| 6 | RUN3 gate, `TEST_DATABASE_URL=postgres://u:secret@db.example.com:5432/proddb` | rc 1; `test DB: DSN RULE REFUSED (tests/dsn_env.py exit 2)`; DSN printed as `postgres://u@db.example.com:5432/proddb`; grep for `secret` in gate output: 0 occurrences; `NOT DONE` |
| 7 | `bash tools/pg-local.sh stop` then RUN4 gate | rc 1; `test DB: server 127.0.0.1:5433 no response`; `test DB: Postgres UNREACHABLE 127.0.0.1:5433 database probe_r4_test`; `pytest: SKIPPED`; `NOT DONE` |
| 8 | cluster restored, drop probe DB then probe role (separate transactions) | rc 0 both, `drops ok` |
| 9 | `bash tools/check.sh` | rc 0; stages: `bash -n (tools + fixtures): 0`, `no foreign project names: 0`, `fixture precedence: 0` (18 assertions ok incl. case D flag AND env, flag wins, env pair rejected, env source not cited), `fixture node_fail_closed: 0`, `fixture ts_local_compiler: 0`, `fixture db_existence: 0`; `DONE: tools/check.sh exit 0` |
| 10 | fixture db_existence run1/run2 inside the gate's own run | `dbgate_fix3_test NOT FOUND ...` then `DONE: check.sh exit 0`; `dbgate_fix3_test` absent from `pg_database` afterwards |
| 11 | leftover scan (databases, roles, /workspace scratch dirs) | my probe DB/role gone; `dbgate_fix3_test` gone; `clinic`/`clinic_test` + `clinic_rc_13128`/`clinic_rc_13181`/`equityscout_e2e` present but dated to other projects (no baseline taken, by-name attribution); `/workspace/_scratch_boot_fix3` exists and is **empty**; `/workspace/_scratch_boot_r4` gone |
| 12 | fixture source inspection: precedence.sh | asserts flag > env > derivation with both set in the same invocation (case D), rejects the losing side, and greps the written `tests/dsn_env.py` for the winning identity — behaviour, not prose |
| 13 | fixture source inspection: ts_local_compiler.sh | `only_executed_npx()` strips comment lines then requires `npx` followed by a command token; the present-compiler half asserts `--project`, `--noEmit`, `tsconfig.json` appear in the stub's recorded argv |
| 14 | `tools/bootstrap-tdd.sh` name handling: `normalise_ident`, `is_pg_ident` (lines 85-100) | repo name is normalised to `[a-z0-9_]` and validated (`[a-z_][a-z0-9_]*`, <=63) for both DB and role before any SQL is emitted |
| 15 | gate 15 (TypeScript compiler) | N/A: the repo and touched files contain no TypeScript; `find` for `tsconfig*.json` / `package.json` at depth 2 returns nothing |
| 16 | security checklist (code-review) over the bash diff | no secrets, no credentials, password redaction verified by grep; SQL identifiers validated (row 14); the generated gate's only network-adjacent act is a loopback `pg_isready`/`psql` |

## Findings

### 1. warn — gate 11 (idempotency/correctness), panel: test-value — FIX
`tools/fixtures/db_existence.sh` cleanup() now correctly issues `DROP DATABASE` and `DROP ROLE` as two
separate psql invocations (verified, lines with `admin_sql "DROP DATABASE IF EXISTS $DB;"` and
`admin_sql "DROP ROLE IF EXISTS $ROLE;"`), and `provision_scratch()` uses two `-c` flags — the self-caught
teardown defect is genuinely fixed. But the pre-clean at the top of the run still has the exact forbidden
shape:
`admin_sql "DROP DATABASE IF EXISTS $DB; DROP ROLE IF EXISTS $ROLE;" > /dev/null 2>&1`.
One `-c` with two statement lists is a single implicit transaction, so `DROP DATABASE` errors, the
transaction aborts, `DROP ROLE` never runs, and because both streams are discarded the failure is invisible.
That is precisely the scenario the pre-clean exists for (debris from a SIGKILLed earlier run): the next
`CREATE ROLE` then fails with "already exists" and the fixture reports a false red. Split it into the same
two invocations cleanup() already uses.

### 2. warn — gate 7 (hard-coded paths), panel: lookahead — FIX
The generated `scripts/check.sh` bakes `@PGTOOL@` out to the absolute harness path, so a scaffolded repo's
UNREACHABLE branch prints `bash /workspace/multiagent/tools/pg-local.sh run` (observed in RUN4). It is a hint
line only and the path is derived from `$TOOLS_DIR` at scaffold time, not literal in the source, so a repo
scaffolded from a different checkout gets the right path — but it is a dependency of a generated repo on a
tool outside that repo, and it hard-codes this workspace's layout into a file the README presents as
portable. Either print it as "the workspace scratch-cluster script (`tools/pg-local.sh` of the harness that
scaffolded this repo)" or gate the hint on the file still existing.

### 3. note — gate 11 (correctness), panel: correctness — FIX (low)
A `dsn_env` refusal (exit 2) is treated as a uv failure first, so the fallback interpreter runs the refusal
again and the reason is printed twice (RUN3: once in `fallback because uv run --no-sync exit 2: refused…`,
once in `DSN RULE REFUSED (tests/dsn_env.py exit 2): refusing production database…`). The verdict is right
and fail-closed; the duplicate is noise a reader has to parse. Special-case exit 2 to skip the fallback.

### 4. warn — gate 1 (fixture hygiene), panel: test-value — FIX
Every fixture does `mkdir -p /workspace/_scratch_boot_fix3` and traps only `rm -rf "$TMP"`, so a
`bash tools/check.sh` always leaves an empty `/workspace/_scratch_boot_fix3` behind (present after my run;
empty, so no debris). Have the fixtures remove the parent when they created it, or put the temp dirs under
`mktemp -d` root without a shared fixed parent. The STATUS claim that the scratch trees were deleted is then
true of the files but not of the directory shell a fresh run recreates.

### 5. note — gate 7 (foreign names), panel: design — FIX (low, tighten)
`no_foreign_names()` in `tools/check.sh` excludes any line matching `[0-9]{8}-equityscout-tdd-replication`,
and lists the exclusion in its own output ("exclusions, declared rather than hidden"). Declared is right;
the pattern is too coarse. Because this unit's run id itself contains `equityscout`, any future README or
fixture line that carries the run id alongside a genuine foreign reference (a copied DSN, a real repo path)
passes silently. Exclude only the provenance path shape `tasks/<run-id>/…` (e.g. `tasks/[0-9]{8}-[a-z-]+/`)
and leave the rest of the line scanned.

### 6. note — gate 7, panel: design — ACCEPT (exclusion is honest)
`tools/pg-local.sh`'s `clinic` / `clinic_test` names are the pre-existing harness scratch identity documented
in knowledge/local-postgres.md, the script is the harness's own cluster control (never copied into a
generated repo: `bootstrap-tdd.sh` only calls its `dsn` subcommand to read host/port, lines 104-113, and
validates the host is loopback before baking anything), and the generated identity is always derived from
the target repo's own name. This is not a loophole hiding a gate-7 defect; it is the one place where the
harness's own fixed identity belongs.

### 7. note — lookahead, panel: lookahead — no action
`uv run --no-sync` cannot make the resolution step lie: `tests/dsn_env.py` is stdlib-only, so a stale venv
changes nothing about which database it names, and the gate prints which interpreter resolved it. Dependency
integrity is not waived, because the ruff/pytest stages still run through `try_uv` **with** sync — a
genuinely missing dependency still fails loudly there (observed: a `psycopg` manifest the poisoned network
could not install never prevented resolution, but also never got the suite run). The one reading a person
could get wrong — "uv resolved this, so the environment is current" — is answered by the printed resolver
line plus the fact that `--no-sync` appears in it verbatim. No change required.

## Adjudication of the four review questions

1. **Blocker**: fixed and proven in all four terminal states (rows 3, 5, 6, 7). No path reaches DONE with
   the database absent, unreachable or unnamed; the refusal path is unchanged and redacts credentials.
2. **Done-gate**: `bash tools/check.sh` rc 0, six stages all 0, five fixtures green, and the fixtures assert
   behaviour (precedence both-directions, argv recorded by a stub compiler, exit codes, DONE/NOT DONE
   verdicts). Cleanup is complete for databases and roles; only the empty parent dir survives (finding 4).
3. **Self-caught defects**: both genuinely fixed — teardown now splits DROP DATABASE from DROP ROLE; the npx
   assertion now filters comments and requires a command position. Finding 1 records the one surviving copy
   of the teardown shape, in the pre-clean rather than the teardown.
4. **Admitted gap**: honest. pg-local.sh is the harness control script; its exclusion is declared in the
   gate's own output and documented in knowledge/local-postgres.md. The README's run-id exclusion is
   acceptable in principle but should be narrowed to the `tasks/<run-id>/` path shape (finding 5).
5. **`uv run --no-sync` risk**: contained (finding 7). The gate's disclosure is adequate as printed.

**Is `tools/bootstrap-tdd.sh` + `tools/check.sh` now fit to be the default adoption path for any repo in
this workspace?** Yes, with the four FIX items above closed (findings 1, 2, 3, 4) — none of which is a
false-green risk, all of which are precision and hygiene.

Verdict: PASS-with-notes. The R3 blocker is closed on evidence I reproduced myself with the network poisoned
in the same way the critic did: the generated gate now names the resolved database with no driver installed,
prints `NOT FOUND` and the exact provisioning command and exits 1 when it is absent, prints `EXISTS` and runs
ruff and pytest to `DONE: check.sh exit 0` once provisioned, prints `UNREACHABLE` and exits non-zero with the
cluster down, and still refuses a non-loopback DSN with the password redacted. `bash tools/check.sh` is green
with six stages at exit 0 and five fixtures that assert behaviour, and the two self-caught defects are fixed
in the fixture source. The remaining notes are a pre-clean that repeats the implicit-transaction DROP shape it
claims to have removed, an absolute harness path baked into the generated gate's hint line, a duplicated
refusal message through the fallback, and an empty scratch parent directory left by every gate run; the
pg-local.sh clinic-name exclusion is honest and the run-id grep exclusion should simply be narrowed. Fit for
default adoption once those four are tidied.