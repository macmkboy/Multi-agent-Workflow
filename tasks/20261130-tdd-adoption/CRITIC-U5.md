# CRITIC-U5 — unit U5 (commit 22c0728)

Scope: /workspace/clinic-booking-py @ 22c0728 "fix(tdd): U5 reject control chars at input boundary + declare OpenAPI error responses". Reviewed against CONSTITUTION.md, the two open findings in CRITIC-U4.md (U4-1 control chars → 500/200, U4-2 undeclared OpenAPI error responses), gates 1-15, and knowledge/dependency-policy.md.

## Verdict block

VERDICT: PASS-with-notes.
U5 closes: YES — both U4 findings are demonstrably fixed in a live run, check.sh is green at 33 tests, the contract phase of release-check.sh reaches RELEASE CHECK: PASS, and no existing assertion, script, or suppression was touched. Follow-ups are backlog except for one warn on a committed docs artifact.

What I verified myself (not from the builder's report):
- `bash scripts/check.sh` → exit 0: ruff check 0, ruff format --check 0 (16 files formatted), mypy on api/ "Success: no issues found in 4 source files", pytest **33 passed in 9.11s** against `Postgres 127.0.0.1:5433`.
- `bash scripts/release-check.sh --only contract` → exit 0, "phase 2 contract: pass A exit 0, pass B exit 0", 1736 + 1085 generated cases passing, **RELEASE CHECK: PASS**. U4's 3x ST103 / pass A exit 1 is gone.
- `git show --stat 22c0728`: only `api/errors.py`, `api/server.py`, `api/textguard.py`, `tests/test_control_chars.py`, `tests/test_openapi_error_contract.py`. `scripts/check.sh` and `scripts/release-check.sh` are **not in the diff** → byte-unchanged, as claimed.
- `git show 22c0728 | grep -E 'noqa|type: *ignore'` → **no matches**. The mypy `method-assign` problem is solved structurally (a real `BookingAPI(FastAPI)` subclass overriding `openapi()`), not suppressed.
- Existing test files untouched: both test files are additions; the 19 pre-existing tests still pass (33 = 19 + 9 + 5).

## Live behaviour (uvicorn, scratch DSN postgres://clinic@127.0.0.1:5433/clinic_test, port 8141)

| probe | result |
|---|---|
| POST /reset (seed slot) | 200 |
| GET /slots?provider=%00 | **400** (was 500) |
| GET /slots?provider=%01 | **400** |
| POST /bookings name="Pa\x01tient" | **400** `{"error":"name must not contain control characters"}` (was 200 accepted) |
| POST /bookings name with NUL (bad slot) | **400** — guarded before slot lookup, so the DB bind is never reached |
| POST /bookings name="Kölle Adé", email koelle@example.de | **201**; response contains no NUL byte |
| Idempotency-Key "k\x02" | 400 |
| no X-API-Key | 401 |

The offending byte is **not** echoed: the envelope names the field, not the character.

## Input-boundary coverage (finding 3 of the review brief)

Guard sites present in `api/server.py`: query `provider` (/slots, /reset), query `email` (/bookings GET), path `{booking_id}` on both GET and DELETE, body `slot_id`/`name`/`email` on POST /bookings, body `slot_id`/`provider` on /reset, and the `Idempotency-Key` header. `api/textguard.py` is a pure regex C0+DEL detector with no HTTP imports — correct separation (gate 1).

Two read sites are not run through `reject_control`: `limit` on GET /bookings and `cursor` on GET /bookings. Both are parsed strictly (int, base64+datetime in `decode_cursor`) and raise the existing 400 — so no control byte can reach a bind parameter today. Flagged as **note** (gate 1 / lookahead): coverage is correct only because those two are machine-parsed; CONSTITUTION §7 states the standing rule, and any future string field parsed leniently would slip through.

## OpenAPI contract (/openapi.json, live)

- `components.responses` = BadRequest, Conflict, NotFound, TooManyRequests, Unauthorized, UnprocessableEntity — populated, non-empty.
- 429 carries `Retry-After`. ✔
- `HTTPValidationError` gone from the whole document; `components.schemas` is empty (unreferenced FastAPI schemas dropped). ✔
- POST /bookings documents **201** (plus 400/401/404/409/422/429), not 200. ✔
- Per-operation docs: /reset 200,400,401; /slots 200,400,401; /bookings GET 200,400,401 and POST 201,400,401,404,409,422,429; /bookings/{id} GET 200,400,401,404, DELETE 200,400,401,404,409; / 200. Every declared code is one the handler really raises; POST /bookings is the only route with 429 and only it has the limiter.
- Judgement on the deliberate omission of **403/412/500**: correct. No route authenticates a second factor (403) or evaluates If-Match/precondition (412), and a 500 after U4-1 is a defect rather than contract. Documenting phantom codes would be the CONTRACT violation, not the fix. Not a gap.

## Findings

1. **warn** — panel: design / gate 12-15 adjacent (published-artifact correctness). Severity: medium. `docs/openapi.json` (committed static artifact) was **not regenerated**: `components.responses` is `{}`, 401 is missing from every operation, and 422-era entries remain, while live `app.openapi()` has all of that. It cannot have been produced by the shipped code, and any `$ref` its operations still carry would dangle (I confirmed the components block is empty; I did not inspect the refs). Disclosed by the builder as a follow-up; not part of U4-1/U4-2's acceptance text, therefore **non-blocking for closing U5** but it must land before the file is treated as a truthful spec.
2. **warn** — panel: lookahead / gate 11-14. `scripts/release-check.sh` pass B still drops `status_code_conformance` for POST /bookings to tolerate the 429. Now that 429 and its `Retry-After` are documented on that operation, the concession is redundant and leaves a real blind spot in the strictest pass. Non-blocking (removing it is a script edit outside U5's diff) but should be retired next, with a re-run proving pass B still exits 0.
3. **note** — panel: lookahead / gate 1. `limit` and `cursor` query params bypass `reject_control` and are safe only via strict parsing. Add the guard or record the exemption in a comment.
4. **note** — panel: design / gate 1, gate 6. `BookingAPI.openapi()` calls `get_openapi(title=..., version=..., description=..., routes=..., servers=...)` without forwarding `self.openapi_version`, `self.openapi_tags`, `self.terms_of_service`, `self.contact`, `self.license_info`. Nothing sets them today (live doc is 3.1.0, so no misbehaviour), but the subclass silently shadows five FastAPI attributes; a future `openapi_version` change would be ignored.
5. **note** — panel: test-value / gate 1. The mutation sample does not include `control_char_in`, so the new boundary rule has tests but no mutation coverage. Builder lists it; backlog.
6. **note** — panel: lookahead / gate 13 (unicode/strings). No NFC/NFKC normalisation before the control-char check or before storage: "Kölle" in NFD and NFC are distinct stored values, so the per-email limiter and GET /bookings?email= can disagree on visually identical input. Out of U5's scope and correctly listed as a follow-up, not a defect introduced here.
7. **note** — process. There is **no U5 unit report** on disk: no `U5-STATUS.md` in /workspace/multiagent/tasks/20261130-tdd-adoption/ (U1/U2/U2A/U4 all have one) and `grep U5 PLAN.md` returns nothing, so the unit's own written scope/acceptance could not be read. My verdict therefore rests on CRITIC-U4's U4-1/U4-2 as the acceptance text. The claim set in the review brief is accurate point for point, but it is not recorded in a spec file a later reader can check.
8. **note** — panel: correctness / gate 15 honesty. The reported "no typescript in the worktree so repo typecheck could not run" limitation is honest but moot: this is a Python service, `check.sh` runs mypy on api/ and it passes clean, and the frontend gate is N/A. No claim was overstated here.

## Verification table

| command | result |
|---|---|
| `bash scripts/check.sh` | exit 0 — ruff 0, format 0, mypy clean (4 files), **33 passed in 9.11s**, DSN 127.0.0.1:5433 |
| `bash scripts/release-check.sh --only contract` | exit 0 — pass A exit 0, pass B exit 0, 1736/1085 cases, **RELEASE CHECK: PASS** |
| `git show --stat 22c0728` | 5 files; scripts/check.sh, scripts/release-check.sh absent |
| `git show 22c0728 \| grep -E 'noqa\|type: *ignore'` | no matches |
| live probes on uvicorn :8141 | NUL→400, 0x01→400, unicode→201 (no NUL echo), bad Idempotency-Key→400, no key→401 |
| `GET /openapi.json` | components.responses non-empty, 429 Retry-After, no HTTPValidationError, POST /bookings 201 |
| `docs/openapi.json` inspect | components.responses empty, 401 absent, 422 present → stale |

## Rebuttals

None received; no builder `## Result`/`## Addendum` rebuttal was present in the reviewed material, so nothing was accepted or upheld.

## Ranking of follow-ups (explicit)

Blocking: **none**. U5 closes.
1. Regenerate `docs/openapi.json` from `app.openapi()` and add a contract-phase check in `release-check.sh` asserting the committed file matches the live document — highest value, cheap, kills a class of silent drift. (finding 1)
2. Retire the pass B 429/`status_code_conformance` concession and re-run to prove exit 0. (finding 2)
3. Add `control_char_in` to the mutation sample. (finding 5)
4. NFC normalisation decision (normalise on write, or document that byte-distinct input is intentional). (finding 6)
5. Forward the remaining FastAPI metadata attributes in `BookingAPI.openapi()` or document the shadowing. (finding 4)
6. Guard `limit`/`cursor` or comment the exemption; write U5-STATUS.md. (findings 3, 7)

U5 closes both CRITIC-U4 findings: U4-1 (control characters reaching Postgres and producing 500s, plus 0x01 being stored) is fixed at every boundary that can reach a bind parameter and proven live; U4-2 (no error responses declared anywhere, `components.responses` absent) is fixed with one shared component set, an unmodified contract pass, and the accepted-and-correct omission of 403/412/500.