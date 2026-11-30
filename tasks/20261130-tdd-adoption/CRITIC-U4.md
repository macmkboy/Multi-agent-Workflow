# CRITIC-U4 — adversarial review of U4 (release-check.sh)

Run: 20261130-tdd-adoption | Unit: U4 (pre-release assurance: Schemathesis + mutmut sample)
Commit under review: `104bf1b` "test(tdd): U4 release-check (contract fuzzing + mutation sample), posixsem/mp fixes"
Reviewer: critic sub-agent, independent verification (reproduced against the running app, not read from the status file).
Scope: gates 1-15 + dependency policy. U1-U2a not re-audited.

## Verdict: PASS-with-notes

U4 may close. Both defects it claims to have found are real and were reproduced independently; the gates are green; the two fix units (U4-1, U4-2) are correctly carved out as follow-up work rather than being waved through or silently baselined.

---

## 1. Verification performed (what I actually ran)

| # | Check | Result |
|---|---|---|
| 1 | `pg-local.sh status` — scratch cluster | `PG UP 127.0.0.1:5433` |
| 2 | `bash scripts/check.sh` | exit 0; ruff 0, format 0, mypy 0, `19 passed in 11.72s`, `DONE: check.sh exit 0` |
| 3 | `git show --stat HEAD` | 7 files: `.gitignore`, `pyproject.toml`, `scripts/release-check.sh`, 3 files under `scripts/release-samples/`, `uv.lock`. **No `api/` file, no `scripts/check.sh`, no repo test touched** |
| 4 | Rate limiter in `api/server.py` | Unmodified: 5/min per email with `429` + `Retry-After` at lines 248-264; `EMAIL_RE` unchanged; no config off-switch added anywhere in the diff |
| 5 | `POST /reset` fuzzing exclusion | `--exclude-path /reset` plus `--exclude-operation-id` for the live operation id, in both passes (release-check.sh:314-316) |
| 6 | U4-1 reproduction (uvicorn on :8199, scratch DSN, app unmodified) | `GET /slots?provider=%00` -> **HTTP 500** `{"error":"internal server error"}`; `GET /slots?provider=p1` -> HTTP 200. Real 5xx, not a 4xx |
| 7 | NUL through EMAIL_RE | `POST /bookings` with `email="a\u0000b@x.com"` passed validation and reached slot lookup (`HTTP 404 slot not found`). `[^\s@]+` admits `\x00` because NUL is not `\s` and not `@` |
| 8 | U4-2 reproduction | `openapi.json`: `components.responses` **absent**, paths declare only `200`/`422`. None of `401/403/404/409/412/429` — every code the app actually raises — is documented |
| 9 | Mutation phase scoping | `[tool.mutmut] source_paths=["sample"]` in the scratch tree only; 420 s wall-clock cap; `--max-children 3`; incomplete run (exit 124/143 or judged < total) is a hard FAIL; survivor list written to the gitignored scratch dir |
| 10 | Survivor spot-check (2 of 8, from source, empirically) | `encode_cursor` `.rstrip("=")` -> `.rstrip("XX=XX")`: 0 diffs over 50 000 random cursor encodings. `decode_cursor` `-len%4` -> `+len%4`: identical decode for every valid residue (len%4 = 0/2/3; len%4 = 1 raises identically). `Z`-replacement: `fromisoformat` accepts `Z` on Python >= 3.11, project requires >= 3.12 — redundant, hence equivalent. All genuinely equivalent; none is weakened code |
| 11 | Gate 8 posture | Only suppression added is `"scripts/release-samples/**" = ["S101"]`; `"tests/**" = ["S101"]` is pre-existing context in the diff. No `noqa`, no finding silenced, no widening of ignore codes |
| 12 | Gate 14 | Exact pins `mutmut==3.9.0`, `schemathesis==4.34.4` in `[dependency-groups] dev`; runtime `dependencies` (fastapi/uvicorn/asyncpg) untouched; no Docker; `uv.lock` records both; U4-STATUS §8 carries both entries with rationale |

## 2. Findings

**F-1 — MAJOR (confirmed, genuine defect, correctly escalated): NUL byte crashes `GET /slots`.**
`provider=%00` produced a real unhandled 500 from the ASGI app. A client-controlled NUL reaching a DB/parameter path is a 5xx class defect; it is exactly what a contract fuzzer exists to catch. Not suppressed, not baselined — correct behaviour by the unit. Fix unit: U4-1.

**F-2 — MAJOR (confirmed, contract/documentation defect): no error responses documented.**
`components.responses` is empty and no route declares `401/403/404/409/412/429`, although the handlers raise all of them (`ApiError`). Any consumer generating a client from the spec will miss every failure mode, including the 429 + `Retry-After` contract that is a hard product requirement. Fix unit: U4-2.

**F-3 — MINOR (wording, not substance): U4-STATUS §2/§7 phrase U4-2 as "every route references 401/… but components.responses is empty".**
The emitted spec contains **zero** `$ref`s to `#/components/responses/`. The routes do not reference them at all — the error contract is entirely undeclared, which is marginally worse than dangling refs but is the same defect class. Recommend the fix unit's status file state the mechanism precisely ("no error responses declared; components.responses absent") so the U4-2 acceptance test is written against the real state. Does not affect verdict.

**F-4 — NOTE (unverifiable historical claim): "the cluster being down was the only reason earlier gate runs failed".**
I can confirm the current state (cluster UP, gate exit 0, script probes `pg_isready` via the single DSN rule and fails `BLOCKED` rather than silently on a down cluster). The historical attribution itself is not reconstructable from the repo — treat as consistent-but-unverified. No action.

**F-5 — NOTE (accepted design concession): `POST /bookings` is excluded from the strict pass A.**
Documented in the script header as a 429 concession (5/min per email would make the fuzzer fight its own limiter) and covered only in the concession pass B. This is a reasonable, explicit trade-off, but it means the booking request body never gets strict fuzzing. U4-1's fix should keep the concession (or use a limiter-aware fixture) and re-assert the NUL rule by direct test rather than by widening pass A.

**F-6 — INFO (positive): the two survivors I inspected are provably equivalent, not weakened.**
Confirmed empirically rather than by trusting the status file. The remaining 6 survivors (two `ValueError` message variants plus the enumerated variants of the above) rest on the same swallowed-exception argument, which is sound: the message never escapes `ApiError(400, "invalid cursor")`.

**F-7 — INFO (gates 1-15): no gate violation found.**
Fast gate unchanged and green (19 passed); no repo test or `check.sh` byte changed; ruff/mypy green; no Docker; no runtime dependency drift; the per-file-ignore is scoped to a harness that is never collected by the suite (filename `tests_booking_pure.py` does not match `test_*.py`, and the scratch pytest config lives only in the gitignored tree).

## 3. Can U4 close?

**Yes.** The unit's job was to build the pre-release pass and report honestly; it did both, and the FAIL verdict of the script is the *correct* output of a working gate, not a unit failure. The fast gate is untouched and green, so "done" is unchanged. Closing U4 with the two defects carried forward as U4-1/U4-2 is the right disposition.

## 4. Recommended scope for the fix units

**U4-1 — NUL / control-character rejection (fix, not conceal).**
- Reject `\x00` and all C0/C1 control characters at the edge: `provider` query param on `GET /slots` and `email`/`name` on `POST /bookings`, returning `400` (or `422`) with a normal `ApiError` body — never a 500.
- Tighten `EMAIL_RE` to an allow-list character class (printable ASCII minus control chars) rather than `[^\s@]`, which is what admitted NUL.
- Add a regression test in the repo suite (real-Postgres tier already exists) asserting `provider=%00` -> 4xx and NUL-in-email -> 4xx, and a unit test on the regex.
- Do **not** touch the 5/min limiter, its `Retry-After`, or the pass-A exclusion; keep the fuzzing concession as-is.
- Acceptance: `bash scripts/check.sh` green with the new tests, then `bash scripts/release-check.sh --only contract` shows the NUL operation no longer 500s.

**U4-2 — OpenAPI error contract.**
- Add a shared `components.responses` block (`Unauthorized`, `Forbidden`, `NotFound`, `Conflict`, `PreconditionFailed`, `RateLimited` with `Retry-After` header) and attach them per route via FastAPI `responses={...}` or a response model, so the spec matches what `ApiError` actually raises.
- Add a spec-shape test: every path declares the non-2xx codes its handler can raise; `components.responses` is non-empty; 429 documents `Retry-After`.
- Acceptance: `release-check.sh --only contract` no longer flags undocumented responses and reaches `RELEASE CHECK: PASS` once U4-1 also lands. Only then create the reviewed baseline, if the orchestrator wants one.

## 5. Boilerplate / hygiene

- Commit `104bf1b` is clean and scoped; no stray files beyond `.claude/`, `.opencode/` untracked (pre-existing, not U4).
- `uv.lock` grew by ~848 lines — consistent with two dev-only trees (schemathesis/hypothesis, mutmut/coverage/libcst/textual). No runtime package added.
- The workspace shim `/workspace/.tools/posixsem/` is correctly described as workspace-level, not a project dependency; it is not referenced from `pyproject.toml`.

---

VERDICT: PASS-with-notes. U4 verified independently end to end: the scratch cluster is up and `scripts/check.sh` exits 0 with 19 passed and no repo code or test touched; `POST /reset` is genuinely excluded from fuzzing and the per-email 429 limiter is untouched; U4-1 is a real 500 (`GET /slots?provider=%00` returns HTTP 500 where a normal provider returns 200, and a NUL email passes `EMAIL_RE` into `POST /bookings`); U4-2 is real but should be stated precisely — `components.responses` is absent and no route declares any of 401/403/404/409/412/429, so the mechanism is "no error responses declared", not dangling refs; the mutation phase is sample-scoped and cap-bounded, and the two survivors I re-derived from source (rstrip("XX=XX") and the padding-modulo flip) are provably equivalent, not weakened; the only new suppression is the S101 per-file-ignore for the never-collected sample harness; pins are exact, dev-only, with no runtime change and no Docker; and U4-STATUS §8 does carry the dependency-policy entries. U4 may close, with U4-1 (reject NUL/control characters at provider and email, regression tests, keep the limiter and the fuzzing concession) and U4-2 (declare the error responses and 429/Retry-After in the OpenAPI spec, spec-shape test, then a green release check) as the two follow-up units. The one thing I could not verify is the historical claim that a down scratch cluster was the sole cause of earlier gate failures; the current state is consistent with it and no action is needed.