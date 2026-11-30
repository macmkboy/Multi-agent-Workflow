# U5 status - fix the two defects U4's release check found (U4-1, U4-2)

Run: 20261130-tdd-adoption | Unit: U5 (defect fix: input boundary + OpenAPI contract)
Builder: sub-agent (builder profile). Worktree `/workspace/.worktrees/clinic-booking-u5`, branch `u5-defect-fix`.
No git write commands were run by this unit; the orchestrator commits with `[run 20261130-tdd-adoption]`.
Phase (constitution §4): GREEN -> DONE. `bash scripts/check.sh` exits 0.

## 1. Scope

1. **U4-1 (gate 13, string contract).** A NUL byte in a string input reaches asyncpg as a bind
   parameter: `GET /slots?provider=%00` raises `CharacterNotInRepertoireError`, which the app's
   catch-all handler turns into a genuine 500. `POST /bookings` was reachable the same way because
   `EMAIL_RE` (`[^\s@]+`) admits NUL, so email, name and slot_id reached the INSERT untouched.
   Required fix: reject NUL and the rest of the ASCII control range at the input boundary with 400
   in the app's existing `{"error": "<message>"}` envelope. The Option-B `{"error": {"code": ...}}`
   envelope refactor was explicitly out of scope and was not smuggled in.
2. **U4-2 (gate 14, contract discipline).** The generated OpenAPI documented 200 plus FastAPI's
   automatic 422 and nothing else: `components.responses` did not exist, so every legitimate 4xx
   the app returns read as an undocumented status code (Schemathesis ST103). Required fix: define
   the error responses once in a small module with the real envelope schema and attach them to the
   routes so the emitted document is valid and resolved. Documentation only.
3. Found during this unit's re-verification and fixed in the same discipline (constitution §7):
   `POST /bookings` documented `200`, which it never answers, and omitted `201`, which it does.

## 2. RED evidence (tests first, run against the unfixed app)

`uv run pytest tests/test_control_chars.py tests/test_openapi_error_contract.py --maxfail=20`
-> **12 failed, 2 passed**. Every failure is an assertion on status or body; no ImportError, no
fixture error, no collection error.

```
FAILED test_slots_rejects_nul_in_provider_with_400        AssertionError: 500 {"error": "internal server error"}  assert 500 == 400
FAILED test_list_bookings_rejects_nul_in_email_with_400   AssertionError: 500 {"error": "internal server error"}  assert 500 == 400
FAILED test_get_booking_rejects_nul_in_id_with_400        AssertionError: 500 {"error": "internal server error"}  assert 500 == 400
FAILED test_booking_rejects_nul_in_email_with_400         AssertionError: 500 {"error": "internal server error"}  assert 500 == 400
FAILED test_booking_rejects_nul_in_name_with_400          AssertionError: 500 {"error": "internal server error"}  assert 500 == 400
FAILED test_booking_rejects_nul_in_slot_id_with_400       AssertionError: 500 {"error": "internal server error"}  assert 500 == 400
FAILED test_reset_rejects_nul_in_provider_with_400        AssertionError: 500 {"error": "internal server error"}  assert 500 == 400
FAILED test_slots_rejects_other_control_char_in_provider_with_400
      wrong status today: 200 - Postgres stores 0x01, so a slot list filters on junk; 400 is owed.
      Independently confirmed pre-fix by probe: GET /slots?provider=Dr Ade<0x01> -> 200 {"slots":[]}
FAILED test_error_responses_are_defined_once_in_components
      AssertionError: components.responses is missing entirely: dict_keys(['schemas'])
FAILED test_every_operation_documents_the_errors_it_returns
      AssertionError: POST /reset does not document ['400', '401']: ['200']
FAILED test_documented_error_responses_use_the_real_envelope
      AssertionError: POST /reset 400 has no response object
FAILED test_fastapis_validation_envelope_is_not_documented
      AssertionError: FastAPI's validation model is still published: ['HTTPValidationError', 'ValidationError']

2 passed: test_legitimate_non_ascii_values_still_book (the guard must not be a blanket rejection)
          test_every_component_is_used_and_every_reference_resolves (invariant that already held)
```

Harness note for the critic: through `httpx.ASGITransport` an unhandled app exception re-raises
instead of yielding a status (Starlette's `ServerErrorMiddleware` sends the 500, then re-raises for
the server to log). `tests/test_control_chars.py` therefore has a documented helper that records an
app crash as the 500 uvicorn sends, so the assertion owns the verdict. That equivalence was proved
live against a real uvicorn process (§4) - the same surface as U4's curl reproducer.

Second micro-cycle (the 201/200 finding), after tightening the contract test to "documents exactly
the statuses it returns":

```
FAILED test_every_operation_documents_exactly_the_statuses_it_returns
      AssertionError: POST /bookings documents ['200','400','401','404','409','422','429']:
                      missing ['201'], never returned ['200']
1 failed, 4 passed   -> then Green with the route fix below.
```

## 3. Fix shape

- **`api/textguard.py` (new)** - pure, HTTP-agnostic detector: `CONTROL_CHARS_RE` over C0
  (0x00-0x1F) plus DEL, `CONTROL_CHARS_REASON` (the one shared message), and
  `control_char_in(value) -> str | None`. The offending character is never echoed into a response.
- **`api/server.py` (modified)** - boundary guards at every point a request string is read:
  `reject_control(value, field)` raises the app's `ApiError(400, "<field> must not contain control
  characters")`; `clean_body_str(value, field)` = the existing `clean_str` shape plus the same
  refusal. Applied to `GET /slots?provider`, `GET /bookings?email`, the path `booking_id` (GET and
  DELETE), body `slot_id`/`name`/`email`, the `Idempotency-Key` header, and reset's slot `id` and
  `provider` - all before the idempotency and rate-limit lookups, so a rejected booking never
  touches a bind parameter. `ApiError` and `clean_str` deliberately stayed in `api/server.py`
  (see §6).
- **`api/errors.py` (new)** - `ENVELOPE_SCHEMA` ({"error": string}) defined once; six shared
  response components: BadRequest, Unauthorized, NotFound, Conflict, UnprocessableEntity,
  TooManyRequests (the 429 carries the real `Retry-After` header schema);
  `RESPONSE_COMPONENT_BY_CODE` + `error_responses(*codes)`, which raises for a code with no
  component so a dangling reference cannot be created; and `BookingAPI.openapi()`, a FastAPI
  subclass that publishes those components under `components/responses`, drops FastAPI's automatic
  422 -> HTTPValidationError entry (this app answers validation errors as 400 in its own envelope),
  and drops schema definitions nothing in the document references. Cached in `app.openapi_schema`
  exactly like FastAPI's own implementation. Documentation only.
- **Route contract in `api/server.py`** - `responses=error_responses(...)` on all six API routes:
  POST /reset 400/401; GET /slots 400/401; POST /bookings 400/401/404/409/422/429; GET /bookings
  400/401; GET /bookings/{id} 400/401/404; DELETE /bookings/{id} 400/401/404/409. Plus
  `status_code=201` on POST /bookings - documentation only, because every return in that handler is
  an explicit `JSONResponse` (201 for a booking, 400/404/409/429 through the branches, the stored
  status on a replay).
- Documented set now equals the answered set, asserted per operation: `GET /` 200; POST /reset
  200/400/401; GET /slots 200/400/401; POST /bookings 201/400/401/404/409/422/429; GET /bookings
  200/400/401; GET /bookings/{id} 200/400/401/404; DELETE /bookings/{id} 200/400/401/404/409.
- New tests: `tests/test_control_chars.py` (9 HTTP-surface tests - NUL in provider, 0x01 in
  provider, NUL in list email, NUL in path booking id, NUL in booking email/name/slot_id, NUL in
  reset provider, and the anti-over-rejection case where `Kölle Adé` books with 201) and
  `tests/test_openapi_error_contract.py` (5 tests - components defined once; exact status set per
  operation; every documented error resolves to a component whose schema is the real envelope;
  FastAPI's `{"detail": [...]}` envelope published nowhere; every reference resolves and no
  component is dead). No existing assertion in the repo suite was modified.

## 4. Verification personally run

| Check | Result |
|---|---|
| `bash scripts/check.sh` (final run last) | exit 0 - ruff check 0, ruff format --check 0 (16 files), mypy 0 (4 source files), **pytest 33 passed** (19 original + 9 boundary + 5 contract) |
| `uv run pytest tests/test_control_chars.py tests/test_openapi_error_contract.py` | 14 passed (Green after both micro-cycles) |
| Live uvicorn probe (`/workspace/_scratch_u5/live_probe.py`, real socket) | provider `<NUL>` 400, provider `<0x01>` 400, `GET /bookings?email=<NUL>` 400, POST /bookings email/name/slot_id `<NUL>` 400, POST /reset provider `<NUL>` 400, clean provider 200, no key 401; served `/openapi.json` shows `components: ['responses']` and the per-operation codes; uvicorn error log empty (no 500) |
| Edge probe (`/workspace/_scratch_u5/edge_probe.py`) | tab / newline / DEL in name -> 400; `Idempotency-Key` with NUL -> 400; unicode name and `ada@exämple.com` -> 201; cursor and limit keep their own existing 400 messages |
| `bash scripts/release-check.sh --only contract --contract-budget 30` | **RELEASE CHECK: PASS** - pass A exit 0 (U4 recorded exit 1 with 3x ST103) and pass B exit 0 (401 generated, 401 passed). U4-2 is gone; U4-1's ST101 did not reappear. |
| Direct schemathesis on POST /bookings **with** `status_code_conformance` (`/workspace/_scratch_u5/st_bookings.sh`) | exit 0 - 720 generated, 720 passed |
| `bash scripts/release-check.sh --only mutation --mutation-budget 420` | **PASS** - sample still extracts 9 defs from `api/server.py` (ApiError and clean_str present), 121 mutants judged in 140s, 113 killed, score 93%, 8 survivors, 0 timeouts, 0 not covered - same as U4's baseline, so the refactor left U4's harness intact |
| `scripts/check.sh`, `scripts/release-check.sh`, `scripts/release-samples/*`, existing tests, `pyproject.toml`, `uv.lock` | byte-unchanged |

## 5. Files changed (for the orchestrator to merge from `u5-defect-fix`)

| Path | State |
|---|---|
| `api/server.py` | modified, +63 / -16 |
| `api/errors.py` | new |
| `api/textguard.py` | new |
| `tests/test_control_chars.py` | new (9 tests) |
| `tests/test_openapi_error_contract.py` | new (5 tests) |

Nothing else in the worktree is dirty except gitignored caches (`.venv`, `.pytest_cache`,
`.mypy_cache`, `.ruff_cache`, `.hypothesis`, `.schemathesis`, `.release-work`, `__pycache__`).
`/workspace/clinic-booking-py` was never read or written; `.env` was never opened - every probe DSN
and key was set in the process environment by this unit.

## 6. Out of scope by design (recorded follow-ups)

1. **`docs/openapi.json` is a hand-maintained static copy and is still understated**: no 401
   anywhere, and only 200 for `GET /slots` and `POST /reset`. Fixing it means serving the app's
   generated document or regenerating the static copy while preserving what only it has
   (`securitySchemes`, `servers`, examples). Overwriting it here would have dropped content.
2. **Retire the "429 concession" in `scripts/release-check.sh` pass B** - U4 dropped
   `status_code_conformance` for POST /bookings because 429 was undocumented; it is now documented
   with its `Retry-After` header and the check passes (720/720). Editing U4's script is a separate unit.
3. **`ApiError` and `clean_str` stay in `api/server.py`.** Moving them was the cleaner
   architecture, but `scripts/release-check.sh` extracts its mutation sample from `api/server.py`
   by name and its harness asserts `clean_str`'s shape; moving them would have silently BLOCKED
   U4's phase 3 or forced edits to U4's harness and existing assertions. The phase was re-run here
   to prove it still passes. Consolidate later, updating the sample in the same commit.
4. **Add the new boundary logic to the mutation sample** - `control_char_in` is pure and HTTP-free
   precisely so it can be sampled; left for a follow-up so U4's harness stayed byte-identical.
5. **403, 412 and 500 remain undocumented on purpose**: no route can produce 403 or 412, and 500 is
   a defect rather than a contract (Schemathesis flags a 5xx either way). Related standing gap,
   untouched because it is a behaviour change: the app does not NFC-normalise user strings. Also
   open: a repo test for the `Idempotency-Key` guard (proved by probe only) and whether success
   bodies should get documented schemas instead of FastAPI's accept-anything schema.

## 7. Gates 1-15 self-certification

- **1 pass** - every new test asserts one behaviour; helpers assert preconditions only.
- **2 pass** - flat logic, nesting at most 3 (`control_char_in` 1, `reject_control` 1,
  `BookingAPI.openapi` 2, `_drop_unreferenced_schemas` 3 with early returns).
- **3 pass** - arity at most 2 named parameters everywhere (`*codes` excluded).
- **4 pass** - this fix is boundary error handling: no request string reaches a bind parameter
  unvalidated, and the unhandled `CharacterNotInRepertoireError` path is gone (uvicorn logged no 500).
- **5 pass** - envelope, reason string and each response component defined once and shared; the
  guard helper used by every route; no new duplication, no hard-coded config.
- **6 pass** (backend reading) - contract docs in `api/errors.py`, text detection in
  `api/textguard.py` (imports nothing HTTP), HTTP decisions in `api/server.py`.
- **7 pass** - ruff check 0 and `ruff format --check` 0, the repo's formatter authority.
- **8 pass** - no suppression added anywhere in this unit; the mypy `method-assign` error from
  monkey-patching `app.openapi` was resolved structurally with the `BookingAPI` subclass instead of
  a `type: ignore`; the pre-existing audited `# noqa: S608` untouched.
- **9 pass** (security reading) - the rejected control character is never echoed back; the auth gate
  (401) is documented on every API route; no secrets read, `.env` never opened.
- **10 pass/N-A** - no git write commands run (read-only status/diff only); orchestrator commits.
- **11 N-A** - no cache layer touched.
- **12 pass** - idempotent replay and the 422 body-clash behaviour unchanged and green; rejection
  happens before any idempotency key is stored, so a refused request burns no key.
- **13 pass** - whole C0+DEL range refused with unicode preserved by test; the pre-existing absence
  of NFC normalisation is untouched and recorded in §6.
- **14 pass** - OpenAPI generated from the app after the route changes and validated by contract
  tests plus Schemathesis; zero dependency changes (`pyproject.toml`, `uv.lock` byte-unchanged).
- **15 N-A** - no TypeScript touched; `web/` untouched and `typescript` is not installed in this
  worktree's `web/node_modules`, so the repo `typecheck` script cannot run here. Stated, not claimed.

## 8. Environment notes

- New worktree venv needed `UV_LINK_MODE=copy uv sync`; ruff's wheel reports a `RECORD` mismatch in
  this container yet `.venv/bin/ruff` works (same install quirk U4 recorded).
- The scratch Postgres at `postgres://clinic@127.0.0.1:5433/clinic_test` died twice mid-unit
  (autovacuum `fork: Function not implemented`, then `could not map shared memory segment`) and was
  restarted with `bash /workspace/multiagent/tools/pg-local.sh run` as a persistent workspace
  background task, per knowledge/local-postgres.md - never daemonised in-shell.
- Scratch probes live in `/workspace/_scratch_u5/` (outside the repo, not merged).

check.sh exit 0 - 33 passed.

## Addendum (orchestrator, post-merge)

- The worktree `/workspace/.worktrees/clinic-booking-u5` was removed and branch `u5-defect-fix` deleted after the fast-forward merge into `master` (commit `22c0728`).
- `/workspace/_scratch_u5/` (live_probe.py, edge_probe.py, redprobe.py) was deleted after the unit closed; the probe results are recorded in this file and in CRITIC-U5.md, which re-derived them live on its own server run.
- Critic verdict for this unit: PASS-with-notes (CRITIC-U5.md). The two warns and three actionable notes were dispatched as unit U5-FIX.
