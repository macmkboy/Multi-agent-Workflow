# U2a — API boundary tests on real Postgres (run 20261130-tdd-adoption)

Project: /workspace/clinic-booking-py
HEAD under work: 013eb5d (no builder git writes; `needs commit: api/db.py is back to
HEAD content = clean, pyproject.toml, uv.lock, scripts/check.sh, tests/conftest.py,
tests/test_bookings_api.py`)

## Backend decision implemented (supersedes the abandoned SQLite dialect-parity plan)
REAL Postgres only. Test backend = the workspace-local PostgreSQL 18.7 cluster
(knowledge/local-postgres.md **path A**: SysV LD_PRELOAD shim, `runuser -u pgtest`,
data dir /tmp/pgdata, **port 5433**). Port 5432 is the phone's Termux server and is
NOT used by this suite (it was verified dead at 13:24Z: connection refused).
api/db.py carries its single unchanged asyncpg backend; `aiosqlite` exists nowhere
(api/db.py 0, pyproject.toml 0, uv.lock 0, venv uninstalled).

Backend precedence, conftest (mirrored by scripts/check.sh):
1. `TEST_DATABASE_URL` — explicit scratch DSN, used verbatim
2. `DATABASE_URL` — accepted only if loopback host AND database name ends `_test`
3. `TEST_DSN_DEFAULT` = `postgres://clinic@127.0.0.1:5433/clinic_test`
The winner is written back into `DATABASE_URL`, which is the variable api/db.py
actually reads (`_dsn()`, verified by reading the file). Any `neon.tech` host is
rejected outright by `_reject_production_dsn` — a test run can never touch prod.
API key precedence: conftest sets `API_KEY=u2a-scratch-key` (setdefault) before the
app module is imported, and the `headers` fixture sends `server.API_KEY`, so tests
use the key the app is really configured with rather than a hardcoded string.

## Files produced
- `tests/conftest.py` (147 lines): DSN resolution + prod rejection, env assignment,
  session autouse `postgres_reachable` (stdlib socket probe; on failure raises with
  the exact path-A start command — never a skip), session-scoped `db_pool` opening
  and closing the app's own asyncpg pool once per session, function-scoped
  `clean_tables` (`TRUNCATE bookings, idempotency_keys, rate_limit_attempts, slots
  RESTART IDENTITY CASCADE` through the app pool), `api_client` = httpx.AsyncClient
  over httpx.ASGITransport on `server.app` (ASGITransport does not run lifespan,
  hence the explicit session pool), `headers` fixture.
- `tests/test_bookings_api.py` (134 lines, 7 tests, one behaviour each, HTTP surface
  only): missing API key → 401 `{"error": "unauthorized"}`; wrong API key → 401 same
  envelope; malformed JSON body → 400 `{"error": "invalid JSON body"}`; /reset slot
  payload missing `end` → 400 `{"error": "each slot needs id, provider, start and
  end"}`; reset+book → 201 with booking body (id, slot_id, name, email,
  status=confirmed, created_at Z-suffixed) and `GET /slots` then reporting
  `available: false`; booking an already-booked slot → 409
  `{"error": "slot already booked"}`; unknown booking id → 404
  `{"error": "booking not found"}`.
- `scripts/check.sh`: the pg_isready probe (that binary does not exist in this
  workspace, which is what made the old script lie) is replaced by
  `uv run --no-sync python -c` with stdlib `socket` + `urlparse`, host/port parsed
  from TEST_DATABASE_URL → DATABASE_URL → `postgres://clinic@127.0.0.1:5433/clinic_test`.
  Prints `test DB: Postgres <host>:<port>` or `test DB: Postgres UNREACHABLE <host>:<port>
  (<errno>)` and fails the gate (status=1) printing the exact path-A start command.
  All SQLite-fallback wording and the `export TEST_DB_BACKEND=sqlite` line are gone.
- `pyproject.toml` / `uv.lock`: `aiosqlite` removed. `httpx` moved from
  `[project].dependencies` to `[dependency-groups].dev` pinned `httpx==0.28.1` —
  `httpx>=0.29` resolves to 1.0.dev6, which exposes no `AsyncClient` and no ASGI
  transport, and api/ never imported httpx. Runtime deps are now fastapi, uvicorn,
  asyncpg only.
- `api/db.py`: restored byte-for-byte from `git show HEAD:api/db.py` (87 lines, no
  sqlite/dual-backend wording).

## Gate run (verbatim, 13:32Z, real Postgres)
```
== 1/4 ruff check (PEP8, line-length 100) ==      ruff check: 0
== 2/4 ruff format --check ==  117 files formatted  ruff format --check: 0
== 3/4 mypy on api/ ==          2 source files, no issues   mypy: 0
== 4/4 pytest ==  test DB: Postgres 127.0.0.1:5433   19 passed   pytest: 0
DONE: check.sh exit 0        EXIT=0
```
Extra evidence: `mypy tests/conftest.py tests/test_bookings_api.py
tests/test_booking_flows.py` → no issues (beyond the config's api/ target); the
whole suite re-run twice → 19 passed each time (TRUNCATE isolation holds);
negative path `TEST_DATABASE_URL=...@127.0.0.1:5599` → probe prints
`test DB: Postgres UNREACHABLE 127.0.0.1:5599`, echoes the path-A start command,
conftest raises RuntimeError with the same text, gate exits 1 (no silent skip).

## Genuine RED findings
None from the application: every ported assertion passed on the first real run, and
the implemented statuses (401 unauthorized, 400 invalid JSON body, 400 slot-field
message, 201, 409 slot already booked, 404 booking not found) match what
test/e2e.py asserted. No test was loosened, skipped, or weakened. The only failure
in the whole unit was my own fixture error (`db.Pool.execute()` against the
dual-backend file) — a builder mistake, fixed by using the pool's `acquire()`.

## CONCURRENT-WRITER CONFLICT (orchestrator action needed)
While U2a was being built, another process repeatedly re-wrote the abandoned
SQLite plan into this same tree: `api/db.py` was re-created as the 386-line
dual-backend file at ~12:54Z, again at ~13:01Z and again at 13:25Z;
`aiosqlite` was re-added to pyproject/uv.lock twice; `tests/test_e2e_api.py`
(12:49Z) and `tests/test_sqlite_fallback.py` (13:10Z, recreated 13:20Z) appeared.
Each time I restored db.py from HEAD and re-ran `uv remove aiosqlite`. Final state
at 13:32Z is the corrected one. I deleted `tests/test_e2e_api.py` and
`tests/test_sqlite_fallback.py` (both assert a SQLite fallback that no longer
exists in db.py and contradict the user's override). If the abandoned dispatch is
still alive, it will fight this tree — stop it before committing.

## Not authored by U2a but now in the suite
`tests/test_booking_flows.py` (221 lines, 11 tests, written 13:07-13:15Z by the
concurrent process) appeared during this run. It asserts implemented behaviours
through the HTTP surface on the Postgres fixtures and PASSES, so it was kept
(ruff import order fixed only). It covers: reset replacement, unknown slot 404,
started slot 400, idempotency replay, idempotency key/body clash 422, cursor
pagination, DELETE cancellation, cancel-twice 409, delete-unknown 404, the
concurrent one-winner race, rate-limit 429 + Retry-After. Consequence: unit U2b
now only needs the CORS preflight behaviour from test/e2e.py (plus critic review
of these characterisation tests).

## Gates 1-15 self-certification
1. Single responsibility — PASS: each fixture does one thing (probe / pool /
   truncate / client / headers); each test asserts one behaviour.
2. Flat logic — PASS: guard clauses and early raises in `_reject_production_dsn`,
   `resolve_test_dsn`, `postgres_reachable`; no nesting beyond 2 levels.
3. Arity ≤3 — PASS: max is `reset_slots(client, headers, *slots)`.
4. Error handling at I/O boundaries — PASS: socket connect and TRUNCATE failures
   surface as explicit RuntimeError; no bare except, no swallowed error.
5. No hard-coded config / no duplication — PASS with note: the scratch DSN default
   appears once in conftest (suite truth) and once as the probe fallback in
   check.sh, documented as mirroring conftest; no duplicated code blocks.
6. Testability/DIP — PASS: DSN, API key and app are injected through env +
   fixtures; nothing constructs the DB client inside test logic.
7. Style authority — PASS: ruff format clean (117 files), line-length 100.
8. Zero-day audit — PASS: only pre-existing audited ignores remain; my code added
   no suppression. `S101` allowance is the repo's existing tests/** per-file rule.
9. (critic lane) — N/A here; note the suite refuses production Neon hosts.
10. Git provenance — PASS: no git writes by builder (show/status/diff/log only);
    db.py restored from HEAD content. needs commit: pyproject.toml, uv.lock,
    scripts/check.sh, tests/conftest.py, tests/test_bookings_api.py.
11. Caching — N/A: no cache introduced.
12. Idempotency — PASS for the harness: `TRUNCATE ... RESTART IDENTITY` makes every
    test and every re-run independent (verified by two identical 19-passed runs).
13. Unicode/strings — N/A: no user-string comparison added.
14. Versioning — PASS: dev deps exact-pinned (`httpx==0.28.1` etc.) resolved in
    uv.lock; no runtime behaviour change (httpx was never imported by api/).
15. TS compiler — N/A: no TypeScript in this unit.

## Re-verification 13:35-13:37Z (after a fourth clobber)
`api/db.py` had been re-written back to the 387-line dual-backend file (10
aiosqlite references) at ~13:34Z while this unit was closing; `pyproject.toml`
had `aiosqlite==0.21.0` back in the dev group plus an `aiosqlite.*` mypy
override, and `tests/test_sqlite_fallback.py` had reappeared (13:34Z, 4983 B).
Redone at 13:35Z: `git show HEAD:api/db.py > api/db.py` (87 lines, docstring
"an asyncpg pool against Neon Postgres", 0 aiosqlite), `uv remove aiosqlite
--group dev --no-cache --link-mode=copy`, stale dev-group comments and the
aiosqlite mypy override deleted (back to HEAD's asyncpg-only override),
test_sqlite_fallback.py deleted. Disk now: aiosqlite count 0 in api/db.py,
pyproject.toml and uv.lock; tests/ = conftest.py, test_booking_flows.py,
test_bookings_api.py, test_smoke.py.

Port truth (live probes 13:24Z and 13:35Z): 127.0.0.1:5432 (phone Termux server)
refuses connections; 127.0.0.1:5433 (workspace-local cluster, path A) answers
`asyncpg.connect(user=clinic, database=clinic_test)`. So conftest and check.sh
default to 5433 - defaulting to 5432 would make the gate fail against a server
that is not running. Both scripts still honour TEST_DATABASE_URL/DATABASE_URL
overrides, so a Termux server on 5432 can be used by exporting
`TEST_DATABASE_URL=postgres://clinic@127.0.0.1:5432/clinic_test`.

Green gate, verbatim 13:37:34Z: ruff check 0; ruff format --check 0 (117 files);
mypy 0 (api/, 2 files); `test DB: Postgres 127.0.0.1:5433`; 19 passed; DONE exit 0.

## Result
DELIVERED. check.sh exit 0 against real Postgres
(test DB: Postgres 127.0.0.1:5433): ruff check 0, ruff format --check 0 (117 files),
mypy 0 (api/ 2 files; tests/ also clean when checked directly), pytest 19 passed
(7 in tests/test_bookings_api.py, 11 in tests/test_booking_flows.py, 1 smoke).
api/db.py = HEAD single-backend content (87 lines, aiosqlite count 0 in
db.py/pyproject.toml/uv.lock). No test loosened, skipped or weakened. Negative path
verified: unreachable Postgres prints the exact start command and exits 1.
check.sh exit 0; pytest pass count: 19.

## Final cleanup 13:42-13:45Z
- `tests/test_sqlite_fallback.py` deleted (it was absent as a source file; its
  stale bytecode `tests/__pycache__/test_sqlite_fallback...pyc` was removed with
  the directory so pytest can never collect a phantom). tests/ now holds exactly
  conftest.py, test_booking_flows.py (KEPT - idempotency replay + key clash,
  cursor pagination, DELETE cancellation, cancel-twice 409, delete-unknown 404,
  unknown slot 404, started slot 400, one-winner race, rate limit 429 +
  Retry-After), test_bookings_api.py, test_smoke.py.
- DSN standard is the workspace-local shim cluster: conftest `TEST_DSN_DEFAULT =
  postgres://clinic@127.0.0.1:5433/clinic_test`, `_host_port` port fallback 5433,
  docstring names knowledge/local-postgres.md path A and calls Termux 5432 the
  alternative; check.sh probe fallback and port default are 5433. Precedence
  TEST_DATABASE_URL > DATABASE_URL (loopback + `*_test` only) > default unchanged.
- Scan `grep -rn "sqlite|TEST_DB_BACKEND" tests/ api/ scripts/` returns only the
  three decision-explaining comments (conftest 4 and 9, check.sh 33); no code
  path, no TEST_DB_BACKEND anywhere. test/e2e.py left alone. Only other "sqlite"
  match in the tree is web/node_modules/@types/node/sqlite.d.ts (SPA dependency,
  excluded from ruff).
- Green gate verbatim 13:45:08Z: ruff check 0 -> ruff format --check 0 (117
  files) -> mypy 0 (api/, 2 files) -> `test DB: Postgres 127.0.0.1:5433` ->
  `19 passed in 14.21s` -> `DONE: check.sh exit 0`, exit 0.
- Behaviour evidence gathered while porting (precise, not assumed): no API key +
  malformed body -> 401 `{"error":"unauthorized"}` because the auth middleware
  answers before body parsing, so 401 beats 400 in precedence; booking missing
  name/email -> 400 `{"error":"slot_id, name and email are required"}`;
  idempotency replay mirrors the stored status + body, while reusing the same key
  with a different body -> 422 `{"error":"Idempotency-Key was already used with a
  different body"}` (api/server.py:244); double booking -> 409
  `{"error":"slot already booked"}` with exactly one 201 winner in the 12-way
  race; 6th booking attempt for one email inside a rolling minute -> 429 with a
  Retry-After header. No assertion had to be softened.
Final cleanup 13:54-13:57Z (permanent local cluster confirmed):
`bash /workspace/multiagent/tools/pg-local.sh status` -> `PG UP 127.0.0.1:5433`,
`... dsn` -> `postgres://clinic@127.0.0.1:5433/clinic_test`. conftest
`TEST_DSN_DEFAULT` and `_host_port` fallback and the check.sh probe fallback are
all 5433; the only remaining "5432" strings (one per file) are the comments saying
Termux owns 5432 and this suite never uses it. Failure wording now names the
control script instead of the hand-built postgres line (durable data dir is
/workspace/.local/pgdata, not /tmp): `bash /workspace/multiagent/tools/pg-local.sh
ensure` + `status`. tests/ contains exactly conftest.py, test_booking_flows.py,
test_bookings_api.py, test_smoke.py - no sqlite fallback test. Note the knowledge
file now says pg_isready IS installed in the workspace; the probe deliberately
stays a stdlib socket connect so the gate has no binary dependency.
Negative path re-verified 13:56Z with `TEST_DATABASE_URL=...@127.0.0.1:5599`:
`test DB: Postgres UNREACHABLE 127.0.0.1:5599 (Connection refused)` + the
pg-local.sh lines + conftest RuntimeError at setup + exit 1.
Extra gate evidence: `mypy tests/conftest.py tests/test_bookings_api.py
tests/test_booking_flows.py` -> no issues (3 files); `ruff check tests/` -> clean.
Green gate verbatim 13:57:00Z: ruff check 0 -> ruff format --check 0 (117 files)
-> mypy 0 (api/, 2 files) -> `test DB: Postgres 127.0.0.1:5433` ->
`19 passed in 9.39s` -> `DONE: check.sh exit 0`.
Final backend precedence: TEST_DATABASE_URL (verbatim) > DATABASE_URL (accepted
only if loopback host and database named `*_test`) > TEST_DSN_DEFAULT
`postgres://clinic@127.0.0.1:5433/clinic_test`; winner written back into
DATABASE_URL (what api/db.py's `_dsn()` reads); any neon.tech host rejected before
a pool is created; api/db.py stays the single asyncpg backend.
## Probe rewrite 14:01-14:15Z (pg_isready is installed after all)
`/usr/bin/pg_isready` -> `../share/postgresql-common/pg_wrapper`, reports
`pg_isready (PostgreSQL) 18.7 (Ubuntu ... )`, so the check.sh probe now uses
`pg_isready -h <host> -p <port> -d <db> [-U <user>] -t 10` with host/port/user/db
parsed from TEST_DATABASE_URL > DATABASE_URL > 127.0.0.1:5433 / clinic /
clinic_test. On success it prints `test DB: Postgres <host>:<port>
(127.0.0.1:5433 - accepting connections)`; otherwise
`test DB: Postgres UNREACHABLE <host>:<port> (...)` plus
`bash /workspace/multiagent/tools/pg-local.sh ensure`, status=1. No SQLite wording
remains anywhere in the script (grep -ic sqlite scripts/check.sh = 0). A single
retry with -t 10 is tolerance for a cluster still starting; it is not a mask.

FINDING (mine, found by the gate lying about a live cluster): the first version of
the parser left the database path attached to the host:port field
(`hostport=127.0.0.1:5433/clinic_test` -> `-p 5433/clinic_test`), so three
consecutive gate runs printed `test DB: Postgres UNREACHABLE 127.0.0.1:5433/
clinic_test (no response)` while `pg_isready -h 127.0.0.1 -p 5433 ... -t 10` from
the shell returned "accepting connections" and the 19 tests passed. Root cause:
no `%%/*` strip before the host:port split. Fixed with
`hostport=${hostport%%/*}`; parse now verified across four DSN shapes -
postgres://clinic@127.0.0.1:5433/clinic_test -> host=127.0.0.1 port=5433
user=clinic db=clinic_test; postgresql://user:pw@localhost:5433/db_test ->
user=user (password stripped); postgres://127.0.0.1/mydb -> port defaults 5433,
no -U flag; ...?sslmode=disable -> query string stripped. This is the same bug
class the critic's F3 was probing for, so it is recorded rather than smoothed over.

Tests unchanged: tests/ = conftest.py, test_booking_flows.py,
test_bookings_api.py, test_smoke.py (no test_sqlite_fallback.py; grep for
TEST_DB_BACKEND in tests/ api/ scripts/ returns nothing). conftest keeps 5433 as
TEST_DSN_DEFAULT and port fallback, keeps neon.tech rejection, and its loud
failure now prints the pg-local.sh ensure/status lines (conftest socket timeout
raised from 5s to 10s for the same starting-cluster tolerance).

Final gate (14:15:30Z): ruff check 0 -> ruff format --check 0 (117 files) ->
mypy 0 (api/, 2 files) -> `test DB: Postgres 127.0.0.1:5433 (accepting
connections)` -> `19 passed in 5.40s` -> DONE, exit 0. Three earlier consecutive
runs (14:10:52Z) were also exit 0 with 19 passed. Negative path re-verified at
14:12Z with TEST_DATABASE_URL on port 5599: UNREACHABLE label + ensure line +
conftest RuntimeError at session setup + gate exit 1.
Final DSN precedence: TEST_DATABASE_URL (verbatim) > DATABASE_URL (only loopback
host and a `*_test` database) > postgres://clinic@127.0.0.1:5433/clinic_test,
written back into DATABASE_URL for api/db.py's `_dsn()`; neon.tech rejected.
## Probe rewrite on the real toolchain 14:22-14:27Z
Environment confirmed: `pg_isready` exists (/usr/bin/pg_isready -> pg_wrapper,
"pg_isready (PostgreSQL) 18.7"), scratch cluster is the workspace-local shimmed
18.7 (`pg-local.sh status` -> `PG UP 127.0.0.1:5433`). scripts/check.sh now probes
with `pg_isready -h <host> -p <port> -d <db> [-U <user>] -t 10`, host/port/user/db
parsed from TEST_DATABASE_URL > DATABASE_URL > 127.0.0.1:5433 / clinic /
clinic_test, and maps pg_isready's codes explicitly: 0 accepting -> pass; 1
rejecting, 2 no response, 3 unknown -> `test DB: Postgres UNREACHABLE
<host>:<port> (pg_isready rc=N: <reason>)` + `bash /workspace/multiagent/tools/
pg-local.sh run` + status=1. Only rc=2 is retried once (a cluster still forking
its first backend); rc=1 and rc=3 fail immediately, so a refusing server is never
papered over.
Verified negative path 14:27Z with TEST_DATABASE_URL on port 5599:
`test DB: Postgres UNREACHABLE 127.0.0.1:5599 (pg_isready rc=2: no response; ...)`
+ the `run` line + conftest RuntimeError at session setup + gate exit 1.
tests/ = conftest.py, test_booking_flows.py, test_bookings_api.py, test_smoke.py;
grep -in "sqlite|TEST_DB_BACKEND" over the two test modules and conftest returns
only conftest's docstring sentences stating there is no sqlite dependency - no
code path references the removed fallback.
Final gate verbatim 14:27:08Z: ruff check 0 -> ruff format --check 0 (117 files)
-> mypy 0 (api/, 2 files) -> `test DB: Postgres 127.0.0.1:5433 (127.0.0.1:5433 -
accepting connections)` -> `19 passed in 7.55s` -> `DONE: check.sh exit 0`.
Final gate line: check.sh exit 0; pytest pass count: 19.
