# U5F-FIX status — checkpoint (in progress)

Repo /workspace/clinic-booking-py, branch master, start HEAD 880ea70. Run marker [run 20261130-tdd-adoption-u5ff].
Unit: CRITIC-U5F blockers 1 + 2 — the 500 on GET/DELETE /bookings/0 and the contract phase exit 1.
Scratch Postgres started by this unit at 00:06 UTC via `bash /workspace/multiagent/tools/pg-local.sh run` (bg bg_16), 127.0.0.1:5433/clinic_test.
Repro server (this unit): uvicorn api/server:app on 127.0.0.1:8199, DATABASE_URL=postgres://clinic@127.0.0.1:5433/clinic_test (bg bg_19).

## Step 1 — reproduce: evidence gathered, seeded replay running

Working tree vs 880ea70: only `scripts/release-check.sh` modified (the 121 -> 128 mutant comment, accurate, kept). `api/` and `tests/` byte-identical to HEAD.

Live probe at HEAD, empty scratch DB, real uvicorn, real X-API-Key:

    GET    /bookings/0  -> 404 {"error":"booking not found"}
    DELETE /bookings/0  -> 404 {"error":"booking not found"}
    GET    /slots       -> 200 {"slots":[]}

The 500 does not come from a single curl against the current code: bookings.id is `text` in the live schema (\d bookings -> id | text, no uuid column) and api/server.py:457 binds the path value straight into a text comparison; the only uuid use in the file is id minting (uuid.uuid4(), line 333).

Timeline from the saved Schemathesis JSON reports (.release-work/schemathesis-report/):

    2026-11-30T23:55:01  port 8137  pass A (builder)  736 generated  0 failures  exit 0
    2026-11-30T23:56:09  port 8138  pass A (critic)   994 generated  3 cases / 6 codes  exit 1
    2026-11-30T23:56:14  port 8137  pass B (builder, POST /bookings)  1075  0  exit 0
    2026-12-01T00:07:07  port 8137  pass A           1254 generated  0 failures  exit 0
    2026-12-01T00:08:15  port 8137  pass B           1132 generated  0 failures  exit 0

The critic's failing pass A ran in the same wall-clock minute as the builder's pass B, which fuzzes POST /bookings, against the SAME scratch database; the failing set is GET /slots plus GET and DELETE /bookings/{booking_id}; and .release-work/uvicorn.log (2.3 MB, two concurrent servers writing through the same redirect) holds zero tracebacks. Two later isolated pass-A runs at the same commit pass.

Pending: replay with the critic's seed 186570980776220867338179442204768490550 against this unit's server, plus a deliberate concurrent-load probe, to name the exception or rule out deterministic reproduction.

## Remaining steps
2. RED tests in tests/test_booking_flows.py. 3. GREEN guard beside reject_control. 4. release-check --only contract + check.sh. 5. rm .release-work/critic-head.
