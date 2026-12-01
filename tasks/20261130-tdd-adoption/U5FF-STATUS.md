# U5F-FIX status — FINAL REPORT

Repo /workspace/clinic-booking-py, branch master. Started at 880ea70; the only commit since is
80cb770 (the release-check.sh mutant-count comment correction, verified accurate, kept). Working
tree clean at 80cb770. Run marker [run 20261130-tdd-adoption-u5ff]. No git write commands were run
by this unit. Scratch Postgres restarted twice via `bash /workspace/multiagent/tools/pg-local.sh run`
(bg_16, bg_23). `.env` never read.

## DISPOSITION

**BLOCKER 2 (GET/DELETE /bookings/0 -> 500, "uuid bind"): REBUT — the root-cause story is wrong.**
**BLOCKER 1 (contract phase exit 1): REBUT — the red phase is an artefact of the scratch Postgres dying mid-run, not a contract defect.**
**ESCALATE — the "400 for a non-UUID booking id" rule itself: decision needed.** It contradicts an existing pinned assertion (see item 3); adopting it is the orchestrator's call, not a silent test edit.

No production or test code was changed. 0 LOC in `api/` or `tests/`. `scripts/check.sh` untouched.

## 1. Code and schema facts at HEAD (why the uuid story cannot be true)

- Live schema: `\d bookings` -> `id | text | not null`. No uuid column, no uuid cast, no trigger.
- `api/server.py:457` binds the path value straight into `SELECT * FROM bookings WHERE id = $1`
  (text comparison); `:473` and `:477` the same for DELETE. The only uuid use in the file is id
  minting: `booking_id = str(uuid.uuid4())` at `api/server.py:333`.
- Both routes already call `reject_control(booking_id, "booking id")` (`:454`, `:468`), and
  `api/textguard.py` catches C0 + DEL.

## 2. Direct probes at HEAD (real uvicorn, real X-API-Key, scratch Postgres)

    GET    /bookings/0  -> 404 {"error":"booking not found"}
    DELETE /bookings/0  -> 404 {"error":"booking not found"}
    GET    /slots       -> 200 {"slots":[]}

Shape sweep (`/tmp/idprobe.py`): 32 id shapes x GET + DELETE ("0", "nope", 500-char, 5000-char,
NUL, 0x01, DEL, tab, `%c0%80`, `%e0%80%80`, `%ff%fe`, lone-surrogate `%ed%a0%80`, `%2F`, `%5C`,
`..`, fullwidth digit, Arabic-Indic, superscript, unicode accented, blank) plus the same values in
`/slots?provider=` and `/bookings?email=&limit=`, plus raw-socket request targets containing
invalid UTF-8 and a literal NUL byte: **status counts {404: 52, 400: 10, 307: 2, 200: 1, 405: 1} —
zero 5xx, zero client errors.** No id shape makes this code throw.

## 3. The escalation: the settled behaviour collides with an existing pinned test

`tests/test_bookings_api.py:129 test_unknown_booking_id_is_404` asserts
`GET /bookings/nope` -> **404** `{"error": "booking not found"}`. Under "malformed id -> 400" that
test must change its verdict or its input. The dispatcher forbids weakening an existing assertion,
so the rule was not applied here. Decision needed (404 for any absent id, or 400 for non-UUID ids
plus a documented contract change). Recorded, not buried.

## 4. Seed replay on a DEDICATED database, healthy start -> no failures

`createdb u5ff_replay_test` (never reusing clinic_test), own uvicorn on 127.0.0.1:8197 with
`DATABASE_URL=postgres://clinic@127.0.0.1:5433/u5ff_replay_test`, pass A options identical to
release-check.sh, `--seed 186570980776220867338179442204768490550` (the critic's own seed):

    Test cases:
      1326 generated, 1326 passed
    st exit=0
    server tracebacks in clean run: 0
    postmaster after run: 127.0.0.1:5433 - accepting connections

An earlier replay of the same seed against a healthy cluster reported 1436 generated, 1436 passed
(`.release-work/../tmp/st-repro`, bg_20, exit 0). The critic's reproduction requests are answered
404/200 when the database is alive.

## 5. Deliberate reproduction of the critic's condition -> same signature, with the outage in the log

`.release-work/u5ff-probe.log` (script `/tmp/u5ff_probe.sh`), dedicated DB, same seed:

    STEP1 seeded replay on dedicated db u5ff_replay_test:
    exit 1 {'generated': 917, 'with_failures': 3, 'unique_failures': 6, ...}
    - ST101 Server error x3   - ST103 Undocumented status code x3
      DELETE /bookings/{booking_id}  case BqwXEQ  curl -X DELETE http://127.0.0.1:8197/bookings/0
      GET    /bookings/{booking_id}  case gl9jGt  curl -X GET    http://127.0.0.1:8197/bookings/0
      GET    /slots                  case vqwaHX  curl -X GET    'http://127.0.0.1:8197/slots?provider='

Identical case shape to the critic's run (994 generated / 3 cases / 6 codes). This time the server
log captured the exception (`.release-work/u5ff-server-seed.log`):

    asyncpg.exceptions.ConnectionDoesNotExistError: connection was closed in the middle of operation
      api/server.py:241  in slots          -> rows = await con.fetch(...)
      api/server.py:456  in get_booking    -> row = await con.fetchrow(...)
      api/server.py:470  in cancel_booking -> row = await con.fetchrow(...)
    then 671 x ConnectionRefusedError: [Errno 111] Connection refused
      asyncpg/pool.py:564 _maintain_min_size ... "Failed to restore the pool connection floor; retrying"

Server side, from the scratch cluster's own log:

    FATAL:  could not map shared memory segment   (repeated)
    FATAL:  terminating connection due to unexpected postmaster exit
    LOG:    could not receive data from client: Function not implemented

So the postmaster died mid-run; every in-flight query then raised a driver connection error, the
catch-all handler (`api/server.py:126 unhandled_handler`) answered the documented 500 envelope, and
Schemathesis reported whichever three requests happened to be in flight. The same class killed the
second attempt too: `api/db.py:36 get_pool` -> `asyncpg.create_pool` -> ConnectionRefusedError, so
that server never started at all (probe exit 3).

## 6. Timeline (from the saved Schemathesis JSON reports)

    2026-11-30T23:55:01  port 8137  pass A                736 generated   0 failures  exit 0
    2026-11-30T23:56:09  port 8138  pass A  (critic)      994 generated   3 cases/6 codes  exit 1
    2026-11-30T23:56:14  port 8137  pass B (POST /bookings) 1075 generated 0 failures exit 0
    2026-12-01T00:07:07  port 8137  pass A               1254 generated   0 failures  exit 0
    2026-12-01T00:08:15  port 8137  pass B               1132 generated   0 failures  exit 0

The failing run overlapped a concurrent fuzz pass on the same cluster, and `.release-work/uvicorn.log`
(2.3 MB) was written by two servers through the same `>` redirect, so the critic's own run left no
readable traceback. Two isolated runs at the same commit pass.

## 7. Contract and fast-gate outputs (this unit's own runs)

Isolated `bash scripts/release-check.sh --only contract` at this tree, `.release-work/u5f-contract2.log`:

    phase 2 contract: pass A exit 0, pass B exit 0 (POST /reset excluded: destroys state; POST /bookings: full conformance, 429 documented)
    ==================== RELEASE CHECK SUMMARY ====================
    fast gate     : skipped
    contract      : pass A exit 0, pass B exit 0
    mutation      : skipped
    total time    : 145s
    RELEASE CHECK: PASS
    CONTRACT2_EXIT=0

`bash scripts/check.sh` run by this unit after the probes:

    ruff check: 0
    ruff format --check: 0        (17 files already formatted)
    mypy: 0                     (Success: no issues found in 4 source files)
    test DB: Postgres 127.0.0.1:5433 (accepting connections)
    39 passed in 6.55s
    pytest: 0
    DONE: check.sh exit 0        CHECK_EXIT=0

No baseline file exists, no suppression or skip was added, no concession restored, no existing test
assertion touched.

## 8. METHODOLOGY FINDING (carry into the next wave)

1. **A contract pass is only as trustworthy as the database under it, and this device's scratch
   Postgres dies mid-run.** The cluster fails with `could not map shared memory segment` /
   `unexpected postmaster exit` (the same proot /dev/shm gap that forces the posixsem shim for
   mutmut). Fix the harness before believing any ST101 it reports.
2. **Never run two fuzz phases against one shared scratch database.** The critic's failing pass A and
   the builder's pass B (POST /bookings fuzzing) overlapped on `clinic_test`, and `.release-work/uvicorn.log`
   is a single file opened by both servers, which destroys the traceback evidence the next reviewer needs.
3. **Concrete fix to propose (NOT implemented here; `scripts/check.sh` may not be edited, and
   `scripts/release-check.sh` is the orchestrator's call):** per-invocation scratch database —
   `createdb clinic_rc_$` on the run's PID at phase 2 start, drop it at cleanup; give each pass its
   own server log (`$SCRATCH/uvicorn-a.log`, `uvicorn-b.log`); add a postmaster liveness probe after
   each pass (`pg_isready`) plus a grep of the server log for `ConnectionDoesNotExistError|ConnectionRefusedError`,
   and when either fires report the phase as `BLOCKED (infra: scratch Postgres died mid-run)` and
   re-run it rather than `FAIL`. Optionally serialise the two passes with a lock file so two
   invocations cannot share the cluster.
4. Worth a look separately (real, but out of this unit's scope and not reproducible as a 500 here):
   `create_booking` looks the slot up and inserts in the same transaction, so a concurrent
   `POST /reset` deleting that slot can surface `ForeignKeyViolationError` through the catch-all.

## 9. Gates 1-15 self-certification

- 1 SINGLE RESPONSIBILITY / 2 FLAT LOGIC / 3 ARITY: N/A — no code written (0 LOC).
- 4 ERROR HANDLING AT I/O BOUNDARY: this is the unit's actual contribution, recorded as a harness
  requirement (item 8) rather than a code edit: a database outage must be reported as an infra
  failure, not as an API contract failure. The app's own behaviour (500 + envelope for a dead DB) is
  defensible and was not changed.
- 5 NO HARD-CODED CONFIG: justified — the probe scripts live in /tmp with DSN/ports supplied on the
  command line and a scratch key literal; nothing entered the repo.
- 6 TESTABILITY / LAYERING: N/A no code written; business/storage layers untouched.
- 7 STYLE AUTHORITY: verified green — ruff check 0, ruff format 0 (17 files), mypy 0 on api/.
- 8 ZERO-DAY AUDIT: done during the sweep — the 500 was audited as a possible validation hole and is
  not one (no injection, no unvalidated bind); no suppression, no noqa added anywhere.
- 9 SECURITY: N/A for code (no change); honoured in method — `.env` never read, scratch DSN/key only.
- 10 GIT PROVENANCE: no git write commands run; needs commit: none (no files changed in the repo).
- 11 CACHING / 12 IDEMPOTENCY / 14 VERSIONING: N/A no code written. 14 is relevant only as advice:
  404 -> 400 for malformed ids is a contract MAJOR and needs the orchestrator's decision.
- 13 UNICODE/STRINGS: verified by probe — accented ids, fullwidth/Arabic-Indic digits, superscripts,
  NUL, DEL, invalid UTF-8 and raw NUL request targets all answered 400/404, never 5xx.
- 15 TYPESCRIPT COMPILER: N/A — no TypeScript-affecting work in this unit.

## Cleanup

`.release-work/critic-head` deleted (it was a copy of 6dfee56's `api/`, already in git). Probe
artifacts kept for review: `.release-work/u5ff-probe.log`, `u5ff-server-seed.log` (the tracebacks),
`u5ff-server-clean.log`, `u5ff-st-seed.log`, `u5ff-st-clean.log`, `u5ff-repro-seed/`, `u5ff-clean/`.
The `u5ff_replay_test` database was dropped.

REBUT — no deterministic defect at HEAD 80cb770; check.sh exit 0, 39 passed; contract PASS
(pass A exit 0, pass B exit 0, RELEASE CHECK: PASS, isolated run with a live scratch Postgres).
