# U2A-FIX — critic findings F-1/F-2/F-3 closed

- Run: `20261130-tdd-adoption`
- Repo: `/workspace/clinic-booking-py` (base commit `2ac71d2`, changes left UNCOMMITTED for the orchestrator)
- Files: `tests/dsn_env.py` (new, 183 lines), `tests/conftest.py` (modified), `scripts/check.sh` (modified)
- Gate: `bash scripts/check.sh` → exit 0, **19 passed**, reproduced twice back-to-back at the end
- Test files: untouched. No assertion, no skip, no weakening. `git diff` shows zero +/- lines on
  `TEST_API_KEY`, `APP_TABLES`, `RESET_SQL`, `db_pool`, `clean_tables`, `api_client`, `headers`,
  `db.get_pool`, `db.close_pool`.

## What changed

`tests/dsn_env.py` is now the single DSN rule both callers use:

1. `TEST_DATABASE_URL` — used verbatim, but refused outright unless the host is loopback
   (127.0.0.1 / localhost / ::1) or a unix socket (`?host=/dir`, or no host at all).
2. `DATABASE_URL` — accepted only when it is already loopback AND names a `*_test` database.
3. `TEST_DSN_DEFAULT` — `postgres://clinic@127.0.0.1:5433/clinic_test`.

`scripts/check.sh` no longer parses any URL. It runs `uv run python -m dsn_env`, reads the
0x1f-delimited status/host/port/db/user/socket/note fields, and passes exactly that endpoint to
`pg_isready` (still the actual probe). `tests/conftest.py` imports the same module and probes the
same resolved endpoint with a stdlib socket connect.

Deliberate strictness (gate 9): private-but-non-loopback hosts (e.g. 10.0.0.5) are refused too —
the suite has no supported deployment against a network Postgres. Refused DSNs are printed
**redacted** (password stripped) because the message lands in gate logs.

## Per-finding disposition

- **F-1 (warn) — CLOSED.** The bash re-parser is gone; the probe asks the same module conftest uses
  and probes what it returns. Ambient production `DATABASE_URL` is ignored with an explicit note
  ("ambient DATABASE_URL rejected ...; using the scratch default ...") instead of failing the gate.
  Drift is now structurally impossible: one function, two callers. A comment in check.sh names the
  shared rule and the precedence.
- **F-2 (warn) — CLOSED.** `neon.tech` string matching is gone. `PgTarget.is_allowed_host` is the
  test; any other host raises `ProductionDatabaseError` with "refusing production database:
  TEST_DATABASE_URL points at <host>:<port> ...", from the gate and from a bare `pytest` run alike.
  Loopback and unix sockets stay allowed (unix-socket connect implemented, not just permitted on
  paper).
- **F-3 (warn) — CLOSED.** The false "pg_isready does not exist in this workspace" comment is
  replaced by an accurate one (installed at /usr/bin/pg_isready; conftest still uses a stdlib
  connect so bare pytest refuses on its own). Both sides now print the identical remediation
  command `bash /workspace/multiagent/tools/pg-local.sh run`; conftest's PG_START_COMMAND is that
  one string (the old ensure+status pair is gone).
- **F-4 (note) — touched by consequence.** The remote-host 5433 default is now only reachable for
  loopback/socket DSNs (remote hosts are refused), so the misleading case the critic described
  cannot occur. Kept 5433 for a port-less loopback DSN because 5432 belongs to the phone's Termux
  server.
- **F-5 (note) — confirmed operationally, not code.** The cluster was DOWN at dispatch (no listener
  after earlier sessions). Started with `bash /workspace/multiagent/tools/pg-local.sh run` as a
  persistent workspace background task (task `bg_1`), which is the mode the control script documents
  for exactly this. No shell daemonisation attempted; cluster left running, never stopped.
- **F-6 (note) — untouched** (pagination timestamp collision); not in scope for U2a-FIX.

## Proof outputs

(a) Ambient production URL no longer breaks the gate — Neon variant and the critic's LAN repro:

```
DATABASE_URL='postgres://app:secret@ep-cool-name-12345678.neon.tech:5432/clinic_prod' bash scripts/check.sh
test DB: ambient DATABASE_URL rejected (host not loopback or database not *_test); using the scratch default postgres://clinic@127.0.0.1:5433/clinic_test
test DB: Postgres 127.0.0.1:5433 (127.0.0.1:5433 - accepting connections)
19 passed in 11.73s
DONE: check.sh exit 0                                    → exit 0

DATABASE_URL='postgres://app@10.0.0.5:5432/prod_db' bash scripts/check.sh
test DB: ambient DATABASE_URL rejected (...) using the scratch default postgres://clinic@127.0.0.1:5433/clinic_test
19 passed in 5.93s → exit 0        (critic's repro previously failed the gate while pytest passed)
```

(b) Explicit non-loopback TEST_DATABASE_URL is refused as production (gate side, password redacted):

```
TEST_DATABASE_URL='postgres://app:livepassword@db.prod.internal:5432/prod_db' bash scripts/check.sh
test DB: refusing production database: TEST_DATABASE_URL points at db.prod.internal:5432
         (postgres://app@db.prod.internal:5432/prod_db). Tests only ever run against loopback Postgres
         (127.0.0.1, localhost, ::1) or a unix socket. ...
test DB: DSN RULE REFUSED (tests/dsn_env.py exit 2): refusing production database: ...
test DB: probe skipped (the DSN rule refused before any test could run)
pytest: SKIPPED (the DSN rule refused before any test could run)
NOT DONE: check.sh exit 1                               → exit 1
```

Same refusal straight into pytest (conftest side), Neon host variant, no connection attempted:

```
TEST_DATABASE_URL='postgres://app:secret@ep-cool-name-12345678.neon.tech:5432/clinic_prod' uv run pytest
E   dsn_env.ProductionDatabaseError: refusing production database: TEST_DATABASE_URL points at
    ep-cool-name-12345678.neon.tech:5432 (...)      → exit 4 (usage/INTERNALERROR, tests never ran)
```

(c) Explicit loopback scratch URL on a closed port still reports UNREACHABLE with the run command:

```
TEST_DATABASE_URL='postgres://clinic@127.0.0.1:5499/clinic_test' bash scripts/check.sh
test DB: Postgres UNREACHABLE 127.0.0.1:5499 (pg_isready rc=2: no response; 127.0.0.1:5499 - no response)
Start the shimmed workspace cluster as a persistent background task, then re-run:
  bash /workspace/multiagent/tools/pg-local.sh run
... conftest error: test DB: Postgres UNREACHABLE at 127.0.0.1:5499 ([Errno 111] Connection refused). ...
  bash /workspace/multiagent/tools/pg-local.sh run
NOT DONE: check.sh exit 1                               → exit 1
```

Final back-to-back clean runs: exit 0 / 19 passed in 5.64s, then exit 0 / 19 passed in 7.71s.
Cluster left running on 127.0.0.1:5433 (`PG UP` verified after every proof).

## Gates 1-15 self-certification

1. **Naming clarity — PASS.** `dsn_env`, `resolve_test_dsn`, `parse_pg_target`, `PgTarget`,
   `ProductionDatabaseError`, `is_allowed_host`, `redacted`, `TEST_DSN_DEFAULT`,
   `DEFAULT_UNIX_SOCKET_DIRS`, `FIELD_SEPARATOR`.
2. **No magic numbers — PASS.** Port, role, db, loopback set and suffix are named constants;
   `SOCKET_TIMEOUT_SECONDS` replaces the bare 10; probe timeouts documented.
3. **Arity ≤3 — PASS.** Longest: `parse_pg_target(dsn)` 1, `_production_refusal(target)` 1,
   `resolve_test_dsn(env)` 1, `socket_path(directory)` 1, `region`-style helpers n/a.
4. **Nesting ≤3 — PASS.** Deepest is 3 (for → try/except → with) in `_connect_unix`.
5. **Guard clauses — PASS.** `resolve_test_dsn` and `connect_target` return early; the probe uses
   `if/elif` guards for socket vs TCP.
6. **Composition root — PASS.** DSN policy lives in one module; conftest and check.sh only consume
   it; the socket probe stays in conftest (its reporting concern).
7. **No silent catch — PASS (justified).** Only `OSError` is caught, and only inside reachability
   probes, where the captured reason string is re-raised in the failure message; the unix branch
   reports the last candidate's error rather than swallowing it. Nothing is caught bare.
8. **Zero lint errors — PASS.** `ruff check` "All checks passed!" (S + DTZ selected, tests S101
   ignore unaffected), `ruff format --check` clean. No new noqa; the pre-existing asyncpg F821
   situation is unchanged because `import asyncpg` is retained.
9. **Security checklist — PASS.** Production guard now host-based, not vendor-string based; refused
   DSNs are printed with the password stripped; no credential is read or written; `.env` never read.
10. **No dependency sprawl — PASS.** Zero new dependencies: stdlib only
    (`os`, `socket`, `dataclasses`, `urllib.parse`, `collections.abc`).
11. **DB universality — PASS.** Real Postgres only, scratch cluster 127.0.0.1:5433, no sqlite, no
    alternate stores.
12. **Tests green — PASS.** 19 passed, twice back-to-back, no skips, no assertion edits.
13. **Docs accuracy — PASS.** The false pg_isready comment is corrected; both remediation messages
    name the same command; check.sh's "same precedence as conftest" claim is now literally true.
14. **Build once / pin exactly — PASS.** No dependency changes; `uv.lock` untouched; uv used for all
    Python ops (`uv run ruff`, `uv run pytest`, `uv run python -m dsn_env`).
15. **Checkpoint artefacts — PASS.** This file written to the task directory before reporting.

check.sh exit 0 — 19 passed (twice back-to-back).
