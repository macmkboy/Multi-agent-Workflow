# PLAN — Replicate the proven TDD-adoption template from clinic-booking-py onto EquityScout

Run dir: `/workspace/multiagent/tasks/20261201-equityscout-tdd-replication`
Run marker for orchestrator commits: `[run 20261201-equityscout-tdd-replication]`
Authority: Code-Quality Gates v4 (`knowledge/code-quality.md`, AUTHORITATIVE for EquityScout) +
Dependency & Database Policy (`knowledge/dependency-policy.md`: stdlib-first, Postgres universal,
SQLite fallback, NO Docker; exception register already carries `schemathesis==4.34.4` and
`mutmut==3.9.0` dev-only). This plan ADDS the TDD discipline (constitution + a single
definition-of-done + DSN guard + release pass) on top of EquityScout's existing Gates-v4 and
Critic/ledger conventions. It NEVER replaces them.

Roles: planner wrote this plan; builders implement; the critic runs QA (including
`scripts/check.sh`) before any push; the orchestrator owns every git commit (with the
`[run 20261201-equityscout-tdd-replication]` marker, one commit per task-group) and the pre-push
gate. Sub-agents are used for every substantial unit; only truly minimal units (U0, U6) may run
inline. Per standing directive: a sub-agent that reports "succeeded" with an empty result is a
timeout/cut-off — confirm the on-disk state against the task spec before reinjecting with a narrow
prompt; never redispatch; never poll.

## Ground truth about EquityScout (verified 2026-11-30)

- Layout: `core/`, `data/`, `backend/` — each is its own `uv` project (own `pyproject.toml`,
  `uv.lock`, `.venv`); `backend` pulls `equityscout-core` + `equityscout-data` as editable path
  deps. `frontend/` is a Vite React SPA (TypeScript, vitest + `npm run qa`). `migrations_pg/`
  mirrors `core/migrations` (30 numbered DDL pairs; `001_init.sql` … `030_phase3_ingest.sql`).
  No root-level `pyproject.toml` — it is a multi-project monorepo.
- Test suites: `core/tests` (14 test modules), `data/tests` (82), `backend/tests` (28 incl.
  `test_jwt_auth.py`, `test_operator_auth.py`, `test_anonymous_access.py`,
  `test_postgres_rate_limit.py`). Full green baselines per the ledger: core 307/4skip, backend
  488/2skip (501 at last deps-bump), data 1270. CI (`.github/workflows/pr-checks.yml`) runs each
  suite per-project with `uv sync --locked` + `uv run pytest`, plus a repo-wide
  `uvx ruff@0.17.2 check/format` over `core data backend` and a frontend `npm run qa`.
- CI already provisions a scratch Postgres with zero-skips assertion:
  `.github/workflows/wave1-postgres.yml` — `apt-get install postgresql` on the runner (no Docker,
  no hosted service), creates role `scratch` + db `equityscout_wave1_test` on 127.0.0.1:5432,
  sets `EQUITYSCOUT_TEST_DATABASE_URL` + `EQUITYSCOUT_TEST_DATABASE_DISPOSABLE=1`, and asserts the
  live-Postgres tests never skip. This is the CI analog of the local scratch cluster; the DSN
  guard must coexist with it, not fight it.
- DB layer: `core/src/equityscout_core/db.py` is dual-dialect SQLite (WAL) / Postgres (psycopg 3).
  Dialect selection is by prefix: a `Settings.database_url` (env `EQUITYSCOUT_DATABASE_URL` /
  config) string starting `postgres://`/`postgresql://` selects Postgres (Neon), else a SQLite
  file path. Migrations apply per-dialect via `migrations/` vs `migrations_pg/`.
- Production database is **Neon** Postgres (the deployment target is Render/OCI + Neon, per
  `.env.example` B4 note: "in production ALWAYS set EQUITYSCOUT_DB_PATH to an absolute path";
  `routes_neon.py` exists in backend). A live Neon DSN can therefore be present in the ambient
  environment — the test gate must be able to refuse it.
- Auth: a single central dependency `auth.require_token` enforces a **fail-closed** bearer gate
  on every router; open paths are `auth.OPEN_PATHS` = {`/v1/health`} (+ operator allowlist).
  Hybrid gate (run 20261103-jwt-hybrid) admits EITHER the machine token
  (`EQUITYSCOUT_API_TOKEN`) OR a verified RS256 JWT (JWKS fetcher via `httpx`, per-owner
  identity ledger in `auth_users`). Per-owner tenancy is expressed via owner columns
  (migration `022_owner_columns.sql`) and per-owner rate windows (`api_rate_windows`). This is
  exactly the "JWT auth + per-owner tenancy" shape the task calls out — the Schemathesis pass
  must be designed around it, not guessed.
- Lint/type: `ruff.toml` is repo-wide (line-length 100, `select` includes `S` bandit,
  per-file `S101` for tests, and individually-justified `S608` noqas). **No mypy config exists in
  any of core/data/backend** — so the pilot's mypy step degrades to SKIPPED (as the pilot
  template already allows) until a config unit adds it.
- Prior device memory limit: a prior EquityScout pytest run was **OOM-killed**. `data/tests`
  alone is 82 modules / ~1270 tests and is the memory-heavy suite; `data` pulls
  pandas/pdfplumber/beautifulsoup4. Unit budgets must therefore be scoped and memory-capped.
- Device DB recipe: on-demand scratch cluster via `/workspace/multiagent/tools/pg-local.sh`
  (SysV IPC shim, port **5433**, role `clinic`, db `clinic_test` — see
  `knowledge/local-postgres.md`); `pg_isready` is installed; a detached start does not survive a
  shell, so it must run as a persistent background task. NO Docker; the cluster is started/stopped
  by the orchestrator, never kept alive.

## What to copy VERBATIM vs what must be ADAPTED

Copy VERBATIM (the proven engine, with the two pilot deltas noted):
- `scripts/check.sh` — the 4-step aggregator (ruff check, ruff format --check, mypy, pytest) with
  the `set -uo pipefail` no-`-e` aggregate, the `pg_isready` 0/1/2/3 retry semantics, and the
  UNIT-SEPARATOR (0x1f) DSN-field read. The 0x1f read and the "empty-field IFS" pitfall are
  VERBATIM load-bearing details — do not "clean them up".
- `tests/dsn_env.py` — the single DSN rule shared by conftest and the check.sh probe (critic
  finding F-1: one module, one precedence, both callers so they cannot drift). Port it so its
  `TEST_DSN_DEFAULT` points at the EquityScout scratch target and its loopback-only refusal is
  kept.
- The release-pass **structure** of `scripts/release-check.sh` (3 phases: fast gate → Schemathesis
  contract fuzz → sampled mutmut; per-phase wall-clock budgets; incomplete=FAIL; survivor list to
  `.release-work/`; operator-only `--baseline` route).
- The Constitution's authority-order and RED/GREEN/REFACTOR discipline, verbatim.

ADAPT (with reasons — these are the four named adaptation points):
1. **Constitution is additive, never replacing.** EquityScout already enforces Gates v4 through
   its Critic + `UNIT_LEDGER` (run marker + "disk is truth" + per-unit 15-gate self-certification).
   The new `CONSTITUTION.md` sits at repo root, states the same authority order
   (Gates v4 > dependency policy > this constitution), and adds ONLY the TDD loop + the
   single-definition-of-done line. It must not redefine done, must not override ledger conventions,
   and must reference the existing ledger as the unit-of-record.
2. **DSN guard for Neon/production.** Production is Neon (network Postgres), unlike the pilot
   which had "no supported deployment against a network Postgres." So the `dsn_env.py` port keeps
   the loopback-or-socket rule (Gate 9: the production test is "loopback or unix socket", not the
   string "neon.tech") but its scratch default becomes `EQUITYSCOUT_TEST_DATABASE_URL`-shaped
   loopback (127.0.0.1:5433 / a disposable `equityscout_test` db), and it must:
   - accept `TEST_DATABASE_URL`/`EQUITYSCOUT_TEST_DATABASE_URL` only when host is loopback/socket
     AND names a `*_test` db;
   - **explicitly refuse** an ambient `DATABASE_URL`/`EQUITYSCOUT_DATABASE_URL` that points at
     Neon (any non-loopback host) with a redacted, production-refusal message (a refused DSN may
     carry a live password);
   - **remain workable** for CI (wave1-postgres.yml injects a loopback scratch `postgresql://
     scratch:…@127.0.0.1:5432/equityscout_wave1_test` — that is loopback, so it passes) and for
     the local scratch cluster (127.0.0.1:5433 loopback — passes).
   The guard's refusal + probe must be the SINGLE source of truth for both `conftest` and
   `check.sh` (the pilot's F-1 lesson) so a live Neon URL can never silently retarget the suite.
3. **Device memory limits are real (prior pytest OOM).** State per-unit budgets: scoped pytest
   runs (run one project's suite, not all three at once; run `data/tests` with a memory cap or
   `--dist`/single-process on the phone, split by module group if OOM recurs), `pytest -x`
   fail-fast, `pytest -p no:cacheprovider` where helpful, and a hard wall-clock cap per
   test-run so a single suite cannot hang the orchestrator. The release pass keeps
   `--max-children 3` and the 420s mutation cap from the pilot; Schemathesis uses
   `--max-time` per fuzz phase and a small examples→coverage→fuzzing budget. The `data` suite
   (pandas) is the first candidate for scoping; `backend` (488 tests) is the second.
4. **NO Docker, on-demand scratch cluster only.** The local cluster is started/stopped by the
   orchestrator via `pg-local.sh run` as a persistent background task and `pg-local.sh stop` at
   unit end — never kept alive. CI already does its own runner-side Postgres (no Docker). The
   `check.sh` done-gate must still pass when the cluster is down (SQLite fallback path or
   "start the cluster" guidance, exactly as the pilot's `pg_isready` branch does), so a down
   cluster is a documented precondition, not a silent failure.

Also ADAPT mechanically: check.sh `cd`s to repo root and targets the multi-project layout
(`ruff check core data backend`; `pytest` run per-project via `uv run` in each of core/data/
backend, or a single `uv run` from backend which transitively resolves the editable core/data —
choose per-project for isolation and the smallest memory footprint); mypy target is
`backend/src` (+ core/data when a config unit adds mypy), not the pilot's `api/`.

## Unit-by-unit sequence

Each substantial unit's done criteria = the **15-gate checklist** (Gates 1–15, N/A gates named)
**PLUS** `bash scripts/check.sh` exits 0 (the check.sh exit-0 line, added by this run), **PLUS**
the unit's TDD phase recorded (RED/GREEN/REFACTOR/DONE). Every unit commits per task-group with
the `[run 20261201-equityscout-tdd-replication]` marker and a **critic-before-push**: the critic
runs `scripts/check.sh` and tags findings by gate number, and only after a critic PASS does the
orchestrator commit + push. Never let a fix unit run in the same checkout a critic is reviewing —
use an isolated worktree for repair units (pilot lesson, CHECKPOINTS U5).

### U0 — Adopt CONSTITUTION.md into the repo  [minimal — orchestrator inline]
- Goal: copy `knowledge/tdd-constitution.md` to `equityscout/CONSTITUTION.md`; add the two
  EquityScout-specific adaptation notes (additive-not-replacing; Neon/loopback DSN guard; OOM
  budgets; on-demand scratch cluster); leave the knowledge/ master template unchanged.
- Files: `equityscout/CONSTITUTION.md` (new). No code.
- Done criteria: file present and states the authority order; 15-gate checklist N/A
  (documentation only); the check.sh exit-0 line is N/A by construction (check.sh not yet
  present); orchestrator commits `[run 20261201-equityscout-tdd-replication]`.
- Role: orchestrator inline (minimal). Blockers: none. Risk: LOW.

### U1 — Introduce scripts/check.sh as the single definition of done  [substantial — builder]
- Goal: make `bash scripts/check.sh` the one done-gate, mapped onto EquityScout's three existing
  suites + repo-wide ruff. This is the critical path; every later unit's done line depends on it.
- Files: `scripts/check.sh` (new, copied + multi-project adapted: `ruff check core data
  backend`, per-project `uv run pytest` with `-q -x`); `core`/`data`/`backend`
  `pyproject.toml` dev-deps if missing (ruff/pytest already present; add mypy config only in
  U3, else mypy step stays SKIPPED); `.gitignore` (add `.release-work/`, `.pytest_cache/`,
  `.schemathesis/`); `uv.lock` refreshed. The DSN probe step is a **stub that prints a note**
  until U2 lands `dsn_env.py` (so check.sh is green without the guard).
- Done criteria: `bash scripts/check.sh` exits 0 against the green baselines (core 307/4skip,
  backend 488/2skip, data 1270) with the mypy step SKIPPED (no `[tool.mypy]` yet) — recorded in
  the unit notes; dev-deps pinned (Gate 14); no Docker (dependency policy); Gates 1,2,3,7 pass,
  15 N/A (no new TS), others N/A or named. Budget: run each suite in its own project venv,
  fail-fast, wall-clock cap per suite.
- Role: builder. Blockers: OOM on `data` suite — if OOM recurs, scope to module groups (record
  in notes). Risk: MED (OOM + multi-project venv resolution).

### U2 — Port the DSN guard  [substantial — builder]
- Goal: add `tests/dsn_env.py` (single DSN rule, the EquityScout-adapted version from above) and
  wire it into `backend/tests/conftest.py` (and the core/data conftests that touch the DB) and
  into the `check.sh` pg_isready probe, so the ambient Neon URL is refused and the gate only ever
  runs against loopback scratch.
- Files: `tests/dsn_env.py` (new, repo-root shared module or `core`/`backend`-local per import
  path — pick the path that all three suites can import; if backend-only, note that core/data DB
  fixtures already use their own scratch DSN and are lower-risk), `backend/tests/conftest.py`
  (import dsn_env for the Postgres-branch selection), `scripts/check.sh` (replace the U1 stub
  probe with the 0x1f-field read of `dsn_env.probe_fields()`).
- TDD: RED first — a `test_dsn_guard.py` that asserts a Neon-shaped non-loopback DSN is refused
  (loopback `equityscout_test` accepted; ambient `DATABASE_URL` with a neon host ignored with a
  note; refused DSN is redacted). GREEN = guard module; verify check.sh now reports the resolved
  loopback target and SKIPS pytest only on a refused DSN.
- Done criteria: `check.sh` exit 0 with the loopback scratch target; a live Neon DSN in the
  environment is refused (reproduce + record); CI path (loopback wave1 scratch) still passes;
  Gates 9 (security: the refusal test) + 14 named; check.sh exit-0 line holds.
- Role: builder. Blockers: which suites must import the guard (backend for sure; core/data only
  if their fixtures use a live DSN). Risk: MED.

### U3 — Add a typed-core config so the mypy step runs (optional, gate 8 audited)  [substantial — builder]
- Goal: give `backend` (and optionally core/data) a `[tool.mypy]` so check.sh step 3 stops being
  SKIPPED and type-checks the typed core, degrading to an audited baseline if strict fails.
- Files: `backend/pyproject.toml` (`[tool.mypy]`, `disallow_untyped_defs=false` w/ TODO as in the
  pilot U1, `ignore_missing_imports` for psycopg/psycopg-pool audited under Gate 8); mypy dev-dep.
- Done criteria: mypy step in check.sh passes (or a documented, Gate-8-audited baseline file);
  check.sh exit 0; Gates 8 + 14. Budget: keep mypy scoped to `backend/src` to bound runtime.
- Role: builder. Blockers: hard type errors in existing backend code may force a baseline; keep
  inside the unit's wall-clock cap. Risk: LOW-MED.

### U4 — Introduce scripts/release-check.sh (Schemathesis + sampled mutmut, pre-release only)  [substantial — builder, opt-in]
- Goal: a 3-phase pre-release pass, run by the orchestrator only, never by the builder as part of
  the fast gate. Phase 1 re-runs `check.sh` unchanged; Phase 2 = Schemathesis OpenAPI fuzzing
  against the real ASGI app over a scratch socket backed by the scratch Postgres; Phase 3 =
  sample-based mutmut of pure functions, capped for a phone.
- **Auth handling (designed, not guessed):** the app's gate is fail-closed bearer/JWT. Design the
  Schemathesis pass to (a) serve a **test machine token** as the default security scheme for the
  fuzz target (analog of the pilot's `X-API-Key: scratch value`), (b) keep the two
  securitySchemes (machine token + RS256 JWT) documented on every path, (c) let Schemathesis
  supply the Bearer header via a `header`/auth config, and (d) **exclude** the state-destroying or
  tenancy-scoped write surfaces the way the pilot excluded `POST /reset`: exclude any
  operator/admin mutation path and the per-owner rate-window writes that would poison scratch
  state, via `--exclude-operation-id`; keep the JWT path out of fuzzing (JWKS fetch = external
  network, and per-owner tenancy means fuzzed owner claims are not reproducible) — the machine
  token is the fuzzer's credential. Record which operation-ids are excluded in the phase summary.
- **Fuzzing budget:** examples → coverage → fuzzing with `--max-time` per phase and a small
  examples cap; the contract is served by `app.openapi()` (byte-stable export already exists in
  `export_openapi.py`), so no external spec fetch is needed.
- **Mutation sampling capped for a phone:** `source_paths=[backend/src/equityscout_api/<chosen
  pure modules>]` (pick the pure, DB-free helper modules — e.g. normalizers/limiters — NOT the
  async handlers, which need a Postgres-backed runner and a budget a phone lacks); `--max-children
  3`, 420s cap, incomplete=FAIL, survivor list to `.release-work/`. Use the posixsem LD_PRELOAD
  shim (mutmut 3.9 needs CPython multiprocessing; this proot container has no `/dev/shm`),
  reporting BLOCKED with evidence if the shim is missing.
- Files: `scripts/release-check.sh` (new), `scripts/release-samples/*` (never-collected mutation
  sample harness), `backend/pyproject.toml` dev-pins `schemathesis==4.34.4` + `mutmut==3.9.0`
  (Gate 14 exact pins, runtime lock unchanged, dev-only, no Docker), `.gitignore` `.release-work/`.
- Done criteria: the pass runs and reports a verdict; if it finds real defects it is **FAIL by
  design** (the gate is green only where the code is clean) — a follow-up fix unit owns the
  defects (in an isolated worktree); `check.sh` is UNCHANGED and still exits 0; dependency-policy
  exception register already carries the two pins; Gates 8 + 9 + 14 named.
- Role: builder. Blockers: Schemathesis auth wiring against the two securitySchemes + per-owner
  tenancy (the hard design point); mutmut needs the posixsem shim; the app must bind to
  127.0.0.1 on a scratch port against scratch Postgres. Risk: MED-HIGH (auth design + phone
  memory).

### U5 — (Contingent) defect-fix units the release pass surfaces  [substantial — builder, isolated worktree]
- Goal: when U4's contract/fuzz pass returns FAIL by design, open one fix unit per real defect
  (RED first, regression tests), in an **isolated worktree** so the U4 critic keeps a stable
  checkout. This mirrors the pilot U5 (NUL/500 + empty OpenAPI error docs). No scope until U4
  runs; the critic confirms scope before the builder starts.
- Done criteria: defects reproduced, fixed TDD, `check.sh` exit 0, re-run of the failing release
  phase passes; Gates 1–15 self-certified. Role: builder in worktree. Blockers: none hard.
  Risk: MED.

### U6 — (Optional) CI wiring: a release-check job mirroring wave1-postgres.yml  [minimal]
- Goal: (only if the orchestrator wants it in CI) add a GitHub job that provisions the same
  runner-side scratch Postgres as `wave1-postgres.yml` and runs `scripts/release-check.sh` on a
  schedule, so the pre-release pass is not phone-only. Keep it on-demand (schedule / dispatch),
  not per-PR (minutes budget). Files: `.github/workflows/release-check.yml` (new). Done
  criteria: job provisions loopback scratch, the DSN guard accepts it (loopback), the pass runs
  and reports; no Docker. Role: orchestrator inline. Blockers: runner wall-clock. Risk: LOW.

Dispatch order: U0 → U1 → U2 → (U3) → U4 → (U5) → (U6). U1 is the critical path; U2 makes the
gate production-safe; U4 is the high-value assurance pass and is opt-in until the orchestrator
decides it is in scope.

## What the pilot proved we must not repeat (from CHECKPOINTS.md)
- **A detached postmaster does not survive a shell.** `pg-local.sh ensure` / plain `pg_ctl start`
  launches a postmaster that dies when the invoking shell ends. Anything that must stay up across
  tool calls runs `pg-local.sh run` as a **persistent background task**; `ensure` is only for
  one-shot work inside a single invocation. Start it for the unit, `stop` it at unit end (no
  keepalive).
- **Empty-field bash IFS collapsing.** The 0x1f-unit-separated DSN field read must use
  `IFS=$'\x1f' read -r …` — a run of whitespace IFS, or an empty socket-directory field, swallows
  the note that follows it. Keep that read VERBATIM from the pilot; do not "simplify" it.
- **Sub-agents repeatedly returned empty results despite "succeeded".** The pilot's U1 builder
  (empty → partial → cut-off), U2 (empty → 2 productive reinjects → TIMED_OUT at the 1200s cap
  *after* all items landed), the planner (first attempt empty), and the U4 critic (failed twice
  on empty before the report landed) all show this. **Mandatory:** on every "succeeded"-but-empty
  result, confirm the on-disk state against the task spec first, then reinject with a NARROW
  prompt; never redispatch; never poll. A narrow reinjection recovers; a fresh dispatch repeats
  the failure.
- **Never let a fix unit run in the same checkout a critic is reviewing.** The pilot U5 ran in
  an isolated worktree (`/workspace/.worktrees/clinic-booking-u5`) so the U4 critic kept a stable
  checkout. Same rule here: repair units (U5) get their own worktree; the critic reviews a
  commit that is not concurrently mutating.
- **A down cluster masquerades as a gate failure.** The pilot's earlier gate failures were
  consistent with the scratch cluster being down; only unverifiable from the artifact alone.
  Keep the "start the cluster then re-run" guidance in check.sh so a down cluster is a stated
  precondition, not a silent red.

## Do-not-do boundaries (this plan; planner only)
- No source, test, or workflow edits by the planner — plan only, no implementation.
- No git write commands (no commit, no push, no branch) by the planner.
- No secrets printed: `.env`, any Neon DSN, `EQUITYSCOUT_API_TOKEN`, Gmail app-password, or
  provider keys are referenced by variable name only and redacted in any example.
- No keepalive processes: the scratch cluster is on-demand start/stop; no watchdog loop, no
  persistent daemon the planner starts and leaves running.

## Summary
Five required units (U0–U4) with two contingent/optional (U5 defect fixes, U6 CI wiring): six
total. The three highest-value units: **U2 (port the DSN guard)** — it is what makes the gate
production-safe against the live Neon URL, the single thing that protects real data; **U4
(release-check: Schemathesis + sampled mutmut)** — the assurance pass that finds HTTP-contract
and test-suite defects no unit test catches; and **U1 (check.sh as the single definition of
done)** — the critical path every other unit's done line hangs on. The single biggest risk:
**device memory** — a prior EquityScout pytest run was OOM-killed, and the `data` suite is
the memory-heavy one, so every scoped run, the 420s/3-children mutation cap, and the Schemathesis
per-phase budgets must be honored or the phone will kill the pass; the second risk (close
behind) is the Schemathesis auth design against the two securitySchemes + per-owner tenancy,
which must be designed, not guessed.
