# CRITIC U2a-FIX — round 2 bounded re-verification

Reviewed: commit cf12036 "fix(tdd): U2a-FIX single DSN rule (tests/dsn_env.py), host-based
production guard, pg_isready corrections", against CRITIC-U2.md F-1 / F-2 / F-3.
Scope: these three findings only (no re-audit of the unit).

## Verdict: PASS

## Evidence

### F-1 — single DSN rule, no duplicate parsing; ambient prod URL ignored
- `grep -n 'dsn_env|DATABASE_URL|parse' scripts/check.sh` -> no URL parsing; comments at
  L34-42 state "this probe no longer re-parses any URL. It asks tests/dsn_env.py"; check.sh
  shells out to `python -m dsn_env` (L46-47) and reports its exit code (L57).
- `DATABASE_URL='postgres://app@10.0.0.5:5432/prod_db' bash scripts/check.sh`
  -> EXIT 0, 19 passed. Gate line printed:
  "test DB: ambient DATABASE_URL rejected (host not loopback or database not *_test);
   using the scratch default postgres://clinic@127.0.0.1:5433/clinic_test"
  i.e. ignored with a note, gate not failed. F-1 CLOSED.

### F-2 — TEST_DATABASE_URL pointing at production is refused
- `TEST_DATABASE_URL='postgres://app:pw@db.prod.internal:5432/prod_db' bash scripts/check.sh`
  -> EXIT 1.
  - "test DB: refusing production database: TEST_DATABASE_URL points at
     db.prod.internal:5432 (postgres://app@db.prod.internal:5432/prod_db)."
  - "test DB: DSN RULE REFUSED (tests/dsn_env.py exit 2): ..."
  - "pytest: SKIPPED (the DSN rule refused before any test could run)"
  - Exit 1 before any test collected; ruff/format/mypy already green.
- Password not leaked: input carried `app:pw@`, printed DSN is `postgres://app@db.prod.internal:5432/prod_db`
  (no `pw`). `tests/dsn_env.py` L87-89 `redacted` property, L124-129 comment: refusal is
  printed redacted. F-2 CLOSED.

### F-3 — pg_isready claim corrected; both failure paths print the same command
- `grep -i 'pg_isready|not installed|missing' tests/conftest.py` -> no "missing" claim;
  L109-110 now state explicitly: "pg_isready IS installed here (/usr/bin/pg_isready) and is
  what scripts/check.sh probes".
- Identical start command in both failure paths:
  `tests/conftest.py:49  PG_START_COMMAND = "bash /workspace/multiagent/tools/pg-local.sh run"`
  (emitted at conftest.py:120)
  `scripts/check.sh:92  echo "  bash /workspace/multiagent/tools/pg-local.sh run"`
  Byte-identical string. F-3 CLOSED.

### No test assertions weakened
- `git diff HEAD~1 --stat -- tests/` -> only `tests/conftest.py` (+/-) and `tests/dsn_env.py`
  (new, 183 lines). Zero hunks in test_bookings_api.py / test_booking_flows.py / test_smoke.py.
- `git diff HEAD~1 -- tests/` filtered for added lines matching noqa|xfail|skip|pytest.mark
  -> NONE.

## Verification table

| command | result |
|---|---|
| `bash scripts/check.sh` | exit 0 — ruff 0, format 0, mypy 0, "test DB: Postgres 127.0.0.1:5433", 19 passed in 9.91s |
| `DATABASE_URL='postgres://app@10.0.0.5:5432/prod_db' bash scripts/check.sh` | exit 0 — ambient URL rejected w/ note, 19 passed |
| `TEST_DATABASE_URL='postgres://app:pw@db.prod.internal:5432/prod_db' bash scripts/check.sh` | exit 1 — "refusing production database", pytest SKIPPED, password absent from output |
| `grep` DSN parsing in scripts/check.sh | none; delegates to `python -m dsn_env` |
| `grep -i pg_isready tests/conftest.py` | says installed at /usr/bin/pg_isready, no missing claim |
| `grep -rn 'pg-local.sh run'` | conftest.py:49 and check.sh:92 — identical string |
| `git diff HEAD~1 --stat -- tests/` | only conftest.py + dsn_env.py; no test assertion files touched |
| `git diff HEAD~1` marker scan | no added noqa / xfail / skip / pytest.mark |

## Notes (non-blocking)

1. F-2 gate halt leaves ruff/format/mypy results printed before the skip; cosmetic, the exit
   code and pytest-SKIPPED line are unambiguous.
2. Residual DSN duplication is only the shared literal start command (single source in each
   surface is unavoidable for a bash probe calling into Python), not DSN parsing.