# CRITIC-U2 — Adversarial review of unit U2a

- Run: `20261130-tdd-adoption`
- Repo: `/workspace/clinic-booking-py`
- Commit under review: `2ac71d2` — *test(tdd): U2a real-Postgres API suite (19 tests), pg_isready done-gate probe*
- Reviewer role: critic (independent execution, claims not trusted)
- Reviewed against: `CONSTITUTION.md` (§1 TDD rules, §6 done-gate), `PLAN.md` U2, `CRITIC-U1.md` F7, Gates v4 (`/workspace/multiagent/knowledge/code-quality.md`), `knowledge/dependency-policy.md`

---

## 0. Verdict summary

**PASS-with-notes.** U2a is green. `bash scripts/check.sh` exits 0 with 19 real-Postgres tests, twice in a row, the connection is genuinely driven by `api/db.py` over asyncpg, there is no sqlite residue, no skip path, no placeholder, and no weakened assertion. Three warnings are recorded (probe/conftest DSN divergence, a Neon-only production guard, one stale comment); none is a correctness or security blocker for this unit.

---

## 1. Executed evidence (not claims)

### 1.1 Environment precondition encountered first

The first two `check.sh` invocations failed, and the failure was genuine, not a test defect:

```
== 4/4 pytest ... ==
test DB: Postgres UNREACHABLE 127.0.0.1:5433 (pg_isready rc=2: no response; ...)
Start the shimmed workspace cluster, then re-run:
  bash /workspace/multiagent/tools/pg-local.sh run
...
E  RuntimeError: test DB: Postgres UNREACHABLE at 127.0.0.1:5433 ([Errno 111] Connection refused).
...
pytest: 1
NOT DONE: check.sh exit 1
EXIT1=1
```

That is the failure path working as designed (see §5). Root cause: no postmaster was alive. `pg-local.sh status` was also observed to print `PG UP 127.0.0.1:5433` in one call and `PG DOWN` in the next while `ss`/`ps` showed no listener — the detached postmaster started by `start_detached` does not survive the parent shell in this sandbox. A **persistent** path-A run fixed it:

```
bash /workspace/multiagent/tools/pg-local.sh run   # background task bg_1
PG UP 127.0.0.1:5433
```

This is an environment/orchestration fact, not a repo defect, but it means "the cluster is up" cannot be inferred from a previous `ensure` in a different shell.

### 1.2 Done-gate, run 1 and run 2 (clean)

```
ruff check: 0        (All checks passed!)
ruff format --check: 0  (117 files already formatted)
mypy: 0              (Success: no issues found in 2 source files)
test DB: Postgres 127.0.0.1:5433 (127.0.0.1:5433 - accepting connections)
...................                                                      [100%]
19 passed in 5.67s
pytest: 0
DONE: check.sh exit 0
EXIT1=0

--- immediate second run ---
test DB: Postgres 127.0.0.1:5433 (127.0.0.1:5433 - accepting connections)
19 passed in 6.91s
EXIT2=0
```

Backend is named as Postgres in the gate's own output and is real (`psql` reaches `PostgreSQL 18.7`; `select version()` verified in §2). No SQLite, no degraded path.

### 1.3 Test roster

19 passes, twice, byte-identical counts. Composition matches the claimed list: auth 401 ×2, malformed JSON 400, invalid slot payload 400, reset+book 201 (slot then reflected as unavailable in `GET /slots`), double booking 409, reset replaces slots and clears bookings, booking unknown slot 404, booking started slot 400, idempotency replay identical, idempotency key with different body 422, cursor pagination walks pages, DELETE cancels, cancel twice 409, delete unknown 404, concurrent single winner, rate limit 429 with `Retry-After`, plus the U1 smoke test.

---

## 2. Backend is genuinely Postgres, and F7 is closed

`api/db.py` imports `asyncpg` only; it opens a real pool (`asyncpg.create_pool(..., min_size=1, max_size=5, setup=_setup_conn)`) against `DATABASE_URL`, which `tests/conftest.py` rewrites to the scratch DSN before any import of `server`. There is no fallback driver, no in-memory stub, and no conditional path.

`conftest.postgres_reachable` is a session-scoped **autouse** fixture doing a stdlib `socket.create_connection` to the parsed DSN and raising `RuntimeError` with the exact remediation command. Because it is autouse and session-scoped, an unreachable database fails the session, not silently skips. That is exactly the F7 requirement: the backend drives connections for real, and the absence of a backend is a loud failure.

Residue check (`*.py`, `*.toml`, `*.sh`, excluding `.venv`, `node_modules`, `.corrupt-venv`):

```
./tests/conftest.py:4   ...abandoned SQLite dialect-parity plan)...
./tests/conftest.py:9   There is no sqlite dependency and no skip...
count=2
```

Both hits are prose saying sqlite is absent. No `aiosqlite`, no `sqlite3` import, no sqlite dependency in `pyproject.toml` or `uv.lock`. The abandoned dialect-parity plan is fully displaced, as the conftest header claims.

---

## 3. Test quality: private internals, placeholders, weakened assertions

Read in full: `tests/conftest.py`, `tests/test_bookings_api.py`, `tests/test_booking_flows.py`.

- **No private-internal assertions.** Every test goes through `httpx.AsyncClient` over `ASGITransport(app=server.app)` — status code plus JSON body. Nothing touches `db._pool`, SQL, or ORM objects. The only internals touched are in fixtures (`server.API_KEY`, `db.get_pool()`), which is the subject under test's configuration surface, not its behaviour.
- **No placeholders.** `grep -rnE "skip|xfail|TODO|FIXME|placeholder" tests/` returns exactly one line, the conftest docstring sentence "There is no sqlite dependency and no skip path". Zero `pytest.mark.skip`, zero `xfail`, zero empty-bodied tests.
- **Assertions are tight, and several are exactly-once assertions rather than "not all":**
  - `codes.count(201) == 1` **and** `codes.count(409) == 5` — not `>= 1`.
  - `assert replay.json() == first.json()` — whole-body equality, not a status check.
  - `assert [slot["available"] for slot in listed.json()["slots"]] == [False]` — exact list.
  - `assert seen == booked_ids` — page union equals the booked set, so a duplicated or dropped row fails.
  - `assert response.json() == {"error": "..."}` — exact error contract, so a generic 400 cannot pass.
  - Rate limit: 5×201 then 429 with `retry-after` parsed, range-checked `1 <= n <= 60`, and a *different* email still gets 201 — proving the limiter keys on identity, not globally.
- **Honest phase labelling.** The docstring states this is characterisation ("lock existing behaviour") because U1 finding F6 established `api/server.py` already implements it. That is disclosed rather than dressed up as RED-first TDD, which is the honest reading of CONSTITUTION §1 for a backfill unit.

No assertion was loosened anywhere in the diff.

---

## 4. Isolation and determinism

- `clean_tables` (autouse via `api_client`) runs `TRUNCATE bookings, idempotency_keys, rate_limit_attempts, slots RESTART IDENTITY CASCADE` through the app's own pool before **every** test. That covers sequence drift and the rate limiter's persisted attempts — the two classic sources of order dependence here.
- Two full consecutive `check.sh` runs: identical 19/19, no ordering surprise.
- **Concurrency test is a real race:** `asyncio.gather` of six concurrent `POST /bookings` on one slot through the real ASGI app and the real asyncpg pool (`max_size=5`, so one request genuinely queues), asserting exactly one 201 and exactly five 409. Repeated in isolation five times:

```
.  [100%]   x5   (5/5 passed, no flake)
```

Across seven total executions (2 full suite + 5 targeted) there was zero flake. The single-winner guarantee comes from the database, not from test-side serialisation, so the determinism is structural.

---

## 5. `check.sh` probe: parsing, exit semantics, failure path

Parsing (`${TEST_DATABASE_URL:-${DATABASE_URL:-default}}`, then strip scheme, userinfo, `/db`, `?query`, split `host:port`) is correct for the DSN shapes in use, and `pg_isready` exit semantics are handled properly: 0 accepting, 1 rejecting, 2 no response, anything else unknown; only 0 passes, code 2 gets one 10 s retry for a cold fork, and no code downgrades the gate.

Failure path proven **without touching the live cluster**, by pointing at a closed port:

```
TEST_DATABASE_URL=postgres://clinic@127.0.0.1:5499/clinic_test bash scripts/check.sh
test DB: Postgres UNREACHABLE 127.0.0.1:5499 (pg_isready rc=2: no response; ...)
  bash /workspace/multiagent/tools/pg-local.sh run
RuntimeError: test DB: Postgres UNREACHABLE at 127.0.0.1:5499 ([Errno 111] Connection refused)...
EXIT=1
```

So both layers fail loudly and independently, and the remediation command is echoed by both. Good.

---

## 6. Findings

**F-1 — Warn — the probe's DSN precedence is not the conftest's, despite the comment claiming it is.**
`scripts/check.sh` says "the same precedence as tests/conftest.py", but the bash version is a bare `${TEST_DATABASE_URL:-${DATABASE_URL:-default}}` with no loopback check and no `_test` suffix check. Proof:

```
DATABASE_URL=postgres://app@10.0.0.5:5432/prod_db bash scripts/check.sh
→ probe: UNREACHABLE 10.0.0.5:5432  (gate exit 1)
→ pytest: 19 passed  (conftest correctly ignored the ambient production URL and used 127.0.0.1:5433)
```

Two different DSN resolutions inside one gate. The divergence is conservative (it fails loudly, never blesses a dead DB), so no false-green, but it is a real correctness gap in the comment and a false failure in practice. Fix: have the probe ask the same code — `uv run python -c "import conftest; print(conftest.TEST_DSN)"` — instead of re-parsing in bash.

**F-2 — Warn — production guard matches the string `neon.tech` only.**
`_reject_production_dsn` raises only when `"neon.tech" in host`. A non-Neon production host supplied explicitly is not refused as production:

```
TEST_DATABASE_URL=postgres://app@db.prod.internal:5432/prod_db
→ falls through to a connect attempt and dies as "UNREACHABLE" (DNS/refused), not as "refusing production host"
```

The U2A-STATUS wording "rejects production/Neon URLs" overstates what the code does. Practically contained — the probe fails first and the suite cannot reach the host — but the guard should be "any non-loopback host is refused unless it is the workspace scratch DSN", or the claim should be narrowed to Neon. Gate 9.

**F-3 — Warn — stale comment in `conftest.postgres_reachable`.**
It asserts "pg_isready does not exist in this workspace". It does (`/usr/bin/pg_isready`, version 18.x, used by `check.sh` in the very same gate). The stdlib socket probe is fine and arguably stricter, but its stated justification is false, which is exactly the kind of drift Gate 13 penalises. Also: `check.sh` tells the operator to run `pg-local.sh run` while conftest says `pg-local.sh ensure` + `status` — two remediation paths for one failure; pick one canonical one.

**F-4 — Note — default port for a remote host is 5433.**
`[ "$port" = "$hostport" ] && port=5433` applies the workspace port to any host lacking an explicit port; a Neon URL therefore probed `:5433` in my test. Harmless (it fails loudly) but the default should be 5432 when the host is not loopback.

**F-5 — Note — environment, not code: the detached cluster does not survive.** `pg-local.sh ensure`/`start_detached` left no listener across shells here; only a persistent `run` gave green runs. Orchestrator/CI docs should require the persistent background task before `check.sh`, and should not trust a prior `ensure`.

**F-6 — Note — pagination fixture collision.** `future_slot` computes one hour for all three slots, so `p1..p3` share identical `start`/`end`. Pagination stability then depends entirely on the API's cursor tiebreaking by id. It passes consistently, but that tiebreak is load-bearing and unasserted; a dedicated test with equal timestamps would pin it.

**Dependency question (httpx):** pinned exactly as claimed.

```
[dependency-groups]
dev = [ "httpx==0.28.1", "mypy==2.4.1", "pytest==9.2.0", "pytest-asyncio==1.5.0", "ruff==0.17.6" ]
uv.lock: { name = "httpx", specifier = "==0.28.1" }
[project].dependencies = fastapi, uvicorn[standard], asyncpg   ← httpx removed from runtime
```

`grep "import httpx|from httpx" api/*.py server.py` → no match. `web/package.json` has no httpx entry (it is a JS SPA). The runtime removal is safe: only `tests/` imports httpx, and Starlette's `TestClient` (which imports httpx) is never used — the suite uses `ASGITransport` directly. The stated rationale for the pin (0.29 resolving to `1.0.dev`, lacking `AsyncClient`/`ASGITransport`) is consistent with the constraint and is documented in `pyproject.toml` beside the pin. Gate 14 satisfied.

---

## 7. Gates v4 line (1–15)

| Gate | Result | Evidence |
|---|---|---|
| 1 single responsibility | PASS | one behaviour per test; fixtures split clean/pool/client/headers |
| 2 naming & consistency | PASS | uniform `test_<behaviour>_<expected>` naming, consistent helpers |
| 3 no dead code / placeholders | PASS | zero skip/xfail/TODO in `tests/` |
| 4 I/O error handling | PASS | unreachable DB raises with remediation; malformed JSON asserted as 400 |
| 5 security smells (S) | PASS (note F-4) | no secrets, no hardcoded prod hosts in tests; scratch key is a literal by design |
| 6 typing | PASS | mypy 0 on `api/`; test modules annotated |
| 7 formatting authority | PASS | `ruff format --check`: 117 files |
| 8 suppression audit | PASS, no new blind suppression | `E501` ignored (formatter authority, documented inline); `S101` scoped to `tests/**` only; mypy baseline documented as debt with `TODO(U3)`. All three are narrow and argued, none blanket. |
| 9 security checklists | PASS-with-note (F-2) | production-DB guard exists; Neon-only match is the gap |
| 10 test isolation | PASS | `TRUNCATE ... RESTART IDENTITY CASCADE` per test; two identical full runs |
| 11 determinism | PASS | concurrency test 5/5 plus 2 full-suite runs, zero flake |
| 12 no mocks of the subject | PASS | real app, real asyncpg, real Postgres 18.7 |
| 13 docs accuracy | WARN (F-1, F-3) | two comments assert properties the code does not have |
| 14 dependency hygiene | PASS | exact dev pins, recorded in `uv.lock`, runtime deps unchanged, no httpx in app |
| 15 verification | PASS | `check.sh` exit 0 twice, 19 passed, Postgres named |

---

## 8. Closing verdict

**PASS-with-notes — U2a may be considered green.** `bash scripts/check.sh` exits 0 with 19 passing tests on real workspace PostgreSQL 18.7 at `postgres://clinic@127.0.0.1:5433/clinic_test`, reproduced twice back-to-back, with the Postgres backend named by the gate itself and with `api/db.py` driving genuine asyncpg connections — closing CRITIC-U1 F7. There is no sqlite or aiosqlite residue anywhere in source, no skip or xfail path, no placeholder, no assertion on private internals, and no loosened assertion; isolation is a per-test `TRUNCATE ... RESTART IDENTITY CASCADE`, and the concurrency test is a real six-way `asyncio.gather` race asserting exactly one 201 and five 409s, which passed 5/5 in isolation and in both full runs. The `httpx==0.28.1` pin is a dev-group item recorded in `uv.lock`; the app and the web SPA do not import it, so its removal from runtime dependencies is safe. Findings, all non-blocking: (F-1, warn) `check.sh`'s probe re-parses DSNs with a different precedence than `conftest.resolve_test_dsn` while claiming parity, proved by an ambient non-loopback `DATABASE_URL` failing the gate while the suite still passed 19; (F-2, warn) the production guard matches only `neon.tech`, so a non-Neon production host given as an explicit `TEST_DATABASE_URL` is not refused as production, only reported unreachable; (F-3, warn) the conftest comment claiming `pg_isready` is absent is false, and the two failure messages offer different remediation commands; (F-4..F-6, notes) the probe defaults remote hosts to port 5433, the detached cluster does not survive a shell, and pagination slots share identical timestamps so the cursor tiebreak is load-bearing but unasserted. No blocker; U2a is done and U2b may proceed.