# U4 status - pre-release assurance pass (scripts/release-check.sh)

Run: 20261130-tdd-adoption | Unit: U4 (Schemathesis + mutmut, pre-release only)
Phase (constitution §4 mapping): DONE - verification work, no product code written
Builder: sub-agent (builder profile). No git write commands were run by this unit.

## What was added

| Path | Purpose |
|---|---|
| `scripts/release-check.sh` (+x) | 3-phase pre-release pass: fast gate -> contract fuzzing -> mutation sample |
| `scripts/release-samples/tests_booking_pure.py` | direct unit tests for the mutation sample (never collected by the repo suite: name does not match `test_*.py`) |
| `scripts/release-samples/mutmut-scratch-pyproject.toml` | mutmut + pytest config for the scratch mutant tree |
| `scripts/release-samples/sitecustomize.py` | multiprocessing-heap fix for this container (no `/dev/shm`) |
| `pyproject.toml` | dev pins `schemathesis==4.34.4`, `mutmut==3.9.0`; ruff per-file-ignore for the sample harness |
| `.gitignore` | `.release-work/` (mutant tree + Schemathesis reports) |
| `/workspace/.tools/posixsem/sem_shim.c` (+ built `.so`) | workspace-level device shim, NOT a project dependency |

Runtime budget: whole script is budgeted at ~10 min on this phone (`--max-time` per
Schemathesis pass, `timeout` on the mutation phase, `--max-children 3` workers).

## 1. Fast gate (phase 1)

`bash scripts/check.sh` is executed unchanged as phase 1 - the release pass is a strict
superset of "done". Nothing in `scripts/check.sh` or in any repo test was edited.

## 2. Contract fuzzing (phase 2)

Real ASGI app over a real socket: uvicorn on `127.0.0.1` (scratch port 8137, next free
port used if taken), scratch DSN resolved through `tests/dsn_env.py` (the single DSN rule
the fast gate uses), probed with `pg_isready` before the app is touched, scratch API key
exported by the script itself (`API_KEY=u4-release-scratch-key`); `.env` is never read.
Server is started as a child, waited for on `/openapi.json`, and stopped with TERM then
KILL by the trap; scratch Postgres is likewise started on demand and stopped by the trap.

Schemathesis 4.34.4, `--workers 1`, `--request-timeout 10`, `--max-time 60` per pass,
`--phases examples,coverage,fuzzing` (stateful disabled for budget), `--rate-limit auto`.

Rate limiter - constrained explicitly, never weakened:
- The limiter is per *email* (5 booking attempts per rolling 60 s -> 429 + Retry-After),
  asserted by `tests/test_booking_flows.py`. It was not modified.
- Pass A (strict, full check set incl. `status_code_conformance`) excludes POST /bookings
  and POST /reset, so a rate-limited operation cannot distort it.
- Pass B fuzzes POST /bookings alone with `--rate-limit auto` (Schemathesis obeys every
  Retry-After) and with `status_code_conformance` dropped **for that operation only**,
  because the app documents 429 in code (shared error `limit_exceeded`) but the generated
  OpenAPI contains no error responses at all, so a legitimate 429 is indistinguishable
  from an undocumented 4xx. Single-operation, logged concession.
- POST /reset is excluded from both passes: it truncates/re-seeds every table and would
  destroy the state other operations are checked against.
- OperationIds (`create_booking_bookings_post`, `reset_reset_post`) are read from the live
  OpenAPI document instead of hard-coded, so renaming a handler cannot turn an exclusion
  into a silent no-op (that bug happened during this unit and is why the discovery step exists).

## 3. Mutation testing (phase 3) - deliberately sample-based

Sample = 8 pure functions + `ApiError`, extracted from `api/server.py` with
`ast.get_source_segment` (byte-identical source): `iso`, `row_to_booking`, `row_to_slot`,
`sha256`, `constant_time_eq`, `clean_str`, `encode_cursor`, `decode_cursor`.

Why this sample: they are side-effect free (no DB, no I/O), hold the security/contract
logic (constant-time key comparison, cursor encode/decode, input cleaning, response
serialisation), and a mutant can be judged in-process, so 121 mutants finish in ~100 s.
Full-file mutation of `api/server.py` would be ~1000 mutants each needing a Postgres
round-trip - hours on a phone. Honest limit: the async DB handlers are not mutation-tested.

Run in scratch (`.release-work/mutmut/`), so repo source and repo tests are never mutated
or collected. Gate: every generated mutant must reach a terminal state (an unfinished
mutation run proves nothing) and at least `--mutation-score` (default 90%) of judged
mutants must be killed. Survivors are written to `.release-work/mutmut/survived.txt` for
human classification, never silently accepted.

## 4. Device blocker found and solved (workspace tooling, not project code)

mutmut 3.9 installs fine but cannot run in this proot container: there is no `/dev/shm`
and it cannot be created (`mkdir /dev/shm -> EACCES`), so
- `libc.sem_open("/u4probe", O_CREAT|O_EXCL, 0666, 1) -> NULL, errno 2`, and CPython's
  multiprocessing (Queue, ProcessPoolExecutor) aborts;
- `multiprocessing.heap.Arena._choose_dir` calls `os.statvfs('/dev/shm')` unguarded.

Fix, same class of tooling as the existing SysV shim for PostgreSQL:
- `/workspace/.tools/posixsem/sem_shim.c` - flock-backed named semaphores with RTLD_NEXT
  fallback so unnamed semaphores the interpreter itself creates are untouched, plus
  `sem_timedwait`/`sem_clockwait`;
- `scripts/release-samples/sitecustomize.py` (on PYTHONPATH) clears `Arena._dir_candidates`.
Smoke-tested: Lock across processes, Queue, ProcessPoolExecutor.map, sharedctypes.RawArray
all pass (`/workspace/.tools/posixsem/mp_test.py`). State dir is cleaned by the script.

## 5. Findings produced by the pass (product code untouched, reported for follow-up)

1. **U4-1, genuine defect (500 on unvalidated input).** `GET /slots?provider=%00` reaches
   asyncpg with a NUL byte: `asyncpg.exceptions.CharacterNotInRepertoireError: invalid
   byte sequence for encoding "UTF8": 0x00`, which the catch-all handler turns into a 500.
   Reproducer: `curl -X GET -H 'X-API-Key: <key>' 'http://127.0.0.1:8137/slots?provider=%00'`.
   The same path is reachable through `POST /bookings` because `EMAIL_RE` (`[^@\s]+@[^@\s]+`)
   accepts a NUL. Suggested fix: validate `provider` against the known provider list before
   it is used as a bind parameter, and reject control characters in email/slot values.
2. **U4-2, OpenAPI documentation defect.** Every route declares shared error responses
   (401/403/404/409/412/429 via `ref`) but `components.responses` in the generated document
   is empty and the only documented codes are 200 (plus FastAPI's 422), so Schemathesis
   reports every legitimate 4xx as "undocumented status code" (ST103). The published docs
   site is generated from this document, so the error contract is understated there too.
   FastAPI resolves `responses={"401": {"ref": "..."}}` against `components/responses`,
   which nothing populates - the refs are bare names.
3. Test-strength gap that the mutation phase closed: `row_to_slot`'s default `available`
   behaviour and the cursor padding arithmetic had no assertion that could distinguish them;
   the sample harness now pins the cursor wire format byte-for-byte
   (`GOLDEN_CURSOR`, `len % 4 == 3`) and pins that `row_to_slot(row)` never leaks `available`.

## 6. Equivalent mutants (classified, not suppressed)

8 survivors, all reviewed with `mutmut show`; each is provably equivalent for the shipped
code path:
- `encode_cursor`: `.rstrip("=")` -> `.rstrip("XX=XX")`. The encoded JSON always ends in
  `"}`, so the base64 tail character is always one of A-P or 9 - never X - and the only
  `=` characters are padding. Identical output for every input.
- `decode_cursor`: `-len(cursor) % 4` -> `+len(cursor) % 4`. With CPython's non-strict
  base64 decoder, surplus padding is ignored; behaviour is identical for every cursor the
  API itself produced. Noted as a soft gap: it would only become observable under strict
  decoding.
- `decode_cursor`: `.replace("Z", "+00:00")` -> `.replace("XXZXX", "+00:00")`.
  `datetime.fromisoformat` accepts a trailing `Z` on Python >= 3.11 and the project requires
  >= 3.12, so the replacement is redundant.
- `decode_cursor`: `raise ValueError("naive datetime")` -> `ValueError(None)` /
  `ValueError("NAIVE DATETIME")`. The message is swallowed by the surrounding
  `except Exception` and re-raised as `ApiError(400, "invalid cursor")`, whose status and
  message the harness pins. Only internal traceback text changes.

## 7. Run results (single run, `bash scripts/release-check.sh`, 234 s total)

```
fast gate     : exit 0
contract      : pass A exit 1, pass B exit 0 (POST /reset excluded: destroys state;
                POST /bookings: 429 concession, see header)
mutation      : PASS (121 mutants judged in 66s: 113 killed, score 93%, 8 survived,
                0 timeout, 0 suspicious, 0 not covered)
total time    : 234s
RELEASE CHECK: FAIL
```

Phase detail:
- Phase 1 `bash scripts/check.sh`: ruff check 0, ruff format --check 0, mypy 0 (2 files),
  pytest 0 (19 passed). Scratch Postgres was started by the script for the pass and
  stopped by its trap, per knowledge/local-postgres.md (on demand, never kept running).
- Phase 2 pass A: 5 operations selected of 7, 1335 generated cases in 60 s,
  3 unique failures = 3x ST103 undocumented status code (finding U4-2). Pass B: 1 operation
  (POST /bookings), 1074 generated cases, 1074 passed, 1 warning ("mostly rejected generated
  data" - negative testing working, and no 429 failure because `--rate-limit auto` obeyed
  Retry-After). Finding U4-1 (the ST101 500) reproduced in earlier invocations of the same
  phase - 1x ST101 with 78 and with 923 generated cases - but is seed-dependent, so a single
  60 s pass may not find it. It is reproducible on demand with the curl line in section 5
  and should be fixed rather than left to fuzz luck.
- Phase 3: 121 mutants from the 8-function sample, 113 killed, 8 survived (all classified
  equivalent in section 6), 0 timeouts, 1.14-2 mutations/s at --max-children 3.

Overall verdict is FAIL **by design**: the pass found two real defects in the app's HTTP
contract and refuses to wave them through. The gate itself is green everywhere the code is
clean. Fixing U4-1 and U4-2 should be a follow-up unit; after that this script is expected
to exit 0. The script also carries a reviewed-acceptance route (`--baseline` / `--accept-baseline`,
operator-only): this unit deliberately created no baseline file, because accepting a real
500 or a documentation defect is a human decision, not a builder's.

Fast gate confirmation after the unit's edits: `bash scripts/check.sh` exits 0
(ruff check / ruff format --check / mypy / pytest all 0). `scripts/check.sh` and every repo
test are byte-unchanged - `git diff` touches only .gitignore, pyproject.toml and uv.lock.

## 8. Dependency-policy entries (gate 14, dev-only, pre-release assurance)

Exact pins added to the `dev` group (`uv.lock` records them; runtime deps untouched):
- `schemathesis==4.34.4` - OpenAPI contract fuzzing required by CONSTITUTION §6 and PLAN U4.
  Dev-only: never imported by `api/`. Pulls hypothesis, requests, jsonschema-rs, rich,
  pyrate-limiter and others - all dev-only transitive, none reach the runtime group.
- `mutmut==3.9.0` - mutation testing required by the same sections. Dev-only, pulls
  coverage, libcst, textual, setproctitle.
- No new runtime dependency. No Docker. Postgres remains the only database.
- Install quirk recorded for the register: uv's default hardlink install into `.venv`
  fails in this container (`failed to hardlink ... Operation not permitted`), so these
  two were installed with `UV_LINK_MODE=copy uv add --no-cache ...`.

## 9. Open items for the orchestrator

1. U4-1 (500 via NUL byte) and U4-2 (empty OpenAPI error documentation) need a fix unit;
   both are contract-level, one is a genuine server error.
2. The workspace shim `/workspace/.tools/posixsem/` is worth a knowledge entry: without it
   any Python tool that uses multiprocessing (mutmut, some test runners) is unusable here.
3. The mutation sample can be widened to the async handlers later, but that needs a
   Postgres-backed mutmut runner and a budget the phone does not have.
