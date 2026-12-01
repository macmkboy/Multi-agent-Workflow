# RC-HYGIENE status — contract-phase infrastructure isolation (harness fix accepted from U5-F-R2 issue 4)

Repo /workspace/clinic-booking-py, branch master, HEAD 80cb770 (unchanged — no git write commands were run by this unit). Run marker [run 20261130-tdd-adoption-rc-hygiene]. One file changed in the working tree: `scripts/release-check.sh` (+227 −46). `scripts/check.sh`, `api/`, `tests/`: byte-unchanged (verified below). `.env` never read. Scratch Postgres started via `pg-local.sh run` (bg_33) and one-shot via `pg-local.sh ensure`; the unit's own demos killed the cluster twice on purpose.

## What was read first

U5FF-STATUS.md (item 8: methodology finding + proposed fix), CRITIC-U5F-R2.md (issue 4 constraints: signature limited to the four driver strings or a failed post-pass pg_isready; evidence must print; BLOCKED never a pass; re-run before any PASS), knowledge/local-postgres.md, CONSTITUTION.md §5-§6, scripts/release-check.sh, scripts/check.sh, api/db.py (schema is created at pool open; POST /reset is the app's own seeding path).

Note on the brief's "pg_localadmin.py": no such file exists anywhere in /workspace/multiagent or the repo (searched). The actual existing admin path, recorded in U5FF-STATUS item 1 (`createdb u5ff_replay_test` ... dropped at cleanup) and in pg-local.sh's `ensure_db`, is `runuser -u pgtest` + `createdb`/`psql`/`dropdb` against the loopback scratch cluster. That is the path used here (the `clinic` role has no CREATEDB privilege, so the cluster-admin path is the only correct one).

## Design (scripts/release-check.sh only)

1. **Per-invocation contract database.** `provision_contract_db()` creates `<test-db>_rc_<pid>` (e.g. `clinic_rc_24128`) on the loopback scratch cluster via `runuser -u pgtest -- createdb -h $PG_HOST -p $PG_PORT -O clinic`. It only proceeds when the resolved DSN (tests/dsn_env.py, unchanged) is loopback:5433; anything else the phase reports BLOCKED, never FAIL, and never falls back to a shared database. Two invocations get distinct PIDs, so two phases can never share one database. The server's `DATABASE_URL` is aimed at the per-invocation DB.
2. **Seeding as the phase needs it.** After each server is ready, `seed_contract_db()` plants 2 future slots through the app's own `POST /reset` (no SQL in the harness; the fresh DB otherwise has no booking targets for pass B). A failed seed is reported BLOCKED (infrastructure).
3. **Drop in the trap.** `drop_contract_db()` runs from the existing `trap cleanup EXIT INT TERM`, so success, failure and Ctrl-C all drop it, with an echo. If the cluster itself is gone the warning prints the exact manual removal command.
4. **One server per pass, one log per server.** `start_server "$SCRATCH/uvicorn-passA.log"` for pass A, stopped by `stop_server()`, then a second uvicorn for pass B writing `uvicorn-passB.log`. The old single shared `uvicorn.log` redirect (two servers overwriting each other's evidence) is gone.
5. **pg_isready before and after each pass** (`probe_liveness()`, `-t 10` against the per-invocation DB); all four results print during the phase and appear in the phase summary line (`liveness preA= postA= preB= postB=`).
6. **BLOCKED classification** (`classify_contract_pass()`, per the critic's constraints exactly): a pass is BLOCKED only if its server log matches `ConnectionDoesNotExistError|ConnectionRefusedError|could not map shared memory|unexpected postmaster exit`, OR the post-pass pg_isready failed. The triggering evidence lines (max 8) are printed. Exit semantics: **0 = PASS, 1 = FAIL, 3 = BLOCKED** — BLOCKED sets its own marker (never OVERALL=0), the summary prints `RELEASE CHECK: BLOCKED (infrastructure, exit 3) ... a BLOCKED must never be reported as PASS` plus the re-run command, and genuine failures (nonzero exit, no signature, liveness up) stay FAIL.
7. All pre-existing BLOCKED paths in the contract phase (DSN refused, cluster unreachable, schemathesis missing, operationId discovery failure) now route to the exit-3 semantics too. Mutation phase unchanged.

## Proof (a) — clean contract run: PASS with the new lines

`bash scripts/release-check.sh --only contract` (abridged; full output in .release-work history):

```
127.0.0.1:5433 - accepting connections
  isolation: created per-invocation contract database clinic_rc_24128 (this PID only; a shared scratch database is never used)
  cluster listing confirms: clinic_rc_24128
server: uvicorn 127.0.0.1:8137 | db 127.0.0.1:5433/clinic_rc_24128 (per-invocation) | auth X-API-Key (scratch value)
pass A liveness:
  liveness probe: 127.0.0.1:5433 - accepting connections
  seed: POST /reset planted 2 future slots in clinic_rc_24128
pass A: exit 0, post-pass liveness up -> ok
uvicorn (pid 24377, log .../uvicorn-passA.log) stopped
pass B liveness:
  liveness probe: 127.0.0.1:5433 - accepting connections
  seed: POST /reset planted 2 future slots in clinic_rc_24128
pass B: exit 0, post-pass liveness up -> ok
uvicorn (pid 24909, log .../uvicorn-passB.log) stopped
isolation: dropped per-invocation contract database clinic_rc_24128
phase 2 contract: pass A exit 0 (ok), pass B exit 0 (ok) ...; liveness preA=up postA=up preB=up postB=up;
  database clinic_rc_24128 (per-invocation, dropped at cleanup); logs .release-work/uvicorn-passA.log and .release-work/uvicorn-passB.log
RELEASE CHECK: PASS        (pass A: 1236 tests generated, 1236 passed; pass B: 883 generated, 883 passed; 168s total)
SCRIPT_EXIT:0
```

## Proof (b) — BLOCKED demonstrated: postmaster killed mid-run

`bash scripts/release-check.sh --only contract` run as background task bg_32; at 01:18:06 UTC (during **pass B**) the scratch postmaster was killed with `pg_ctl stop -m immediate` — the exact incident class from U5FF. uvicorn-passB.log captured the driver evidence:

```
Failed to restore the pool connection floor; retrying
...
ConnectionResetError: [Errno 104] Connection reset by peer
ConnectionRefusedError: [Errno 111] Connection refused  (x5 logged)
```

Script verdict:

```
  liveness probe: 127.0.0.1:5433 - no response
pass B: BLOCKED (infrastructure - not a contract verdict; exit 0)
  evidence from /workspace/clinic-booking-py/.release-work/uvicorn-passB.log:
ConnectionRefusedError: [Errno 111] Connection refused
ConnectionRefusedError: [Errno 111] Connection refused
... (5 lines)
  evidence: post-pass pg_isready failed: 127.0.0.1:5433 - no response
isolation: could not drop clinic_rc_26708 (cluster unavailable) - remove it with: runuser -u pgtest -- dropdb -h 127.0.0.1 -p 5433 clinic_rc_26708
phase 2 contract: BLOCKED - infrastructure failure during the contract phase (evidence printed above);
  re-run required, a BLOCKED is not a pass: ... liveness preA=up postA=up preB=up postB=down; database clinic_rc_26708 ...
RELEASE CHECK: BLOCKED (infrastructure, exit 3) - re-run: bash scripts/release-check.sh --only contract; a BLOCKED must never be reported as PASS
SCRIPT_EXIT:3
```

Key point: Schemathesis pass B itself **exited 0** (805/805 tests passed — the tests that completed before the death succeeded). Without the post-pass probe this run would have been reported PASS over a dead cluster — precisely the U5FF confound. With it, the phase is BLOCKED, evidence prints, the summary does NOT report PASS, and the exit code 3 is distinct from both PASS (0) and FAIL (1). The leftover database was removed via the admin path once the cluster was back; `SELECT datname FROM pg_database WHERE datname LIKE 'clinic_rc_%'` now returns 0 rows.

## Proof (c) — database appears and is dropped

- During both runs the script echoed `cluster listing confirms: clinic_rc_<pid>` (a `pg_database` query on the cluster).
- After the PASS run: `psql -tAc "SELECT datname FROM pg_database WHERE datname LIKE 'clinic_rc_%'"` → no rows; script echoed `isolation: dropped per-invocation contract database clinic_rc_24128`.
- Demo (b) shows the cluster-gone variant: warning + exact manual drop command, residue then dropped and confirmed absent.

## Proof (d) — fast gate

```
DONE: check.sh exit 0
39 passed in 8.08s   (ruff check 0, ruff format --check 0 [17 files], mypy 0 [4 files], pytest 0)
```

Run as `bash /workspace/multiagent/tools/pg-local.sh ensure && PATH=".venv/bin:$PATH" bash scripts/check.sh` — check.sh itself byte-unchanged. See "Environment finding" for why PATH was prepended.

## Proof (e) — git hygiene

```
git status --porcelain -> M scripts/release-check.sh        (only file touched; HEAD still 80cb770)
git diff --stat        -> scripts/release-check.sh | 273 +++++++++++++++++++++++++++++++++++++++--------
                          1 file changed, 227 insertions(+), 46 deletions(-)
git diff scripts/check.sh -> (empty)   blob 6ee532baa097563df1d6fc897b68550b1fbf77e8 = hash-object of working file (byte-identical)
git diff api/ tests/      -> (empty)
```

No git write commands run. Needs commit (orchestrator): one commit, e.g. `test(release-check): RC-HYGIENE — per-invocation contract DB, per-pass servers/logs, pg_isready probes, BLOCKED exit-3 semantics [run 20261130-tdd-adoption]`.

## Classifier unit checks (extracted verbatim from the script)

| case | inputs | verdict |
|---|---|---|
| 1 | rc=0, clean log, liveness up | ok |
| 2 | rc=1, log contains `ConnectionDoesNotExistError`, liveness down | blocked (evidence lines printed) |
| 3 | rc=1, log has an assertion failure (no signature), liveness up | **fail** (genuine contract failure — not laundered) |
| 4 | rc=0, clean log, post-pass pg_isready failed | blocked (pg_isready evidence printed) |

## Environment findings (escalate to the orchestrator, not fixed here)

1. **Idle background `pg-local.sh run` tasks get reaped on this harness** (bg_33 lived ~62s; its postmaster logged `received immediate shutdown request` with no caller in this session; U5FF needed repeated restarts too). For one-shot gates, `pg-local.sh ensure` inside a single invocation is the working pattern (knowledge/local-postgres.md already says exactly this). This is also why "postmaster died mid-run" is a routine event here — which is the premise of this unit.
2. **A stray `/root/.local/bin/pytest` (pip-user install, no asyncpg) shadows the project venv's pytest** in check.sh's `command -v pytest` branch; a bare invocation failed with `ModuleNotFoundError: No module named 'asyncpg'`. Workaround used: run the gate with `.venv/bin` prepended to PATH (gate file untouched). A clean-up of the user-site pytest on the device is worth doing in a separate harness task, since any shell that has it on PATH gets a broken gate.

## Gates 1-15 self-certification (dependency policy: no new dependencies — only existing binaries createdb/dropdb/psql/pg_isready/curl/date/runuser/uvicorn)

- **1 SINGLE RESPONSIBILITY:** each new function does one thing (provision, seed, start, probe, classify, stop, drop); the phase body sequences them. PASS.
- **2 FLAT LOGIC:** small functions, guard-style elif chains; nesting kept at the pre-existing maximum. PASS.
- **3 ARITY:** max 4 args (classify_contract_pass). PASS.
- **4 ERROR HANDLING AT I/O BOUNDARY:** this unit IS gate-4 work at the harness boundary — infra failure is now separated from contract verdict, with printed evidence, at every phase entry point (provisioning, server start, seeding, each pass, cleanup). PASS.
- **5 NO HARD-CODED CONFIG:** the scratch cluster's port 5433 and admin path are the harness contract from knowledge/local-postgres.md (same literals pg-local.sh itself carries); scratch API key is the pre-existing scratch value; seeded slot payload is test fixture data. No secrets, nothing from .env. Justified.
- **6 TESTABILITY / LAYERING:** classification is a pure function of (exit code, log, probe result) and was unit-checked verbatim (table above). No app layers touched. PASS.
- **7 STYLE AUTHORITY:** `bash -n` clean; consistent with the file's existing style; ruff/format/mypy green via check.sh (no Python changed). PASS.
- **8 ZERO-DAY AUDIT:** the mid-run 500s were audited: they are the documented catch-all answering a dead DB, not a validation hole, and are now surfaced as classified infra evidence rather than suppressed; the BLOCKED signature was deliberately kept narrow (4 driver strings + failed pg_isready only) precisely so genuine contract failures cannot be laundered into BLOCKED — case 3 proves FAIL still fires. PASS.
- **9 SECURITY:** .env never read; scratch key + scratch cluster only; per-invocation databases prevent cross-run state bleed and are always dropped; evidence lines carry no credentials. PASS.
- **10 GIT PROVENANCE:** no git write commands; HEAD 80cb770; one modified file listed above with the needed commit message. PASS (awaiting orchestrator commit).
- **11 CACHING / 12 IDEMPOTENCY:** every invocation is self-contained: fresh DB per PID, seeded fresh per server, baseline behaviour unchanged; re-running the script is safe; trap + manual-drop fallback covers crashes. PASS.
- **13 UNICODE/STRINGS:** seeded payload ASCII; all identifiers quoted. PASS.
- **14 VERSIONING:** harness-script change only; no API contract change, no dependency changes. N/A-plus-PASS.
- **15 TYPESCRIPT COMPILER:** N/A — no TypeScript-affecting work.

check.sh exit 0, 39 passed; contract PASS (pass A exit 0, pass B exit 0, isolated per-invocation database, both logs per-pass, four liveness probes up); BLOCKED path demonstrated with printed evidence and exit 3 on a mid-run postmaster kill.
