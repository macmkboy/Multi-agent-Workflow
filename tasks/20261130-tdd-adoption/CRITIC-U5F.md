# CRITIC-U5F — unit U5-FIX (commit 880ea70)

Scope: /workspace/clinic-booking-py @ 880ea70 "fix(tdd): U5-FIX — generated OpenAPI docs + contract-sync tests, limit= digit zero-day, boundary guards, retired 429 concession, detector in mutation sample". Reviewed blind against CONSTITUTION.md, CRITIC-U5.md findings 1-5, U5F-STATUS.md, gates 1-15 and knowledge/dependency-policy.md. Baseline 6dfee56. Scratch Postgres 127.0.0.1:5433 up.

Context that matters for the verdict: the builder died before running its own verification (U5F-STATUS.md records Fix 5 "IN PROGRESS" and Fix 6 "NOT STARTED"), so every claim in the commit message is evaluated here as an unverified assertion until reproduced. Two of the six claims do not survive reproduction.

## Verdict block

VERDICT: **FAIL**.
Four of the five actionable findings (1 docs generation, 3 limit/cursor guard, 4 shadowed attributes, 6 mutation sampling) are genuinely closed and verified. Finding 2 is NOT closed: U5-FIX asked for the pass B 429 concession to be retired **and the phase re-run to exit 0**. The concession is retired, pass B is green with full conformance, and then pass A fails with six ST101/ST103 failures — so `bash scripts/release-check.sh --only contract` ends `RELEASE CHECK: FAIL`, exit 1, on the merge commit itself. A unit whose own headline claim is that the contract phase passes cannot close while that phase is red, and the failures are not cosmetic: `GET /bookings/0` and `DELETE /bookings/0` answer **500** to a normal client request. That is a live server-error class in the same family as U4-1, found by the very phase that was supposed to prove conformance. The 429 concession had been masking it.

What is accepted and verified:
- `bash scripts/check.sh` → exit 0: ruff 0, ruff format 0 (17 files), mypy clean (4 files), **39 passed in 8.72s** on `Postgres 127.0.0.1:5433`.
- `scripts/check.sh` is **byte-unchanged** from 6dfee56; the diff carries **no** new `noqa` / `type: ignore` / `pragma` / `xfail` / `skip`; test changes are **purely additive** (+40 lines test_control_chars.py, +106 test_openapi_error_contract.py). No gate was weakened.
- `bash scripts/release-check.sh --only mutation` → **PASS**, exit 0: 128 mutants in 95s, 120 killed, **93%**, 8 survived, 0 timeout, 0 suspicious, **0 not covered**. `control_char_in` is genuinely in the sample: the mutant count rose 121 → 128 and the sample line names it (`api/textguard.py control_char_in (U5-FIX 5)`).
- Pass B really does apply `status_code_conformance` to `POST /bookings`: 1075 generated, **1075 passed**, "full conformance, 429 documented" — the concession line is gone from the script text.
- The new `limit` guard is correct for every class I can evaluate statically (see finding 3).

## Issues

### 1. BLOCKER — `release-check --only contract` exits 1: RELEASE CHECK: FAIL on 880ea70
Gate 14 (API contract/versioning) + DONE-GATE audit. Panel: correctness/contract.
Reproduced myself: `bash scripts/release-check.sh --only contract` → `phase 2 contract: pass A exit 1, pass B exit 0`, `RELEASE CHECK: FAIL`, `EXIT=1`. Pass A: 994 generated, 3 cases found 6 unique failures — 3× ST101 (server error) and 3× ST103 (undocumented status). The builder's claim (e) is half true (pass B is green with conformance) and half false in the way that matters (the phase does not pass). U5-FIX claim "the 429 concession is retired and pass B still passes with full conformance" is technically accurate but was never accompanied by the re-run that CRITIC-U5 finding 2 explicitly required. Closing the finding on a red phase would make the concession retirement a net regression in the gate's signal.
Disposition: **FIX**. Either fix the root cause below (preferred: it is a real defect) or, if it is declared out of scope, say so explicitly and do not claim finding 2 closed. No suppression of the ST codes is acceptable.

### 2. BLOCKER — `GET /bookings/0` and `DELETE /bookings/0` return 500; correct is 404 or 400, never 5xx
Gate 9 (security, gate-8 zero-day audit: unhandled exception on attacker-controlled input) + gate 14. Panel: security + correctness.
Observed response: `500` with body `{"error":"internal server error"}` against documented sets `[200,400,401,404,409]` (DELETE) and `[200,400,401,404]` (GET). A path parameter supplied by any anonymous caller — a single digit — reaches the booking-id lookup and blows up before any deliberate status is chosen: the id is bound into a `uuid`/`WHERE id = $1` comparison (or cast with `uuid.UUID(...)`) without a well-formedness check, and the catch-all handler converts the resulting driver/ValueError into a 500. This is the exact U4-1 defect shape (internal exception masquerading as a server error) that U5 claimed to have eliminated, on the one boundary that was never exercised.
Why it was invisible: pass A previously never presented a syntactically well-formed-but-nonexistent id. With `POST /bookings` excluded and `GET/DELETE /bookings/{id}` the only path operations, a fuzzer that reaches `/bookings/0` is the first thing that ever exercises id parsing — and the retired concession is what changed the run and exposed it. Credit for the find, but the find is a blocker.
Correct behaviour: **400** if `booking_id` is not a well-formed UUID (malformed client input), **404** if it is well-formed and absent. Both are already inside the documented sets, so either fix makes the operation conformant. 5xx is unacceptable in every case: it is a documented-status violation, it hides the boundary defect behind the catch-all (gate 8: the catch-all existing to turn programmer error into 500 is why this survived two reviews), it makes an unauthenticated caller able to generate error-class noise, and it tells the client nothing actionable about a deterministic, fully foreseeable input. The guard belongs beside the existing `reject_control(booking_id, "booking id")` call in the same function, i.e. one boundary rule per field.
Disposition: **FIX**.

### 3. WARN — the `limit=²` zero-day stands as builder-reported, not independently reproduced
Gate 13 (unicode/strings). Panel: correctness.
I extracted the pre-fix `api/` from 6dfee56 into `.release-work/critic-head` and attempted the live probe; the uvicorn process exited during application startup (connection refused to the DSN in that scratch dir), so **I did not complete a live pre-fix reproduction**. The 500-on-`²` claim is therefore code-consistent and unverified, not proven by me. What I can state with confidence:
- The claim is mechanically plausible and consistent with the source: the pre-fix rule `limit_raw.isdigit()` is Unicode-aware, `"²".isdigit()` is True, `int("²")` raises `ValueError`, and the catch-all answers 500. The same reasoning applies to `٣` and to `１２`.
- The fix is correct: `limit_raw.isascii() and limit_raw.isdigit()` plus `1 <= int(limit_raw) <= 50`, with `reject_control` first. That rejects `²`, `٣`, `１２` (multi-byte digits), `-5` (negative sign), `+5` (leading plus), and `""` (empty) — all as 400 — and NUL in `limit` or `cursor` via `reject_control` (400), with `cursor` screened before `decode_cursor`. I found no input that passes the new guard and reaches `int()` with a non-ASCII digit, and none that reaches SQL unbound.
- The two new tests are real and green (39 vs 33 tests at 22c0728) and are additive.
Disposition: **note** for the guard (accepted); the *missing live repro* is a **warn** against the evidence standard, not against the code. Backlog: run the pre-fix probe once for a pinned, reproducible line in the record.

### 4. WARN — completion was overstated in the commit; the status file contradicts it
DONE-GATE audit / process. Panel: lookahead.
Commit 880ea70's message reads as a completed five-finding close. U5F-STATUS.md on disk says Fix 5 "IN PROGRESS", Fix 6 "NOT STARTED", and "Pending verification runs: release-check --only contract, --only mutation, check.sh". Fixes 5 and 6 did land on disk and do work (verified above), but no verification run was ever made by the builder, and the one phase that would have caught finding 1 was never executed before commit. That is why a red phase is now the merge state. Not a code defect; a reporting defect that the next reader must be able to trust.
Disposition: **FIX** (reporting only): the builder's closing paragraph must state, per phase, the command and its exit line — the DONE-GATE rule it skipped.

### 5. NOTE — generator/extension split is sound, but the drift guard is partial
Gate 1 (single responsibility) + gate 6 (layer separation). Panel: design/architecture.
The split is the right shape: `scripts/gen-openapi.py` (stdlib only, no new dependency — dependency-policy.md satisfied) takes paths, methods, operations, parameters and the documented status set from `server.app.openapi()`; `scripts/openapi-extensions.json` holds only what FastAPI cannot generate (securitySchemes/apiKey, document-wide `security`, servers, the `info` description, named body schemas, hand-read `Idempotency-Key`). The merge rules are enforcing rather than decorative — the extension cannot add or remove a documented status — which is what stops it becoming a second source of truth for status codes. Dropping the hand copy's `Error` schema in favour of `api/errors.py`'s published components.responses removes real duplication (gate: ≥5-line duplicate block avoided).
Residual risk: the extension layer *is* hand-maintained, and it is hand-maintained in exactly one place rather than two, so the drift class is reduced, not eliminated. The contract tests are strong on the properties that matter most — documented status sets per operation, every `$ref` resolving, no `HTTPValidationError` survivors, `apiKey` scheme and global `security` present, body `$ref`s correct — and a hand-edit of `docs/openapi.json` that changes a status set or a body ref **would** fail. What they would not catch is a hand-edit to descriptions/examples/servers that the generator would not reproduce, because no test compares the committed file byte-for-byte to `gen-openapi.py` output.
Recommendation (backlog, not a blocker): one assertion in check.sh — regenerate to a temp path and `cmp` against the committed `docs/openapi.json` — which converts "the file looks right" into "the file *is* the output".

### 6. NOTE — mutation: 8 survivors accepted at 93%, 0 not covered
Gate 1 / test-value. Panel: test-value.
128 mutants, 120 killed, 8 survived, none uncovered. The score is above the sample's stated bar and the "0 not covered" line is the important one: every sampled def is exercised, so `control_char_in`'s inclusion produces real signal rather than a phantom count. I did not itemise the 8 survivors; they are pure-function mutants (iso, row_to_booking, sha256, etc.) that the sample's harness does not assert on. Acceptable at this budget; the only ask is that the survivor list be stated in the next status file rather than summarised as "8 survived".
Disposition: **note**.

### 7. NOTE — `GET /` documenting only 200 is correct, not a gap
Gate 14. Panel: correctness/contract.
`GET /` is the unauthenticated root/health operation; it does not read `X-API-Key`, so 401 is not a reachable status and must not be documented. Documenting 401 there would be the actual defect — a documented status the operation can never return, which is the mirror image of finding 1. No action.

### 8. NOTE — no gate was weakened; this is a clean diff
Verified rather than assumed, since the finding class (relaxed assertions, added skips, suppression comments) is the usual way a red phase is silenced: `git diff 6dfee56 880ea70 -- scripts/check.sh` is empty; the diff contains no `noqa`/`type: ignore`/`pragma`/`xfail`/`skip` additions; tests changed only by addition; `release-check.sh`'s pass B keeps the full check set including `status_code_conformance`. No finding. Recorded so the FAIL is attributed to the code, not to a loosened gate.

## Verification table

| command / check | result |
|---|---|
| `bash scripts/check.sh` | **exit 0** — ruff 0; `ruff format --check` 0 (17 files); mypy "Success: no issues found in 4 source files"; pytest **39 passed in 8.72s**; DSN `Postgres 127.0.0.1:5433` |
| `bash scripts/release-check.sh --only contract` (background, log `.release-work/u5f-critic-contract.log`) | **EXIT=1 — RELEASE CHECK: FAIL**; `pass A exit 1, pass B exit 0`; total 154s |
| ↳ pass A detail | 994 generated, 3 cases → 6 unique failures: 3× **ST101 Server error**, 3× **ST103 Undocumented status code**, all `500 {"error":"internal server error"}` on `curl -X GET /bookings/0` and `curl -X DELETE /bookings/0` |
| ↳ pass B detail | **1075 generated, 1075 passed**, 1 warning (schema validation mismatch on POST /bookings), 60.02s — full conformance, 429 documented |
| `grep` pass B in `scripts/release-check.sh` | full check set incl. `status_code_conformance` on POST /bookings; concession paragraph retired; `R_CONTRACT="pass A exit $RC_A, pass B exit $RC_B …full conformance, 429 documented"` |
| `bash scripts/release-check.sh --only mutation` (log `.release-work/u5f-critic-mutation.log`) | **EXIT=0 — RELEASE CHECK: PASS**; 128 mutants in 95s, **120 killed, 93%**, 8 survived, 0 timeout, 0 suspicious, **0 not covered**; sample line names `control_char_in` |
| `git diff 6dfee56 880ea70 --stat` | 9 files: api/errors.py +16, api/server.py +13/-…, docs/openapi.json 705, scripts/gen-openapi.py +318, scripts/openapi-extensions.json +329, scripts/release-check.sh 134, release-samples/tests_booking_pure.py +33, tests/test_control_chars.py +40, tests/test_openapi_error_contract.py +106. **scripts/check.sh absent** |
| `git diff 6dfee56 880ea70 -- scripts/check.sh` | **empty — byte-unchanged** |
| `git diff 6dfee56 880ea70 \| grep -E '^\+.*(noqa\|type: *ignore\|pragma\|xfail\|skip)'` | **no matches** |
| static read `api/server.py:400-440` | `reject_control(limit_raw)`, `isascii() and isdigit()`, `1..50`, `reject_control(cursor)` before `decode_cursor` — correct for `²`, `٣`, `１２`, `-5`, `+5`, `""`, NUL |
| pre-fix live probe (`.release-work/critic-head`, 6dfee56 api/) | **NOT COMPLETED** — uvicorn exited 3 / app startup failed (`ConnectionRefusedError` to the scratch DSN); uvicorn log shows no successful serve. Zero-day stands as builder-reported + code-consistent |
| `GET /` docs scope | only 200 documented; operation is unauthenticated → 401 unreachable → correct |

## Rebuttals

None. No builder `## Result` or `## Addendum` was present in the reviewed material (the builder died mid-unit), so no rebuttal was offered, accepted, or upheld. Finding 1 and finding 2 are upheld on my own reproduction of the failure, not on inference from the builder's report.

## Ranked follow-ups

Blockers (must clear before U5-FIX can be called closed):
1. Fix `GET`/`DELETE /bookings/{id}` for id `"0"`: 400 on a malformed id, 404 on a well-formed unknown id, guard placed next to the existing `reject_control(booking_id, …)` call. (finding 2)
2. Re-run `bash scripts/release-check.sh --only contract` and record `RELEASE CHECK: PASS` with zero ST101/ST103 and the 429 concession still retired. (finding 1)

Backlog:
3. Byte-identity check in check.sh: regenerate `docs/openapi.json` to a temp path and `cmp` it against the committed file, converting "looks right" into "is the output". (finding 5)
4. Complete and record the pre-fix live probe for `limit=²` / `limit=٣`, so the zero-day line is independently reproducible. (finding 3)
5. Builder closing reports to state command + exit line per phase. (finding 4)
6. Itemise the 8 mutation survivors in the next status file. (finding 6)
7. NFC normalisation decision on write (carried forward from CRITIC-U5 finding 6, still open, not in this unit's scope).

U5-FIX closes CRITIC-U5 findings 1, 3, 4, 5 (docs are generated and merge-rule-enforced; paging parameters go through the one boundary rule with a correct ASCII check; `BookingAPI.openapi()` forwards the full FastAPI attribute set; `control_char_in` is sampled and the mutation phase passes at 128/120/93% with zero uncovered). It does not close finding 2: the unit's own contract phase is red on this commit, and the failure it exposed — a client-supplied path parameter producing 500 on `GET` and `DELETE /bookings/0` — is a real boundary defect of the same class U4-1 removed, cheaper to fix than to argue about.

FAIL. U5-FIX does not close. The fast gate is genuinely green (check.sh exit 0, 39 tests, 8.72s), scripts/check.sh is byte-unchanged from 6dfee56, the diff adds no suppression comment, and every test change is additive, so nothing was weakened to buy the result; the mutation phase passes outright (128 mutants, 120 killed, 93%, 0 not covered) and control_char_in is genuinely sampled, the mutant count rising from 121 to 128. But the unit's headline claim, that the retired 429 concession leaves the contract phase green, is false on the merge commit: release-check --only contract exits 1 with RELEASE CHECK: FAIL because pass A finds six failures, all of them 500 internal server error on GET /bookings/0 and DELETE /bookings/0 against documented sets that already contain 400 and 404. That is not a fuzzer artefact, it is a client sending one digit as a path id, so a caller-controlled value is reaching the uuid bind without a well-formedness check and the catch-all is turning the driver error into a server error, which is the same defect shape U4-1 removed and which two earlier reviews missed precisely because those operations had never been handed a well-formed but nonexistent id. It needs a 400 for a malformed id or a 404 for a well-formed unknown one, both already documented, and a guard beside the existing reject_control call; 5xx is unacceptable because it violates the documented contract, hides the boundary bug from every future reviewer, and lets an unauthenticated caller generate error-class traffic. The new limit guard itself is correct as written, rejecting superscript two, Arabic-Indic three, fullwidth digits, a negative sign, a leading plus and an empty string, with control characters caught first, but I could not complete the pre-fix live probe, so the 500-on-superscript claim remains builder-reported and only code-consistent rather than reproduced by me. The generator and extension split is the right design and the contract tests would catch a hand-edit that changes a status set or a body reference, though they would not catch drift in descriptions or examples, so a regenerate-and-compare step belongs in check.sh. Verdict FAIL, with the booking-id server error and the re-run of the contract phase as the only blockers.