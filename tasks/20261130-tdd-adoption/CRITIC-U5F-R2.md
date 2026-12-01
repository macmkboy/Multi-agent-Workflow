# CRITIC-U5F-R2 — adjudication of the builder's rebuttal (unit U5-FIX, HEAD 80cb770)

Scope: /workspace/clinic-booking-py @ 80cb770 ("docs(release-check): correct mutant count 121 -> 128"), ruling on the formal rebuttal of the two blockers in CRITIC-U5F.md. Read U5FF-STATUS.md (item 8 is the methodology finding), re-ran both gates myself. No git write commands; no repo file modified.
Disclosure of my own R1 error is part of this record, not an appendix to it.

## Verdict block

VERDICT for unit U5-FIX: **PASS-with-notes**.
**Blocker 1 (contract phase exit 1): WITHDRAWN.** I reproduced `bash scripts/release-check.sh --only contract` at 80cb770 on an isolated run: pass A exit 0, pass B exit 0, **RELEASE CHECK: PASS**, exit 0, 155s. `bash scripts/check.sh`: exit 0, ruff 0, format 0 (17 files), mypy clean (4 files), **39 passed in 7.52s**. A green phase that I can reproduce on demand cannot be a code defect, and I have direct evidence of the confound in my own R1 procedure: I launched `--only contract` (bg_13) and `--only mutation` (bg_14) concurrently against the single shared `clinic_test` cluster, which is exactly the collision that killed the postmaster.
**Blocker 2 (`GET`/`DELETE /bookings/0` -> 500, "unvalidated path id reaching a uuid bind"): WITHDRAWN. My diagnosis was wrong and the code is not defective.**
**Escalation (404 vs 400 for a non-UUID booking id): ruled — uphold 404.** Labelled contract-MAJOR, user's decision, not a builder test edit. See §3.
**Methodology finding: the proposed fix is correct and must land before the next contract run is trusted** — with two constraints I add in §4, because as written the BLOCKED classification could become a way to launder real failures.
No production or test code changed in this unit (0 LOC in `api/` and `tests/`); `scripts/check.sh` untouched; no suppression, skip, or concession reinstated.

## 1. What I got wrong, stated plainly

I published a root cause I had not verified, and I compounded it with a methodology error that manufactured the evidence.

- **The confound was mine.** I ran the contract phase and the mutation phase as two simultaneous background tasks over one scratch database. The builder's item 8.2 is right: pass A and a POST /bookings fuzz pass on `clinic_test` at the same time, with both servers writing through the same `>` redirect into one `uvicorn.log`. The scratch postmaster dies under that load on this device (`could not map shared memory segment`, then `unexpected postmaster exit` — the same proot `/dev/shm` gap that forces the posixsem shim for mutmut).
- **The 500 was a dead connection, not an input hole.** With the postmaster gone, every in-flight query raised `asyncpg.exceptions.ConnectionDoesNotExistError` (api/server.py:241 / :456 / :470) and the pool then threw 671 `ConnectionRefusedError`. The catch-all at api/server.py:126 answered the documented 500 envelope, and Schemathesis reported whichever three requests were in flight. That is why the signature was always three cases and six codes across unrelated operations — an infra failure paints whatever it touches.
- **My "uuid bind" was speculation dressed as diagnosis.** I never ran `\d bookings`. `bookings.id` is **text**; the only uuid in the file is `str(uuid.uuid4())` at api/server.py:333 for id minting; the routes bind the raw text value at :457 (GET), :473/:477 (DELETE), and both already call `reject_control(booking_id, "booking id")`. I inferred a cast from a 500 with no traceback. The builder's direct probes and 32-shape sweep (zero 5xx, 52×404, 10×400) settle it.
- **Gate-8 discipline applies to critics too.** The rule is to audit a 500 before asserting a cause. I asserted one instead. A red phase is a claim; attributing it to the application requires the server-side traceback, and my run destroyed the file that would have held it.
- **U5F-STATUS.md item 5 is a clean reproduction of my failure**, including the detail that the same seed on a dedicated, healthy database gives 1326/1326 passed, exit 0, zero tracebacks — and that the two isolated runs at the same commit pass. My R1 timing (23:56:09 failing pass A) sits between the builder's green pass A (23:55:01) and green pass B (23:56:14) on the same cluster. That is a collision, not a regression.

Both blockers fall on evidence I generated myself, so I am not deferring to the builder's report; the rebuttal is accepted because my own re-run agrees with it.

## 2. Accept / uphold per blocker

- **Blocker 1 — WITHDRAWN.** Reproduced green twice (builder isolated, me isolated). Evidence: `phase 2 contract: pass A exit 0, pass B exit 0`, `RELEASE CHECK: PASS`, `CONTRACT_EXIT=0`, 155s; `CHECK_EXIT=0`, `39 passed in 7.52s`. The finding is closed as **not a defect — harness artefact**, and the real remediation moves to §4.
- **Blocker 2 — WITHDRAWN with correction.** The app returns 404 `{"error":"booking not found"}` for `GET`/`DELETE /bookings/0` and 200 for `/slots` on a live database. There is no uuid bind, no missing validation, and no 5xx reachable from id shape. My prescribed remedy (400 for a malformed id) was also wrong as a *requirement*: it is a contract change, not a bug fix. Recorded as critic error, not as a deferred issue.
- Consequence for the R1 verdict: the FAIL was built on two findings that do not survive adjudication. U5-FIX's substantive work (docs generation from `app.openapi()` with enforcing merge rules, the `limit`/`cursor` boundary rule, the forwarded FastAPI attributes, `control_char_in` in the mutation sample at 128 mutants / 120 killed / 93% / 0 uncovered) was accepted in R1 and is unaffected. R1's FAIL is superseded by this PASS-with-notes.

## 3. Escalation ruling — 404 vs 400 for a non-UUID booking id (contract-MAJOR, user's call)

**Recommendation: uphold 404. Do not change the pinned assertion.** The correct reading is that `tests/test_bookings_api.py:129` (`GET /bookings/nope -> 404`) is right and my R1 "400" was a reflex, not a contract.

Reasons:
1. The id space is an opaque text token minted as a uuid4 string, not a typed identifier the client is expected to parse. To a caller, `nope` and `3f2a…`-absent are the same answer: this booking does not exist. 404 for both is the consistent behaviour.
2. A 400 for malformed-but-404 for well-formed is an **existence and format oracle** for no benefit: the caller's next action is identical either way, and the split doubles the branch surface for a parameter that reaches a text equality comparison.
3. 404 is what the published contract (docs/openapi.json and `api/errors.py`'s shared responses) already documents for these operations, and what the pinned test has encoded since before this unit. A change to 400 is a **contract-MAJOR** — it invalidates a pinned assertion, the docs, and any client that distinguishes the two.

So: if the user wants 400 for malformed ids, that is a deliberate contract change with a version note, a documentation update, and an explicit edit to the pinned test — approved as such, never slipped in as a bug fix. Absent that instruction, the builder was correct to record the collision and change nothing. This is the user's decision; the builder must not edit the assertion and I must not impose it.

## 4. Methodology ruling — the harness fix is correct, with two constraints

**Yes: per-invocation scratch database, a separate server log per pass, a postmaster liveness probe, and classifying the phase as BLOCKED rather than FAIL on `ConnectionDoesNotExistError`/`ConnectionRefusedError` is the right fix, and it should land before the next contract run is trusted.** Grounded in gate 4 (an I/O boundary must handle its own failure mode — the harness *is* an I/O boundary, and right now a dead database is indistinguishable from a broken API), gate 1 (one log per server; my run's shared redirect made two servers share one artifact and destroyed the traceback), and gate 8 (a 500 must be audited to a cause; the classifier is what makes that audit possible instead of impossible).

Constraints, because the same mechanism can be abused:
1. **Narrow the signature.** BLOCKED only on those exact driver/exception strings plus a failed `pg_isready`. Any other failure stays FAIL. A generic "infra" bucket is a laundering channel for genuine contract defects, and the next reviewer would have no way to tell them apart.
2. **Never silent.** A BLOCKED run must still print the evidence (postmaster state, the matched log lines, artifact paths), must be re-run before it can be reported as PASS, and both the blocked run and the clean re-run stay on disk. A BLOCKED phase that is quietly treated as PASS is worse than the FAIL it replaced.
3. **Liveness probe post-pass, not only pre-pass.** The postmaster here dies *mid-run*; a startup-only check would have passed in my failing run.
4. **Serialise.** A lock file around the cluster, or a per-invocation DB that makes sharing impossible, so that a critic cannot reproduce the collision I created. I would prefer both: a unique DB name per invocation is the structural fix, the lock is the cheap guard for anything else touching the cluster.
5. Artifact naming that cannot collide (`$SCRATCH/uvicorn-a.log`, `uvicorn-b.log`, one per port) so a future reviewer always has a traceback.

`scripts/release-check.sh` is the orchestrator's to edit; `scripts/check.sh` is untouchable. This belongs in the next wave, flagged in AGENTS/ORCHESTRATION as a pre-release requirement, not as optional polish.

## 5. What remains genuinely open

Notes/backlog — none blocking U5-FIX:
1. **Harness change (§4)** — must land before the next contract run is trusted; orchestrator-owned. This is the only item I would gate the *next* unit on.
2. **Contract-MAJOR decision: 404 vs 400** (§3) — user's call; my recommendation is uphold 404, i.e. no change to code, tests, or docs.
3. **`POST /reset` interleaving with `create_booking`** (U5FF-STATUS.md item 8.4): a concurrent reset deleting the slot can surface `ForeignKeyViolationError` through the catch-all. Real, unproven, out of this unit's scope — needs a targeted concurrent test before anyone claims it is or is not a defect. It is also the same *shape* as my false positive, which is why it should be proven rather than argued.
4. **The `limit=²` pre-fix live probe** remains unreproduced by me (my pre-fix uvicorn never started). The ASCII bounds check is correct on static reading for `²`, `٣`, `１２`, `-5`, `+5`, `""`, and NUL, and the two new tests are green and additive, but the "previously 500" half of the claim is builder-reported. Given my R1 error I hold this at note severity rather than asserting it either way.
5. **Byte-identity check for docs/openapi.json** (R1 finding 5): contract tests catch status-set and `$ref` drift but not a hand-edit to descriptions/examples/servers. Regenerate to a temp path and `cmp` in check.sh — cheap, converts "looks right" into "is the output".
6. **Itemise the 8 mutation survivors**, and keep reporting per-phase command + exit line (R1 finding 4). The R2 status file is exemplary on this point; the note stands against commit 880ea70's message only.

## Verification table

| command / check | result |
|---|---|
| `bash scripts/check.sh` @ 80cb770 | **exit 0** — ruff 0; `ruff format --check` 0 (17 files); mypy "Success: no issues found in 4 source files"; **39 passed in 7.52s**; DSN `Postgres 127.0.0.1:5433` (`CHECK_EXIT=0`) |
| `bash scripts/release-check.sh --only contract` @ 80cb770 | **exit 0 — RELEASE CHECK: PASS**; `phase 2 contract: pass A exit 0, pass B exit 0 (… POST /bookings: full conformance, 429 documented)`; 155s; `CONTRACT_EXIT=0` |
| `pg_isready -h 127.0.0.1 -p 5433` before the runs | `accepting connections` — no restart needed |
| `git log --oneline -3` / `git status --porcelain` | `80cb770`, `880ea70`, `6dfee56`; working tree **clean** |
| U5FF-STATUS.md item 5 (builder reproduction of my failure) | 917 generated / 3 cases / 6 codes, `ConnectionDoesNotExistError` at api/server.py:241/:456/:470 + 671 `ConnectionRefusedError`, cluster log `could not map shared memory segment` / `unexpected postmaster exit` — **accepts my failure signature as infra** |
| U5FF-STATUS.md item 4 (dedicated DB replay) | 1326 generated / 1326 passed, st exit 0, 0 tracebacks, postmaster alive after run |
| U5FF-STATUS.md item 2 (32-shape sweep + raw invalid UTF-8 / NUL targets) | `{404: 52, 400: 10, 307: 2, 200: 1, 405: 1}` — **zero 5xx** |
| Schema claim `bookings.id` is text | accepted on the builder's `\d bookings` output + code reading: no uuid cast in api/server.py; only `str(uuid.uuid4())` at :333; binds at :457, :473, :477; `reject_control` at :454, :468 (I did not re-run `\d` — stated as accepted, not independently verified) |
| `tests/test_bookings_api.py:129` pinned `GET /bookings/nope -> 404` | exists, unchanged; my ruling is to keep it (§3) |

## Rebuttals

| finding | builder's rebuttal | ruling |
|---|---|---|
| R1 blocker 1 — contract phase exit 1 | red phase is an artefact of the scratch postmaster dying mid-run under a concurrent pass on the shared cluster; isolated runs pass | **ACCEPTED — WITHDRAWN.** My own isolated re-run is green (pass A 0, pass B 0, PASS, exit 0). My R1 procedure ran contract and mutation concurrently on one cluster, which is the confound. Not a code defect. |
| R1 blocker 2 — `GET`/`DELETE /bookings/0` -> 500 via an unvalidated uuid bind | `bookings.id` is text, no uuid cast, ids bound as text through `reject_control`; the 500 was `ConnectionDoesNotExistError` from the dead postmaster surfaced by the catch-all; direct probes give 404 | **ACCEPTED — WITHDRAWN.** My root cause was unverified inference; the app returns 404 and no id shape yields 5xx. Critic error recorded in §1. |
| R1 escalation — recommend 400 for a malformed id | 404 is pinned at tests/test_bookings_api.py:129 and the dispatcher forbids weakening an assertion | **REBUTTAL ACCEPTED, my recommendation REVERSED.** 404 is the better contract; 400 would be an existence oracle and a contract-MAJOR. Decision escalated to the user, not imposed. |
| R1 note — builder overstated completion in 880ea70 | no counter-argument offered | **UPHELD at note severity.** Report quality, not code; the R2 status file meets the standard the note asked for. |

## Bottom line

**PASS-with-notes.** Both blockers are withdrawn on evidence I reproduced myself: at HEAD 80cb770 `check.sh` exits 0 with 39 tests in 7.52s, and the contract phase ends `RELEASE CHECK: PASS` with pass A and pass B both at exit 0. My R1 red phase was a database collision I caused by running the contract and mutation phases concurrently against one shared scratch cluster: the proot `/dev/shm` gap killed the postmaster mid-run, every in-flight query raised `ConnectionDoesNotExistError`, and the catch-all answered its documented 500, which Schemathesis reported as three arbitrary cases. My second blocker was worse — I asserted an "unvalidated path id reaching a uuid bind" without ever reading the schema, when `bookings.id` is text, the only uuid in the file mints ids, and the routes already reject control characters before binding; `GET /bookings/0` returns 404 and no id shape in a 32-way sweep produces 5xx. On the escalation I reverse myself and recommend upholding the pinned 404, because a non-UUID id is simply an absent booking and a 400 would add a format oracle for no benefit; that is a contract-MAJOR decision for the user, not a test edit for a builder. On methodology the proposed fix is right — per-invocation database, one log per server, postmaster liveness probe after each pass, and BLOCKED rather than FAIL on connection-class errors — and it must land before the next contract run is trusted, but the BLOCKED signature must stay narrowly tied to those driver errors and a failed `pg_isready`, must always print its evidence, and must be re-run before anyone reports PASS, or it becomes a way to launder real failures. Genuinely open: that harness change, the 404-versus-400 decision, the `POST /reset` foreign-key interleaving worth a targeted test, the still-unreproduced pre-fix `limit=²` probe, a regenerate-and-compare check on docs/openapi.json, and itemising the eight mutation survivors. U5-FIX passes with those notes.