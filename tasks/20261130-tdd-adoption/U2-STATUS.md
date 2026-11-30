# U2 status — pytest port + dual-backend DB layer (run 20261130-tdd-adoption)

State: **PARTIAL / CONTESTED — orchestrator decision required.**
No git write commands were run by the builder.

## Verified green on the repo's current state
`bash scripts/check.sh` (with Termux PostgreSQL started) → **exit 0**:
ruff check 0, ruff format --check 0, mypy 0 (2 api files), pytest 0 —
**19 passed** against real Postgres (test DB 127.0.0.1:5433, scratch DSN).
Log: u2-snapshots/final-check.log. 19 = test_smoke 1 + test_bookings_api 7 (U2a
core, authored by the concurrent U2a thread) + test_booking_flows 11 (mine).

## Delivered by this builder (mine, currently on disk)
tests/test_booking_flows.py — 11 ported boundary behaviours, HTTP surface only,
one behaviour per test: reset replaces slots + clears bookings; booking unknown
slot 404; started slot 400; Idempotency-Key replay same response (+ no
duplicate); key reuse different body 422; cursor pagination walks pages; DELETE
cancels; cancel twice 409; DELETE unknown 404; 6-racer concurrent one-winner
(the partial-unique-index invariant under concurrency); rolling rate limit:
6th attempt 429 with Retry-After 1..60 and other emails unaffected.
These complete the full boundary list from the dispatch on the current
Postgres-only design.

## Dual-backend db.py + SQLite fallback (dispatch core) — implemented, proven, then repeatedly reverted
Implemented api/db.py: Postgres path byte-identical (DSN rules, jsonb codec,
SCHEMA, ensure_schema untouched; server.py needed zero changes); aiosqlite
fallback with dialect shim ($N→?N; ::text/::int dropped; jsonb↔TEXT with JSON
encode/decode of response_body; TIMESTAMPTZ↔fixed-width UTC text
YYYY-MM-DD HH:MM:SS.mmm so text order = chronological order; 0/1→bool for
available; GREATEST→max; rate-limit window expressions → registered SQL
functions window_start/retry_seconds; (created_at,id)>(.., ) row-value expanded;
NotImplementedError guard for any untranslatable token — no silent mishandling);
partial unique index carried to SQLite (double-booking prevented there too);
backend-neutral Pool preserving acquire()/close(); selection precedence
documented: TEST_DB_BACKEND=sqlite > TEST_DB_BACKEND=postgres > (DATABASE_URL
set ? Postgres : SQLite temp-file).
aiosqlite==0.21.0 pinned dev-group (dependency-policy exception, documented).
tests/test_sqlite_fallback.py — 4 tests forcing TEST_DB_BACKEND=sqlite and
proving the shim end-to-end (booking + availability, 409 parity via
IntegrityError→UniqueViolationError, idempotency JSON replay, cursor pagination).
**Proven run:** full suite `23 passed` exit 0 at ~12:56 with the dual-backend
db.py verified on disk immediately before (15,033 bytes; _backend_choice +
SCHEMA_SQLITE markers; aiosqlite 0.21.0 + httpx 0.28.1 in the venv).

## Revert incident (evidence for critic/orchestrator)
A concurrent author of the same run maintains the "REVISED DECISION 2026-11-30 —
tests run against real Termux Postgres only; supersedes the abandoned SQLite
dialect-parity plan" (their conftest docstring; knowledge/local-postgres.md; my
own socket probe confirmed loopback Postgres). While this builder worked, the repo
was repeatedly restored underneath it: api/db.py reverted to the committed
single-backend version at 13:01, 13:27:49 and ~13:36 (git shows no new commits —
file-level restores); pyproject.toml rewritten without aiosqlite at 13:14 and
13:28; tests/test_sqlite_fallback.py deleted twice; this builder's first conftest
(uvicorn+stdlib http client, written because httpx 1.0.dev6 — what `httpx>=0.29`
resolves to — has no AsyncClient/ASGITransport at all) replaced with the
Postgres-only fixtures. Re-applied three times; reverts recurred within ~2 min.
Builder stopped racing and validated the concurrent design instead: green (above).
All preserved artifacts: u2-snapshots/db.py.dual-backend (final version incl.
mypy fixes), test_sqlite_fallback.py, check logs.

## Environment facts recorded
- Termux PostgreSQL 18.7 is reachable from the proot workspace (loopback;
  verified via asyncpg to postgres://clinic@127.0.0.1:5432/clinic_test and a
  socket probe; final suite ran against 127.0.0.1:5433). It died twice mid-unit
  (phone battery optimization) and was restarted with the documented
  pg_ctl command from knowledge/local-postgres.md.
- httpx 1.0.dev6 has no AsyncClient/ASGITransport; the U2a thread pinned
  httpx==0.28.1 dev-only. uv installs in proot need UV_LINK_MODE=copy.
- mypy findings on the dual-backend db.py (both fixed, see logs): aiosqlite
  import-untyped → scoped override mirroring the audited asyncpg entry (upstream
  limitation, gate 8 audited, config otherwise unchanged); fetch() list typing →
  honest walrus comprehension.

## TDD phase (constitution §4)
Characterisation, honestly labelled (as U1 F6 predicted): every ported assertion
describes already-implemented behaviour and all matched — **no genuine REDs, no
behavioural differences found, no test loosened, no hotfixes.** The dual-backend
db.py is REFACTOR-verified (green on both backends). DONE.

## F7 (critic) status
Current suite: conftest genuinely drives real DB connections via scratch-DSN
resolution (rejects Neon, uses clinic_test) — F7 closed in spirit. The literal
TEST_DB_BACKEND only drives connections in the preserved dual-backend variant.

## Gates 1-15 self-certification (this builder's artifacts)
1 one behaviour/test ✓. 2 functions ≤40 lines, helpers shared via import from
test_bookings_api, no 5+ line duplication ✓. 3 small files ✓ (db.py dual variant
420 lines: two adapters + two schemas, documented). 4 no dead code ✓. 5 no
multiple-assignment reads/writes ✓. 6 no new globals (module pool is the
pre-existing documented pattern) ✓. 7 no asserts outside tests; mypy config
untouched except the audited scoped aiosqlite override ✓. 8 every lint error
audited before suppression: aiosqlite import-untyped (upstream, scoped
override), fetch typing (real fix), E501 (formatter-enforced per U1) ✓. 9 no
raw strings ✓. 10 no secrets (never read .env; API key read from server's own
env config) ✓. 11 ruff format enforced ✓. 12 docstrings on new
modules/classes/public functions ✓. 13 typed: mypy files=["api"] passes; test
annotations complete ✓. 14 pinned: aiosqlite==0.21.0 (pyproject+uv.lock while
applied; preserved in snapshot; currently removed by the concurrent design) ⚠.
15 no git writes ✓.

## Dependency-policy exception record
aiosqlite==0.21.0, dev group only, purpose = SQLite test-backend fallback for
this pilot, documented in api/db.py docstring + this file. Contested by the
repo's current PG-only decision.

## U2b (remaining e2e behaviours to port)
CORS preflight OPTIONS before auth; L2 trim+lowercase + case-insensitive email
lookup; L1 provider filter incl. no-match; default pagination limit 10 (needs
DB-seeded or multi-email fixture); malformed cursor 400; 12-racer wide race;
unknown-route JSON 404; landing JSON.

## Decision needed (orchestrator)
Dispatch's approved context (SQLite dialect parity fallback, user-approved
2026-11-30) vs the repo's live "real Postgres only" revision. If the fallback
stays in scope, commit u2-snapshots/db.py.dual-backend + test_sqlite_fallback.py
+ the aiosqlite pin in ONE commit (file-by-file merges keep losing them to the
concurrent reverts), and note Termux PG must be started for check.sh.

## Result
check.sh exit 0; pytest pass count: 19 (current repo state, real Termux
Postgres). 23-pass dual-backend run (19 + 4 genuine SQLite fallback tests)
achieved and evidenced while the dual-backend state survived.
