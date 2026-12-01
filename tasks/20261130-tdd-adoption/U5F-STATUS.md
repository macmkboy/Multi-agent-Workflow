# U5-FIX status — checkpoint (in progress)

Repo /workspace/clinic-booking-py, branch master, start HEAD 6dfee56. Run marker [run 20261130-tdd-adoption].
Builder unit: close the five actionable CRITIC-U5 findings (1, 2, 3, 4, 5). Scratch Postgres up at 127.0.0.1:5433.

## Fix 1 (warn) — docs/openapi.json is generated now. STATUS: DONE

Policy chosen: **generated + merged extensions**.
- `scripts/gen-openapi.py` (stdlib only, no new dependency) loads the shipped app and calls
  `server.app.openapi()`; that document owns paths, methods, operations, parameters and the set of
  status codes each operation documents.
- `scripts/openapi-extensions.json` is the hand layer the app cannot generate: `securitySchemes`
  (X-API-Key), the document-wide `security` requirement, `servers`, the `info` description with the
  deployed-instance text, named body schemas (Booking, NewBooking, Slot, SlotWithAvailability),
  per-operation summaries/descriptions/request bodies, and the `Idempotency-Key` header the route
  reads by hand so FastAPI cannot document it. The hand copy's `Error` schema was dropped:
  api/errors.py already publishes that envelope as components.responses (no second source).
- Merge rules enforce, not decorate: the extension can never add or remove a documented status (an
  undocumented one is dropped with a printed note), `required` stays with the generated document,
  nothing is written as a sibling of a component `$ref` (OpenAPI 3.0 ignores siblings), and an
  extension operation the app does not have, a schema the app and the extension disagree about, a
  dangling `$ref`, an unreferenced schema or any status change during the merge is a hard error that
  names the key and exits 1. `--check` exits 1 when the file on disk is not what the app produces.

Generated result (`uv run --no-sync python scripts/gen-openapi.py`):
`gen-openapi: wrote /workspace/clinic-booking-py/docs/openapi.json (7 operations, 6 error components, 4 schemas, 10 distinct references)`, diff `418 insertions / 287 deletions`.

Proofs:
- (a) `components.responses`: BadRequest, Conflict, NotFound, TooManyRequests, Unauthorized, UnprocessableEntity.
- (b) references: 27 total / 10 distinct / **0 unresolved**.
- (c) 401 documented on every API operation: POST /reset [200,400,401]; GET /slots [200,400,401];
  GET /bookings [200,400,401]; POST /bookings [201,400,401,404,409,422,429];
  GET /bookings/{booking_id} [200,400,401,404]; DELETE /bookings/{booking_id} [200,400,401,404,409];
  GET / [200] (the landing route is not an API path, so no 401 — matches the app).
- (d) `HTTPValidationError` references: **none**.

## Fix 2 (contract test) — STATUS: DONE (RED shown, then Green)

Extended the existing `tests/test_openapi_error_contract.py` (no parallel suite): four new tests —
`test_docs_file_publishes_the_same_error_components_as_the_app`,
`test_docs_file_documents_exactly_the_statuses_the_app_documents`,
`test_every_reference_in_the_docs_file_resolves` (also asserts no HTTPValidationError ref survives),
`test_docs_file_keeps_the_hand_authored_security_and_body_examples`.

RED, against the stale file before regeneration:
```
FAILED test_docs_file_publishes_the_same_error_components_as_the_app - AssertionError:
docs/openapi.json components.responses drifted from app.openapi(): [] vs
['BadRequest','Conflict','NotFound','TooManyRequests','Unauthorized','UnprocessableEntity']
```
Green after regeneration: `pytest tests/test_openapi_error_contract.py tests/test_control_chars.py
tests/test_booking_flows.py -q` → 31 passed; ruff check "All checks passed!"; mypy "Success: no
issues found in 4 source files".

## Fix 3 (note) — limit/cursor boundary. STATUS: DONE (guard, not comment-only)

`api/server.py` list_bookings: `reject_control(limit_raw, "limit")` and `reject_control(cursor,
"cursor")` — the same boundary rule as email/provider/body strings. The guard did **not** break the
cursor wire-format test (tests/test_booking_flows.py green).

Gate-8 zero-day audit while applying it: the exemption was not actually safe. The shipped rule was
`if not limit_raw.isdigit() or not (1 <= int(limit_raw) <= 50)`, and `str.isdigit()` is
Unicode-aware, so `limit=²` passed isdigit and raised `ValueError` inside `int()`, which the
catch-all handler answers as **500**. Proven against the shipped code read out of HEAD 6dfee56
(api/ extracted to .release-work/head-api, same requests):
```
HEAD limit=²:    crash ValueError: invalid literal for int() with base 10: '²' -> 500 at the HTTP boundary
HEAD cursor=NUL: 400 {"error":"invalid cursor"}
```
It stayed invisible because the route reads the query by hand, so the generated OpenAPI documents no
`limit`/`cursor` parameter for a fuzzer to attack. Now: ASCII-digit-and-bounds check plus
reject_control → 400; cursor is screened before decode_cursor touches it. Two new tests in
`tests/test_control_chars.py`: `test_list_bookings_refuses_non_ascii_digit_limit_with_400`,
`test_list_bookings_refuses_control_character_in_cursor_with_400` (green; the same requests produce
500 and a non-boundary message against HEAD). The invariant the critic asked for is named in a
comment at the call site.

## Fix 4 (note) — shadowed FastAPI attributes. STATUS: DONE

`api/errors.py` BookingAPI.openapi() now forwards everything FastAPI's own openapi() forwards:
`openapi_version, summary, terms_of_service, contact, license_info, routes, webhooks, tags, servers,
separate_input_output_schemas, external_docs` (the five named by the critic, plus the rest of the
same class of silent drop). The class docstring records why an override must re-declare them.
mypy on api/ clean.

## Fix 6 (note) — control_char_in in the mutation sample. STATUS: DONE

`scripts/release-check.sh` extraction is now per-source-file: `api/server.py` →
`sample/booking_pure.py` (9 defs incl. ApiError) and `api/textguard.py` →
`sample/textguard_pure.py` (CONTROL_CHARS_RE + control_char_in), both re-emit
verbatim with `ast.get_source_segment`, with a hard failure if a requested definition
is missing. Harness `scripts/release-samples/tests_booking_pure.py` gained three tests:
every C0 control + DEL detected, ordinary and non-ASCII text accepted ("" , "Kölle Adé",
U+0080, U+2028), and only the first control character reported.

Run: `bash scripts/release-check.sh --only mutation`
```
sample: 9 defs extracted from api/server.py -> sample.booking_pure
sample: 2 defs extracted from api/textguard.py -> sample.textguard_pure
phase 3 mutation: PASS (128 mutants judged in 96s: 120 killed, score 93%, 8 survived, 0 timeout, 0 suspicious, 0 not covered)
RELEASE CHECK: PASS
```
New target's coverage: 121 → 128 mutants (+7 from textguard_pure), killed 113 → 120 (+7),
survivors unchanged at 8 with identical names, not covered = 0. So **all 7 control_char_in /
CONTROL_CHARS_RE mutants were killed**. Kill rate 93% (threshold 90%).

Survivor review (all 8 pre-existing, all in cursor encode/decode):
- `x_encode_cursor__mutmut_11`: `rstrip("=")` → `rstrip("XX=XX")` — same char set behaviour on
  the tested cursors; a real difference only when a payload's base64 ends in 'X'. Coverage gap,
  not a defect.
- `x_decode_cursor__mutmut_6`: `-len(cursor) % 4` → `+len(cursor) % 4` — padding arithmetic differs
  only for lengths not already a multiple of 4, and the round-trip test uses generated cursors.
- `x_decode_cursor__mutmut_{7,19,20,23,24,25}`: message-only and equivalent-arithmetic mutants
  (e.g. `raise ValueError("naive datetime")` → `("NAIVE DATETIME")`) whose effect is swallowed by
  the `except Exception` → `ApiError(400, "invalid cursor")` the harness asserts on. Equivalent
  mutants; no security or contract consequence.

## Fix 5 (warn) — 429 concession retired. STATUS: DONE

`scripts/release-check.sh` pass B now runs the full check set
(`not_a_server_error,status_code_conformance,content_type_conformance,response_schema_conformance`)
for POST /bookings; the header block, the pass-B echo and the phase summary no longer describe a
concession. The limiter itself is untouched and `--rate-limit auto` still honours every Retry-After.

Clean run (`bash scripts/release-check.sh --only contract`, no other process on the scratch DB):
```
pass A (strict, all operations except POST /reset and POST /bookings):  1254 generated, 1254 passed
pass B (POST /bookings only, full check set: 429 is documented, so status_code_conformance applies):
                                                                        1132 generated, 1132 passed
phase 2 contract: pass A exit 0, pass B exit 0 (POST /reset excluded: destroys state; POST /bookings: full conformance, 429 documented)
RELEASE CHECK: PASS   (total 145s)
```
Report evidence (`bookings/json-20261201T000811Z.json`): exit 0, 1132 cases, with_failures 0,
unique_failures 0, `valid_rates` for POST /bookings: coverage 1 rejected, fuzzing 1124 rejected
(negative cases correctly refused with documented 4xx), no ST103 anywhere in the log. An earlier
invocation of the same phase (port 8137, `.release-work/u5f-contract.log`) also passed both passes
(736 + 963 cases, exit 0). A concurrent contract run by another agent on port 8138 recorded 3x
ST101/ST103 500s on GET /slots and GET/DELETE /bookings/{id} - operations this unit does not touch -
while two fuzzers and two servers were hammering the same scratch cluster, which then became
unreachable; that run is interference, not a result of this unit, and the clean solo re-run above is
the authoritative number.

## Verification

| command | result |
|---|---|
| `bash scripts/check.sh` | **exit 0** — ruff check 0, ruff format --check 0 (17 files), mypy "Success: no issues found in 4 source files", **39 passed in 6.75s** on Postgres 127.0.0.1:5433 |
| `bash scripts/release-check.sh --only contract` | **exit 0, RELEASE CHECK: PASS** — pass A 1254/1254, pass B 1132/1132, full check set on POST /bookings, no concession |
| `bash scripts/release-check.sh --only mutation` | **exit 0, PASS** — 128 mutants, 120 killed, score 93%, 8 survived, 0 not covered |
| `uv run --no-sync python scripts/gen-openapi.py --check` | "docs/openapi.json is current" (exit 0) |

33 previous tests + 4 docs-contract tests + 2 paging-boundary tests = 39. No existing assertion was
changed; `scripts/check.sh` was not touched.

## Dispositions (dispatch order)

| # | CRITIC-U5 finding | disposition |
|---|---|---|
| 1 | `docs/openapi.json` stale (warn) | **FIX** (status sections "Fix 1" + "Fix 2"): generated artifact via `scripts/gen-openapi.py` + `scripts/openapi-extensions.json`, four contract tests, `--check` drift gate. 0 dangling refs, 401 on every API operation, no HTTPValidationError entry, components/responses identical to the app's. |
| 2 | 429 concession in pass B (warn) | **FIX**: concession removed, full `status_code_conformance` on POST /bookings, contract phase PASS. |
| 3 | `limit`/`cursor` bypass `reject_control` (note) | **FIX + ESCALATE (evidence)**: both now guarded by `reject_control`. While applying it, the "safe because strictly parsed" premise was disproved on shipped HEAD: `isdigit()` is Unicode-aware, `limit=²` passes it and `int()` raises `ValueError` → 500 (proven against api/ read out of 6dfee56). Also named: the generated OpenAPI documents no `limit`/`cursor` parameter (the route reads the query by hand), so no fuzzer can reach this class of defect. Worth the critic's attention as a general pattern, not just these two params. |
| 4 | `BookingAPI.openapi()` shadows five FastAPI attributes (note) | **FIX**, widened to all attributes FastAPI's own `openapi()` forwards. |
| 5 | `control_char_in` has no mutation coverage (note) | **FIX**: textguard joins the sample as its own module; +7 mutants, all 7 killed, 8 survivors unchanged. |
| — | finding 6 (NFC normalisation) and finding 7 (no U5-STATUS.md) | Out of this unit's dispatch scope; finding 6 remains a backlog DECISION for the user. This file is the status record U5 lacked. |

## Gates 1-15 self-certification

- **1 single-responsibility**: pass. Each new test asserts one thing (components parity; status-set
  parity; ref resolution; hand-layer presence; limit rejection; cursor rejection). No "and" across
  unrelated concerns.
- **2 flat logic ≤3 nesting**: pass. `gen-openapi.py` uses guard clauses and small per-concern
  functions; deepest nesting in the new code is 3 (`merge_responses`, `extract`).
- **3 arity ≤4 (Python)**: pass. No new function takes more than 3 arguments; the sample specs are
  dicts, not argument lists.
- **4 error handling at I/O boundaries**: pass. `gen-openapi.py` wraps the extension read/parse and
  turns every contract problem into a named hard error with exit 1; `extract()` in the release script
  raises a named SystemExit instead of emitting a broken sample. No silent catch added anywhere.
- **5 no hard-coded config / no ≥5-line duplication**: pass with a named judgement. Paths come from
  module constants; no key or URL is invented (the deployed URL was already in the docs file). The
  ref-walk lives in the generator only, and the app-layer `_refs_in` in api/errors.py was not cloned
  into api/ — the generator is a dev tool that must not couple to app internals. The generator does
  restate the same idea for validation; kept deliberately outside api/ and recorded here.
- **6 DI + layer separation**: N/A for UI; respected between app and tooling — scripts/ drives the
  app through `app.openapi()`, api/ knows nothing about scripts/.
- **7 style authority (PEP8 via ruff)**: pass. `ruff check` "All checks passed!", `ruff format
  --check` 17 files formatted.
- **8 security audit before suppress**: pass. No `noqa`, `type: ignore` or suppression was added in
  this unit. The `limit=²` 500 was treated as a candidate zero-day and fixed at the boundary rather
  than wrapped in a try/except.
- **9 security critic**: pass from the builder side — the boundary rule now covers every query string
  the route reads; no secret, no new auth surface, `.env` never read (scratch key is a literal in the
  release script, as before).
- **10 git provenance**: N/A here — no commits or pushes made by this builder; the orchestrator owns
  them. `[run 20261130-tdd-adoption]` marker requested in the commit message.
- **11 cache correctness**: pass/justified. The only cache touched is FastAPI's `openapi_schema`,
  still populated exactly like FastAPI's own implementation; the generator copies the document so it
  never mutates the app's cache.
- **12 idempotency**: pass. No route behaviour changed; the OpenAPI layer and the boundary guard do
  not create or duplicate state.
- **13 unicode/string contract**: pass for what this unit touched (byte-distinct handling untouched).
  The NFC question stays the open backlog decision from CRITIC-U5 finding 6 — the new
  `limit=²` test does record that non-ASCII digits are refused rather than coerced.
- **14 version/contract discipline**: pass. "OpenAPI regenerated after backend route changes" is now
  mechanically true: the file is generated, `--check` proves currency, and the contract test fails on
  drift. No dependency added (stdlib only), no pin changed.
- **15 `tsc --noEmit`**: N/A — no TypeScript in the worktree; mypy on api/ is the typed-core equivalent and is clean.

## Files changed

- `api/server.py` — limit/cursor boundary guard + the invariant comment.
- `api/errors.py` — BookingAPI.openapi() forwards every FastAPI attribute; docstring.
- `scripts/gen-openapi.py` — new generator/drift gate (stdlib only).
- `scripts/openapi-extensions.json` — new hand-authored layer the app cannot generate.
- `docs/openapi.json` — regenerated artifact (418+/287-).
- `scripts/release-check.sh` — pass B full conformance, header/echo/summary text, per-source mutation sample.
- `scripts/release-samples/tests_booking_pure.py` — control_char_in coverage.
- `tests/test_openapi_error_contract.py` — 4 docs-vs-app contract tests.
- `tests/test_control_chars.py` — 2 paging-boundary tests.

check.sh exit 0 — 39 passed.


