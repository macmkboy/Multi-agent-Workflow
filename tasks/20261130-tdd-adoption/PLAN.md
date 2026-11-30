# PLAN — TDD engineering-practice adoption pilot on /workspace/clinic-booking-py

Run dir: /workspace/multiagent/tasks/20261130-tdd-adoption
Constitution: /workspace/multiagent/knowledge/tdd-constitution.md
Run marker for orchestrator commits: `[run 20261130-tdd-adoption]`
Authority: Code-Quality Gates v4 (15 gates, knowledge/code-quality.md) +
Dependency & Database Policy (stdlib-first, Postgres universal, SQLite
fallback, NO Docker, knowledge/dependency-policy.md). This plan adds the TDD
discipline; it does not replace the gates.

## Ground truth about the pilot project (verified 2026-11-30)

- Layout: api/ (server.py 402 lines + db.py 87 lines + requirements.txt),
  test/e2e.py (254-line stdlib script, NOT pytest), web/ React Router SPA,
  docs/, pyproject.toml + uv.lock, .env (present — agents must NOT read it).
- Dependencies (pyproject): fastapi>=0.163, uvicorn[standard]>=0.40,
  asyncpg>=0.32, httpx>=0.29. Test-only deps claimed by commit b4dbf0d
  ("test-only deps stay in pyproject") are NOT present: no pytest, no ruff,
  no mypy in pyproject or uv.lock. Nothing to run today.
- No ruff/mypy/pytest config anywhere in the project.
- Architecture is NOT layered: all business logic (validation, idempotency,
  rate limiting) sits in router functions in api/server.py; no service layer,
  no pydantic schemas module.
- Existing error style: custom ApiError(status, message) -> JSON
  {"error": msg} via exception handlers. The constitution's error-code style
  (HTTPException detail={"code": "UPPER_SNAKE_CASE"}) is a behavior change
  requiring a decision (see U3).
- DB: asyncpg pool against Neon Postgres; .env holds a live Neon
  DATABASE_URL + API_KEY. The workspace container cannot run Postgres (no
  SysV shm); policy says no Docker. Therefore the fast done-gate must pass
  WITHOUT a live DB: SQLite fallback in test fixtures, Postgres/Neon test
  branch used when reachable.
- e2e.py needs BASE + API_KEY + DATABASE_URL env vars; it mutates live data
  (POST /reset). It is not a substitute for unit/integration tests.

Roles: planner wrote this plan; builders implement; critic runs QA
(including scripts/check.sh) before any push; orchestrator owns all git
commits ([run 20261130-tdd-adoption]) and the pre-push gate.
Minimal units = orchestrator may execute inline. Substantial units = builder
writes code. Every substantial unit's done criteria = the 15-gate checklist
(knowledge/code-quality.md) with N/A gates named, PLUS `bash
scripts/check.sh` exits 0, PLUS TDD done criteria below.

## Units (pilot sequence)

### U0 — Adopt constitution into project  [minimal — orchestrator inline]
- Goal: copy /workspace/multiagent/knowledge/tdd-constitution.md into the
  pilot repo as CONSTITUTION.md (project root); adjust its "Integration
  notes" mypy path to api/ for this project only; leave the knowledge/
  master template unchanged.
- Files: clinic-booking-py/CONSTITUTION.md (new).
- Done criteria: file present; the 15-gate checklist is N/A for this
  unit (documentation only, no code); check.sh not yet present so that
  line is N/A by construction; orchestrator commits with [run marker].
- Blockers: none.

### U1 — Tooling + configs: ruff, mypy, pytest, done-script  [substantial — builder]
- Goal: make `bash scripts/check.sh` runnable and green.
- Files touched:
  - pyproject.toml: add dev-dependencies ruff, mypy, pytest (+ pytest-asyncio
    if async test style needs it); add [tool.ruff] (line-length 100, PEP8
    per gate machine configs), [tool.mypy] (strict-ish on api/),
    [tool.pytest.ini_options] (testpaths = tests, addopts -q -x).
  - scripts/check.sh: copy from constitution §6, mypy target api/ not app/;
    DB backend selection: Neon/Postgres if reachable (pg_isready), else
    TEST_DB_BACKEND=sqlite.
  - .gitignore: add .mutmut/, .pytest_cache/ (release-pass outputs).
  - uv.lock: refreshed by uv.
- Done criteria: ruff clean + formatted on api/ and tests/ (existing code
  fixed in-place, behavior unchanged); mypy configured and passing on api/
  (or baseline documented if strict fails wholesale — gate 8 audit of any
  suppression); `bash scripts/check.sh` exits 0 with the SQLite fallback
  path (container has no live Postgres); dev-deps recorded in pyproject
  (gate 14); no Docker anywhere (dependency policy). Gates: 1 N/A (no test
  authorship yet), 15 N/A (no TypeScript), all others pass or named N/A.
- TDD note: this unit changes no behavior, so no RED step; it IS the
  harness that later units' RED steps depend on.
- Blockers: none hard. Soft: mypy strictness on the existing 400-line
  untyped app may need a staged baseline (keep inside the 30-min budget;
  if mypy output is huge, record baseline file mypy-baseline.txt and
  configure --warn-unused-ignores off, documented as gate-8 audited debt).

### U2 — Convert e2e suite to pytest + TDD boundary tests  [substantial — builder]
- Goal: tests/e2e.py content becomes tests/test_e2e_api.py under pytest with
  httpx ASGITransport + the TestClient fixture; DB fixture selects
  Postgres/Neon test branch if reachable else SQLite (asyncpg adapter or
  raw-SQL layer via the existing db.py, per policy); concurrency tests use
  asyncio.gather.
- Files: tests/test_e2e_api.py (new; e2e.py kept as an optional manual
  live-endpoint script, noted in README), tests/conftest.py (new: app
  fixture, DB backend selection, time-mock via freezegun ONLY if a
  stdlib-free time mock is needed — prefer stdlib monkeypatch; mock only
  external HTTP and time per constitution), api/ files only if fixtures
  require injecting the pool (behavior-neutral wiring).
- Done criteria: every existing e2e check preserved as a test with a single
  responsibility (gate 1); TDD-lite boundary inputs named and tested:
  empty slots list, null/None bodies, single-element slot list, huge slot
  list, unicode email/provider names, concurrent-duplicate bookings on one
  slot (the L3 race); tests pass on SQLite fallback so check.sh is green
  without a live DB (runnable-without-DB rule); no test imports private
  internals; e2e.py script left working for manual live runs.
- Blockers: SQLite vs Postgres SQL dialects — the schema in db.py uses
  Postgres-specific DDL (JSONB, partial unique index, TIMESTAMPTZ). A
  SQLite-compatible schema path is required for the fallback; that is a
  real engineering step inside this unit (db.py gains a
  backend-specific schema selection). If the SQLite path proves to exceed
  30 minutes, split U2 into U2a (pytest port + Postgres branch) and
  U2b (SQLite fallback + dialect parity), chained by Depends: U2a.

### U3 — Introduce service layer + error-code style decision  [substantial — builder, decision-gated]
- Goal: move business rules out of routers into api/services.py per the
  layered contract; routers become HTTP-only.
- Decision required FIRST (orchestrator + user): error payload style.
  Option A (default): keep {"error": msg} and map constitution's
  detail={"code": "UPPER_SNAKE_CASE"} as codes inside the message envelope
  — no client-visible contract break. Option B: switch to
  {"error": {"code": "UPPER_SNAKE_CASE"}} — changes web/ frontend
  parsing (web/app fetch calls expect {error: string}); Option B would add
  a web-side unit and is out of pilot scope unless user approves.
- Files: api/server.py (routers thinned), api/services.py (new),
  tests/test_e2e_api.py (asserts updated through the API only), api/db.py
  (only if pool injection needed).
- Done criteria: RED first — a failing service-level test written before
  services.py exists; no behavior change to API responses (existing tests
  stay green through the refactor); routers contain no business logic
  (gate 1 test named per service function); mock only external HTTP+time;
  check.sh exit 0; gates 1-15 self-certified, gate 15 N/A.
- Blockers: decision A/B must land before builder starts (orchestrator
  records it in the unit spec); rate-limit window logic touches
  time-dependent SQL — keep the 60s window tested via time mock, not
  sleeps.

### U4 — Optional deeper pass: Schemathesis + mutmut (pre-release only)  [substantial — builder, opt-in]
- Goal: scripts/release-check.sh runs Schemathesis against the FastAPI
  OpenAPI contract and mutmut (sampled, api/ only, with a seed/timeout
  budget) as a pre-release verification, separate from the fast gate.
- Files: scripts/release-check.sh (new), pyproject dev-deps
  schemathesis + mutmut (documented exception under dependency policy:
  test-only, recorded in the exception register), .gitignore additions.
- Done criteria: release-check.sh runs and reports; results recorded in
  run checkpoint state or a written waiver; fast gate (check.sh)
  UNCHANGED and still exit 0; dependency-policy exception entry added;
  gates self-certified (gate 14 for new dev-deps).
- Blockers: external network for Schemathesis contract fetch is not needed
  (local app fixture), but pip installs of new dev-deps need a reachable
  PyPI at build time; mutmut runtime can be long — keep it sample-based
  (subset of targets, hard timeout) to fit one 30-min unit.

Dispatch order: U0 -> U1 -> U2 -> U3 -> U4. U0 can run immediately; U1 is
the critical path (everything else's check.sh line depends on it). U4 is
deferred until the orchestrator decides the release-pass is in scope.

## Standing guardrails for all units
- No sub-agent reads .env or secrets (names of env vars only, in specs).
- No sub-agent commits/pushes; orchestrator-only git with [run
  20261130-tdd-adoption]; critic runs QA (check.sh) before any push.
- TDD phase recorded in each unit's checkpoint state (RED/GREEN/REFACTOR/
  DONE per constitution §4 mapping) — the critic verifies phase against the
  actual diff before approving.

## Unit records (added as units closed, 2026-11-30)

- **U2a — real-Postgres API suite.** 19 tests through httpx ASGI transport against the scratch cluster; `pg_isready` probe in the gate naming the backend tested. Critic PASS-with-notes → closed by U2a-FIX (`tests/dsn_env.py` single DSN rule, host-based production refusal, redacted credentials). CRITIC-U2.md, CRITIC-U2-R2.md.
- **U4 — pre-release assurance pass.** `scripts/release-check.sh`: fast gate + Schemathesis contract fuzzing + capped mutation sample, 234 s. Found two genuine defects (500 on NUL in `provider`/`email`; zero documented error responses). Honest FAIL by design. Critic PASS-with-notes; correction recorded: routes declared no error responses at all, not "refs with empty components". CRITIC-U4.md.
- **U5 — defect fixes.** RED-first (12 failures with correct reasons), then 33 green. Boundary control-char guard (`api/textguard.py` + read-site guards incl. `Idempotency-Key`), shared error components (`api/errors.py`) published via a FastAPI subclass, `POST /bookings` corrected to 201. Contract phase turned PASS; mutation 121 mutants / 113 killed. Critic PASS-with-notes (2 warn, 5 note) → U5-FIX. CRITIC-U5.md.
- **Deferred by user decision:** U3 service layer + Option-B `{"error": {"code": ...}}` envelope (must not be smuggled into defect-fix units). **Open decision:** NFC normalisation absent — NFD vs NFC can desync the per-email limiter key from slot lookup (gate 13).
