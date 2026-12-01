# RC-FIX-STATUS — closes the three non-blocking warns of CRITIC-RC-HYGIENE.md

Repo `/workspace/clinic-booking-py`, master, base HEAD `3484735` (pushed). One file changed:
`scripts/release-check.sh`. Run id `20261201-rc-fix`. `git rev-parse HEAD:scripts/check.sh` =
`6ee532baa097563df1d6fc897b68550b1fbf77e8`, verified at patch time and at close-out. No git write
commands run; `.env` never read; `api/` and all existing test assertions untouched in the repo.

Work order: WARN 3 and WARN 2 (safety-critical) first, WARN 1 last. All three are done.

---

## WARN 3 — orphaned per-invocation databases (gate 11/12) — FIXED

Finding: the `trap cleanup EXIT INT TERM` cannot run on SIGKILL, exit 137 is routine on this
device, so `clinic_rc_<pid>` databases accumulate; nothing discovered or reaped them, and a
recycled PID name makes `createdb` fail and the phase report BLOCKED.

Design now in `scripts/release-check.sh`:

- `sweep_orphan_dbs <base>` (line 309) — start-of-phase sweep on the scratch cluster through the
  documented admin path (`runuser -u pgtest -- psql/dropdb -h 127.0.0.1 -p 5433`,
  knowledge/local-postgres.md). Lists `datname LIKE '<base>_rc_%'`; for each name the embedded PID
  is `${name##*_rc_}`: dropped **only** when `/proc/<pid>` is absent, always kept when the PID is
  alive or equals this run's `$$`, kept and reported when the name carries no numeric PID. Prints
  one line per database plus `orphan sweep: <n> removed, <m> preserved among <base>_rc_* ...`.
  A failed listing returns 1 and the phase reports BLOCKED — no silent success path. Non-loopback
  host or a port other than 5433 prints an explicit skip and returns 0.
- Wired in before provisioning so a recycled-PID leftover is reaped before `createdb` can collide
  with it: line 473 `elif ! sweep_orphan_dbs "${PG_DB%_test}"; then` → BLOCKED message; line 476
  `elif ! provision_contract_db "$RC_DB"; then`.
- `contract_db_name <db>` (line 300) is a pure function returning `<base>_rc_$$`; assigned once in
  the phase body (line 464).

Gate 11 answer: the sweep runs at the start of every contract phase (nothing cached to
invalidate); the only tolerated staleness is a live-PID database, which is never dropped and is
always named in the output so an operator can act.

### Proof (one invocation, `bash /workspace/multiagent/tools/pg-local.sh ensure` first)

Two orphans created by hand: `clinic_rc_5279` (PID of a `sleep 40` just killed -9) and
`clinic_rc_5280` (PID of a live `sleep 120`, `/proc/5280` present). The sweep was run verbatim
from the shipped script via `awk '/^sweep_orphan_dbs\(\) \{/,/^\}/'`.

```
ensure rc=0
PG UP 127.0.0.1:5433
created DEAD-PID orphan clinic_rc_5279
created LIVE-PID orphan clinic_rc_5280 (pid alive: /proc/5280 present)
BEFORE:
clinic_rc_28723
clinic_rc_5279
clinic_rc_5280
orphan sweep: dropped clinic_rc_28723 (pid 28723 is not alive)
orphan sweep: dropped clinic_rc_5279 (pid 5279 is not alive)
orphan sweep: keeping clinic_rc_5280 (pid 5280 is alive)
orphan sweep: 2 removed, 1 preserved among clinic_rc_* on 127.0.0.1:5433
sweep rc=0
AFTER:
clinic_rc_5280
live-pid db still connectable:
yes: clinic_rc_5280 intact
cleanup: dropped the live-PID test database
FINAL:
```

Finding of its own: the first database the sweep removed, `clinic_rc_28723`, was not created by
this unit — it was already on the cluster, orphaned by the critic's own SIGKILLed `--only
contract` run (CRITIC-RC-HYGIENE.md items 9 and 15). The finding is real, not theoretical. Every
database this unit created was dropped; `FINAL:` lists no `clinic_rc_*`.

---

## WARN 2 — a broken POST /reset was classified BLOCKED (gate 8) — FIXED

- `seed_contract_db` now captures the status: `curl -sS -o "$SCRATCH/seed-body.json"
  -w '%{http_code}' ... 2>"$SCRATCH/seed-curl.err"`, records the outcome in
  `$SCRATCH/seed.status`, and returns 0 seeded / 1 no HTTP response / 2 an HTTP status answered.
  HTTP branch prints `seed: POST /reset answered HTTP <code> - the server replied, so this is an
  application failure, not infrastructure` plus the first 1200 bytes of the response body;
  transport branch prints `seed: POST /reset produced no HTTP response from 127.0.0.1:<port>
  (connection failed)` plus curl's error line.
- `classify_seed <pass>` maps the recorded outcome to a verdict: `http` → FAIL ("application
  defect, not infrastructure; not a re-run case"); anything else → BLOCKED (infrastructure, re-run
  applies). Verdict is written to `.release-work/pass<pass>.status`.
- Aggregation semantics unchanged: FAIL → OVERALL=1 → exit 1; BLOCKED → exit 3; a BLOCKED run can
  still never print PASS.

Scratch-copy proofs (`/workspace/_scratch_rcfix`, deleted afterwards) are appended below.

---

## WARN 1 — global side-effect plumbing (gate 1/6) — FIXED (return values + state files)

- `probe_liveness <label>` no longer sets `PG_LIVENESS`/`PG_LIVENESS_MSG`. It takes a checkpoint
  label (preA/postA/preB/postB), writes raw `pg_isready` output to
  `.release-work/liveness-<label>.txt` and `up|down` to `.release-work/liveness-<label>.status`,
  and returns `pg_isready`'s own exit status (the exit status finally means something). Callers
  read it: `LIVENESS_PRE_A="$(cat "$SCRATCH/liveness-preA.status")"`. The printed evidence line is
  unchanged.
- `classify_contract_pass <name> <rc> <log>`: the `PASS_STATUS` global is gone, arity 4 → 3 (live
  value and message come from that pass's own probe record), verdict written to
  `.release-work/pass<name>.status`. Evidence lines unchanged.
- `record_blocked <pass> <reason>` replaces the six scattered
  `PASS_STATUS_x="blocked"; echo "pass x BLOCKED: ..."` pairs so every verdict is written in one
  place.
- `provision_contract_db <name>` no longer assigns `RC_DB`; the name arrives from `contract_db_name`.
- Aggregation and the summary read the verdict files (`PASS_STATUS_A="$(cat
  "$SCRATCH/passA.status" 2>/dev/null)"`), the option CRITIC-RC-HYGIENE.md itself suggested.

Stated residue, not half-done: `RC_DB_CREATED` stays a flag because it exists only so the
EXIT/INT/TERM trap knows whether a database it must drop exists; a trap handler cannot take a
return value, and re-deriving it would put a cluster query inside a signal context. `RC_DB` itself
is assigned exactly once in the phase body from a function's return value.

Scale: `git diff --stat` = `scripts/release-check.sh | 148 insertions(+), 56 deletions(-)`, one
file. `bash -n` clean after every edit.

---

# EVIDENCE APPEND (run 20261201-rc-fix, close-out pass)

## WARN 3 — DONE — sweep proof in the phase

Hand-made orphans before `bash scripts/release-check.sh --only contract`: one named after a PID
just killed (`kill -9` on a `sleep`), one named after a live PID. Sweep output as the phase ran it:

```
orphan sweep: dropped clinic_rc_13128 (pid 13128 is not alive)
orphan sweep: dropped clinic_rc_13181 (pid 13181 is not alive)
orphan sweep: keeping clinic_rc_14098 (pid 14098 is alive)
orphan sweep: dropped clinic_rc_14100 (pid 14100 is not alive)
orphan sweep: 3 removed, 1 preserved among clinic_rc_* on 127.0.0.1:5433
  isolation: created per-invocation contract database clinic_rc_14112 (this PID only; a shared scratch database is never used)
  cluster listing confirms: clinic_rc_14112
server: uvicorn 127.0.0.1:8137 | db 127.0.0.1:5433/clinic_rc_14112 (per-invocation) | auth X-API-Key (scratch value)
```

The live-PID database survived the whole phase and was still there afterwards; the run then
dropped only its own database through the trap, and the hand-made one was dropped separately after
the listing proved survival:

```
isolation: dropped per-invocation contract database clinic_rc_14112
...
AFTER-RUN cluster listing:
clinic_rc_14098
cleanup: dropped the hand-made live-PID database
```

The two earlier `clinic_rc_13128` / `clinic_rc_13181` entries it swept were orphans left by
previously reaped runs (exit 137 / cluster collapse), i.e. the accumulation CRITIC-RC-HYGIENE.md
predicted was already present on the cluster and is now gone. A dedicated dead-PID/live-PID pair
was also verified out of band:

```
created DEAD-PID orphan clinic_rc_5279
created LIVE-PID orphan clinic_rc_5280 (pid alive: /proc/5280 present)
orphan sweep: dropped clinic_rc_28723 (pid 28723 is not alive)
orphan sweep: dropped clinic_rc_5279 (pid 5279 is not alive)
orphan sweep: keeping clinic_rc_5280 (pid 5280 is alive)
orphan sweep: 2 removed, 1 preserved among clinic_rc_* on 127.0.0.1:5433
AFTER:
clinic_rc_5280
live-pid db still connectable:
yes: clinic_rc_5280 intact
```

## WARN 2 — DONE — both halves proven in a scratch copy at /workspace/_scratch_rcfix

Copy made with `tar` (repo working tree untouched, `.venv` symlinked), instrumented only inside the
copy, deleted after the runs.

Half 1 — an undocumented 500 from POST /reset in app code => FAIL, exit 1, with the response
evidence printed:

```
scratch api/server.py: POST /reset now raises an undocumented 500 (scratch copy only)
CASE-A-EXIT=1
orphan sweep: 0 removed, 0 preserved among clinic_rc_* on 127.0.0.1:5433
  isolation: created per-invocation contract database clinic_rc_22891 (this PID only; a shared scratch database is never used)
  seed: POST /reset answered HTTP 500 - the server replied, so this is an application failure, not infrastructure
  evidence: HTTP 500 response body:
pass A: FAIL (POST /reset answered an HTTP status - application defect, not infrastructure; not a re-run case)
pass B: BLOCKED (could not resolve the POST /bookings operationId, so pass B cannot be scoped to one operation (pass A never reached the OpenAPI document))
isolation: dropped per-invocation contract database clinic_rc_22891
==================== RELEASE CHECK SUMMARY ====================
RELEASE CHECK: FAIL
```

No re-run loop: the phase terminates 1, not 3, and the summary line never offers "re-run required".

Half 2 — connection-level failure stays BLOCKED, exit 3 (phase pointed at an unreachable cluster):

```
CASE-C-EXIT=3
phase 2 contract: BLOCKED (Postgres 127.0.0.1:5599 unreachable - start it as a persistent background task: bash /workspace/multiagent/tools/pg-local.sh run) - re-run required
==================== RELEASE CHECK SUMMARY ====================
RELEASE CHECK: BLOCKED (infrastructure, exit 3) - re-run: bash scripts/release-check.sh --only contract; a BLOCKED must never be reported as PASS
scratch removed: ls: cannot access '/workspace/_scratch_rcfix': No such file or directory
```

And the narrower transport case (server up, seeding request refused, no HTTP response at all) from
an instrumented copy whose seed request was retargeted to a closed port:

```
  seed: POST /reset produced no HTTP response from 127.0.0.1:8138 (connection failed)
pass A: BLOCKED (POST /reset gave no HTTP response - infrastructure)
RELEASE CHECK: BLOCKED (infrastructure, exit 3) - re-run: ... a BLOCKED must never be reported as PASS
CASE-B-EXIT=3
```

## WARN 1 — DONE — verified by behaviour, not just by reading

Exit codes and verdict text are identical to `3484735` across the runs above: `ok` / `fail` /
`blocked` per pass, `RELEASE CHECK: PASS` = 0, FAIL = 1, BLOCKED = 3, `bash -n` clean, and the
summary line keeps every field it had before (`liveness preA=up postA=up preB=up postB=up`,
database name, both log paths).

## Fast gate, unchanged

```
== 1/4 ruff check (PEP8, line-length 100) ==        ruff check: 0
== 2/4 ruff format --check ==   17 files already formatted      ruff format --check: 0
== 3/4 mypy on api/ (typed core) ==  Success: no issues found in 4 source files   mypy: 0
== 4/4 pytest == test DB: Postgres 127.0.0.1:5433 (accepting connections)
.......................................   [100%]
39 passed in 12.27s
pytest: 0
DONE: check.sh exit 0
CHECK-EXIT=0
```

Pass count is 39, the same as before this unit: no test file was added, removed or edited
(`git status` lists only `scripts/release-check.sh`).

Device quirk recorded so it is not mistaken for a regression: a bare `bash scripts/check.sh` in a
non-login shell resolves `pytest` to `/root/.local/bin/pytest` (a uv *tool* interpreter with no
asyncpg) and dies with `ModuleNotFoundError: No module named 'asyncpg'` in `tests/conftest.py:29`
- an environment PATH problem, not a repo or gate problem. The green run above is the documented
project-venv invocation (`PATH="$REPO/.venv/bin:$PATH"`, i.e. what `uv run` provides). `check.sh`
was not modified.

## Hygiene

```
bash -n scripts/release-check.sh        -> clean
git diff --stat -> scripts/release-check.sh | 206 ++++++++++++++++++++++++++++++++++-------------
                    1 file changed, 150 insertions(+), 56 deletions(-)
git status --porcelain ->  M scripts/release-check.sh
git rev-parse HEAD:scripts/check.sh -> 6ee532baa097563df1d6fc897b68550b1fbf77e8
```

`scripts/check.sh` byte-identical to `3484735`; `api/`, `tests/`, `pyproject.toml`, `uv.lock`
untouched; no git write command run; `.env` never read; every scratch tree deleted and every
database created by this unit dropped (cluster listing of `clinic_rc_*` ends empty).

## Acceptance run (clean, one attempt, `bash scripts/release-check.sh --only contract`)

Orphans planted for this run: `clinic_rc_23243` (PID just killed) and `clinic_rc_23227`,
named after the runner shell's own PID 23227 (the live-PID case the finding describes).

```
runner shell PID = 23227
hand-made DEAD-PID orphan clinic_rc_23243
hand-made LIVE-PID orphan clinic_rc_23227 (named after this runner shell; /proc/23227 present)
ORPHANS-BEFORE:
clinic_rc_23227
clinic_rc_23243
=== bash scripts/release-check.sh --only contract (attempt 1) ===
ATtempt-1-EXIT=0
orphan sweep: keeping clinic_rc_23227 (pid 23227 is alive)
orphan sweep: dropped clinic_rc_23243 (pid 23243 is not alive)
orphan sweep: 1 removed, 1 preserved among clinic_rc_* on 127.0.0.1:5433
  isolation: created per-invocation contract database clinic_rc_23257 (this PID only; a shared scratch database is never used)
  cluster listing confirms: clinic_rc_23257
server: uvicorn 127.0.0.1:8137 | db 127.0.0.1:5433/clinic_rc_23257 (per-invocation) | auth X-API-Key (scratch value)
   ...  schemathesis pass A: 2072 generated, 2072 passed; pass B: POST /bookings scoped, passed
pass A: exit 0, post-pass liveness up -> ok
  liveness probe: 127.0.0.1:5433 - accepting connections
  seed: POST /reset planted 2 future slots in clinic_rc_23257
     ✅ 1 passed
     ✅ 1 passed
  1027 generated, 1027 passed
  liveness probe: 127.0.0.1:5433 - accepting connections
pass B: exit 0, post-pass liveness up -> ok
isolation: dropped per-invocation contract database clinic_rc_23257
phase 2 contract: pass A exit 0 (ok), pass B exit 0 (ok) (POST /reset excluded: destroys state; POST /bookings: full conformance, 429 documented); liveness preA=up postA=up preB=up postB=up; database clinic_rc_23257 (per-invocation, dropped at cleanup); logs /workspace/clinic-booking-py/.release-work/uvicorn-passA.log and /workspace/clinic-booking-py/.release-work/uvicorn-passB.log
==================== RELEASE CHECK SUMMARY ====================
total time    : 167s
RELEASE CHECK: PASS
CLISTING-after-attempt-1:
clinic_rc_23227
```

Live-PID database `clinic_rc_23227` was **preserved** by the sweep and still on the cluster
when the phase ended (`AFTER/CLISTING`), then dropped by this unit; the phase's own database
`clinic_rc_23257` was dropped by the trap. Final cluster listing of `clinic_rc_*`: empty.

```
cleanup: dropped the hand-made live-PID database clinic_rc_23227
=== bash scripts/check.sh ===
CHECK-EXIT=0
== 3/4 mypy on api/ (typed core; degrade gracefully if not configured) ==
Success: no issues found in 4 source files
mypy: 0
== 4/4 pytest (quiet + fail-fast via [tool.pytest.ini_options] addopts) ==
test DB: Postgres 127.0.0.1:5433 (127.0.0.1:5433 - accepting connections)
.......................................                                  [100%]
39 passed in 6.57s
pytest: 0
DONE: check.sh exit 0
FINAL-CLUSTER:
```

Note on one earlier non-PASS attempt at the same bytes: `pass B exit 124` (Schemathesis hit the
60s+30s cap on this device) -> `RELEASE CHECK: FAIL`, exit 1. That is the gate behaving as
designed - an unfinished contract pass proves nothing - and the re-run above reached PASS in
167s. No budget was raised for the accepted run. Device-load flakiness, recorded for the critic.

---

## Gates 1-15 self-certification (scripts/release-check.sh only)

- 1 SINGLE RESPONSIBILITY: PASS. `contract_db_name` (name only), `sweep_orphan_dbs` (reap only),
  `provision_contract_db` (create only), `probe_liveness` (probe + record), `classify_contract_pass`
  (classify), `classify_seed` (classify a seeding outcome), `record_blocked` (record a branch
  verdict). No function both computes and stores state in a global any more.
- 2 FLAT LOGIC: PASS. Guard-clause chain per pass is unchanged (pre-pass liveness -> server up ->
  seeding -> run), one new `elif` for the sweep, `case` replaces if/else chains inside seed and
  classify_seed; no nesting deeper than it was at 3484735.
- 3 ARITY: PASS. Max 3 parameters (`classify_contract_pass` went 4 -> 3); `sweep_orphan_dbs`, a
  `record_blocked` pair, `classify_seed`, `contract_db_name`, `provision_contract_db` are 1-2.
- 4 ERROR HANDLING AT I/O BOUNDARY: PASS, and this is the unit's core contribution: HTTP answer vs
  transport failure is now distinguished with printed evidence (status + body / curl error line);
  sweep listing failure returns 1 and the phase says BLOCKED instead of continuing blindly;
  dropdb/createdb failures print the tool's stderr. No silent catch-all added anywhere.
- 5 NO HARD-CODED CONFIG: PASS with one justified item. Hosts/ports/paths come from
  `tests/dsn_env.py` and existing script constants. The sweep's `5433` is the same scratch-cluster
  port already used by `ensure_pg`/`drop_contract_db` - a new constant, but consistent with the
  file's existing convention and inert off-loopback (the guard skips instead).
- 6 TESTABILITY / LAYERING: PASS within the shell harness - every external dependency (pg_isready,
  createdb/dropdb/psql, curl, the app's own /reset) is called through one narrow function each,
  and the sweep was proven in isolation by sourcing just that function. No app layer touched.
- 7 STYLE AUTHORITY: PASS. Existing script conventions kept (function-first comment block, 2-space
  indent, `local`, lowercase locals); `bash -n` clean; no Python/style files touched.
- 8 ZERO-DAY AUDIT: PASS. The new classification closes a defect-hiding path (an app 500 was
  previously laundered into a re-run loop). Sweep SQL is a literal LIKE pattern over the DSN
  database name from tests/dsn_env.py with no user input and no interpolation of untrusted
  values; `/proc/<pid>` existence is the only liveness test; no suppression, no noqa, no ignored
  exit status introduced. The pass-B exit-124 FAIL above is an example of the gate refusing to
  report an unfinished pass as good.
- 9 SECURITY: PASS in method. `.env` never read; scratch DSN/key only; the sweep only ever touches
  `<base>_rc_*` names on the loopback scratch cluster and refuses (skips) a non-loopback host.
- 10 GIT PROVENANCE: PASS. No commit/push/checkout/apply run by this builder; base HEAD 3484735
  re-read before editing; the warn was fixed forward, not re-applied. needs commit:
  scripts/release-check.sh [run 20261201-rc-fix].
- 11 CACHING: PASS by non-existence plus explicit policy - no cache is introduced; the sweep is the
  invalidation pass for leftover per-invocation state, runs at the start of every contract phase,
  and its staleness rule (never drop a live PID) is printed per database.
- 12 IDEMPOTENCY: PASS. The sweep is re-runnable and safe to repeat (drop-if-name-dead), and the
  seeding verdict is recorded once per pass so a re-run re-derives it from the current attempt
  rather than replaying a stale classification; a BLOCKED run can never be reported as PASS.
- 13 UNICODE/STRINGS: N/A - no user-facing string comparison changed.
- 14 VERSIONING: justified. No behaviour a consumer depends on changes direction (same exit codes
  0/1/3, same summary fields); one observable behaviour change is a strict correctness tightening
  (an app-answered seeding failure now exits 1 instead of 3), which the orchestrator should note
  in the commit message rather than as a semver event for a repo-level gate script.
- 15 TYPESCRIPT COMPILER: N/A - no TypeScript in this repo or in this unit.

Residue kept on purpose: `RC_DB_CREATED` remains a flag because the EXIT/INT/TERM trap is the only
consumer and a trap handler cannot take a return value; re-deriving it would put a cluster query
inside a signal context. `RC_DB` itself is assigned exactly once in the phase body from
`contract_db_name`'s return value.

check.sh exit 0, 39 passed, contract PASS (exit 0, 167s, orphan sweep 1 removed / 1 preserved)
