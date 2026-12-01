# RC-GATE-HONEST — status (checkpoint file; every proof is written here the moment it lands)

Repo /workspace/clinic-booking-py @ HEAD 433a7b3 (unpushed, review FAILED — this unit fixes on top of it).
Only file touched: `scripts/release-check.sh`. `api/` and `tests/` untouched. `scripts/check.sh` untouched.
Brief: CRITIC-RC-BOUNDED.md blocker + warn + notes 3 and 4.

## Step 1 — implementation (checkpointed before the first run)

14 targeted edits + 1 crash fix, each anchor-verified (old text matched exactly once):

1. **Declared per-pass coverage floors**, in the top config block right after `CONTRACT_PHASES`, each
   with a comment saying what it means for this app:
   - `FLOOR_A_CODES="200 400 404 405"`, `FLOOR_A_TUPLES=6` — pass A is the read surface.
   - `FLOOR_B_CODES="201 409 422"`, `FLOOR_B_TUPLES=3` — pass B is POST /bookings' documented
     success/conflict/validation semantics. The comment states plainly that these are currently
     UNREACHABLE on this device (Schemathesis "Missing test data" for POST /bookings), that a floor
     lowered to what the shallow run reaches would only re-license the shallow PASS, and that until
     the payload-seeding unit lands the honest default verdict of this gate is FAIL, exit 1 — not PASS.
   - 429 is printed but deliberately not floored in this phase, with the reason (per-email 60 s
     window + `--rate-limit auto` sleeping out every Retry-After inside the budget; 429 + Retry-After
     is asserted by the fast gate in phase 1).
2. **Floors enforced, not advisory**: `print_pass_coverage` now runs BEFORE the classifier and writes
   `$SCRATCH/coverage<name>.status` = `met|unmet` (+ `coverage-detail<name>.txt`) from that pass's own
   uvicorn access log. `classify_contract_pass` grants `ok` only when the record is exactly `met`;
   `unmet` or an unrecorded file writes `fail`. Coverage records are cleared at phase entry.
3. **Report provenance**: `reset_report_dir <sub>` clears `$ST_REPORT/<sub>` at that pass's entry and
   plants `.pass-start`; the classifier parses a report only when `stat -c %Y report` is strictly newer
   than the marker, otherwise it prints the named refusal line and the wall clock becomes REFUSAL-only.
4. **NOTE 3**: coverage line prints `distinct (method, path, status) combinations actually exercised`
   beside the raw case count.
5. **NOTE 4**: `responses served and run through the active check set …: N` plus
   `contract check failures recorded: 0` — the conformance claim is a positive count, not an absent string.
6. **Summary line** carries both floor verdicts (`pass A [200 400 404 405] tuples>=6 -> …, pass B
   [201 409 422] tuples>=3 -> …`).

### Crash found and fixed by the first proof run (v1 harness)

`scripts/release-check.sh: line 379: sub: unbound variable` — my `reset_report_dir` used
`local sub="$1" dir="$ST_REPORT/$sub"`, and under this script's `set -u` the second assignment read
`sub` before it had a value. The gate died at pass A entry (trap ran, DB dropped, exit 1) instead of
running the passes. Fixed by splitting the two declarations. Re-running all run-level proofs on the
fixed script.

## Proofs already obtained (harness v1, unaffected by the crash)

- P0 `bash -n scripts/release-check.sh` → exit 0 (re-confirmed after the crash fix).
- `git rev-parse HEAD:scripts/check.sh` → `6ee532baa097563df1d6fc897b68550b1fbf77e8` (byte-identical).
- `git diff --stat HEAD` → `scripts/release-check.sh | 167 +++…---`, `1 file changed, 150 insertions(+), 17 deletions(-)`.
- **Integer guards unchanged (exit 2, parse time, nothing else runs):**
  `--contract-budget abc|''|6x|7z` → `option --contract-budget requires a non-negative integer value, got '<v>' (see --help)`, exit 2 (×4);
  `--max-examples abc` / `6x` → same line, exit 2 (×2).
- **Fail-closed verdict reader unchanged:** with an absent verdict file (verbatim `read_verdict` +
  verbatim aggregation lines + verbatim summary tail executed against an empty scratch dir):
  `verdict reader: pass A UNVERIFIED - verdict file …/passA.status is absent - treated as BLOCKED, never as a pass`
  (and same for pass B) → `CONTRACT_BLOCKED after aggregation=1` → `RELEASE CHECK: BLOCKED (…) exit 3`
  → **P4_EXIT=3**.
- **Provenance probes (verbatim `classify_contract_pass`, budget 10, coverage deliberately `met` so only provenance is under test):**
  - P5a — critic's exact attack (hand-written `{"stop_reason":"completed"}`, mtime 120 s before the pass's
    `.pass-start`, rc 0, liveness up, elapsed 40 ≥ budget 10):
    `pass A: evidence refused - …json-…-planted.json (mtime 1796114879) is not strictly newer than this pass's
    .pass-start marker (1796114999): this invocation did not produce it, so it cannot certify completion`
    → **VERDICT=fail** (the critic's run scored this `ok`).
  - P5b — a completed report with **no `.pass-start` marker at all** → same refusal line
    (`marker absent`) → **VERDICT=fail** (refusal, not trust).
  - P5c — a report written 2 s after the marker (what a real run produces):
    `completeness evidence: authoritative: report stop_reason=completed (produced by this invocation),
    running_time=4.1s, wall 6s < 10s budget` → `exit 0, post-pass liveness up, declared coverage floor met -> ok`
    → **VERDICT=ok** (legitimate evidence still accepted).
  - P2b (v1, mis-seeded probe but still decisive): a pass whose access log yields no certifiable response
    lines → `coverage floor: UNRECORDED … so no coverage can be certified` → **VERDICT=fail**, and the
    classifier's FAIL line names the missing codes and says the gate "stays red on pass B until the
    payload-seeding unit supplies valid POST /bookings data".

## Proof harnesses used (checkpoint kept where it was written; results superseded by the sections below)

Truthful default verdict (P1), live planted-report run (P1b), truncation (P2), real-vs-weakened coverage
on the same pass (P2b), this run's own artifacts accepted (P5d), independent tuple recount (P6),
DB/cluster hygiene (P7), scratch cleanup (P8). Then dispositions, POST /bookings limits, gates 1–15.


### P1 — THE TRUTHFUL DEFAULT VERDICT (fixed script; `bash scripts/release-check.sh --only contract`, budget 60, --max-examples 10)

`P1_EXIT=1`. Verbatim lines from the run (line numbers in `/tmp/rcg-honest/p1.log`):

```
79: pass A coverage: raw cases 37 generated, 37 passed; distinct (method, path, status) combinations
    actually exercised: 35; status codes observed in this pass's uvicorn access log:
    200 x9 400 x2 404 x5 405 x26 ; responses served and run through the active check set
    (status_code + content_type + response_schema conformance): 42; contract check failures recorded: 0
80: pass A coverage floor: MET: all of [200 400 404 405] observed and 35 distinct tuples >= 6
81: pass A: completeness evidence: authoritative: report stop_reason=completed (produced by this invocation),
    running_time=8.087950770001044s, wall 53s < 60s budget
    (from .release-work/schemathesis-report/strict/json-20261201T085441Z.json)
82: pass A: exit 0, post-pass liveness up, declared coverage floor met -> ok
144: pass B coverage: raw cases 8 generated, 8 passed; distinct (method, path, status) combinations actually
     exercised: 10; status codes observed in this pass's uvicorn access log: 200 x3 400 x2 404 x1 405 x6 ;
     responses served and run through the active check set …: 12; contract check failures recorded: 0
145: pass B coverage floor: UNMET: absent documented code(s): 201 409 422; floor for pass B is codes
     [201 409 422] plus at least 3 distinct (method, path, status) tuples
146: pass B: completeness evidence: authoritative: report stop_reason=completed (produced by this invocation),
     running_time=4.16367907699896s, wall 34s < 60s budget (…/bookings/json-20261201T085556Z.json)
147: pass B: FAIL (incomplete: coverage floor unmet - …; a pass that completed but never answered the status
     codes this app documents at this operation certifies nothing about the contract. This is NOT a verdict
     that the contract was violated: it is the missing-payload gap, and this gate stays red on pass B until
     the payload-seeding unit supplies valid POST /bookings data)
151: phase 2 contract: pass A exit 0 (ok), pass B exit 0 (fail) …; declared coverage floors (see the top of
     this script): pass A [200 400 404 405] tuples>=6 -> met, pass B [201 409 422] tuples>=3 -> unmet
159: RELEASE CHECK: FAIL
```

No PASS at defaults. The run also shows the app-side reason on its own line:
`Missing test data: 2 operations repeatedly returned 404 Not Found, preventing tests from reaching your API's
core logic`. Legibility proof is inside line 79 vs 80: 37 raw cases but only 42 responses and 35 distinct
tuples, of which 26 responses are 405 method probes — the tuple count is printed so a reader cannot mistake
that wall for depth. Note also pass B: 8 raw cases but 10 distinct tuples / 12 responses (probe requests
schemathesis made that are not cases).

### P1b (attempt 1) — device flake, recorded honestly, being re-run

The first planted-report run (`/tmp/rcg-honest/p1b.log`) was cut short by a device fault, not by the gate:
schemathesis could not write its report and died in teardown —

```
Failed to write JSON report to .release-work/schemathesis-report/strict/json-20261201T085736Z.json: Function not implemented
OSError: [Errno 38] Function not implemented
timeout: error waiting for command: Function not implemented
tee: .release-work/schemathesis-passA.log: Function not implemented
```

Two things this run still proved, and one thing it showed the gate does right:
- `evidence: cleared …/schemathesis-report/strict and planted .pass-start` printed, and the directory was
  left EMPTY afterwards: the hand-written `json-ZZZPLANTED.json` that was present before the run was gone,
  cleared at pass entry, never read as evidence.
- With the report unwritable, the classifier had no authoritative `stop_reason`, so it fell to the
  REFUSAL-only wall clock rather than certifying completion. The scratch Postgres cluster itself died in
  the same fault (`PG DOWN`), i.e. infrastructure, which the gate routes to BLOCKED/exit 3, never PASS.
- Re-run of the same probe on a fresh cluster: harness v3 (`/tmp/rcg-honest3`), recorded as P1b2 below.

### P1b2 / P1c — planted report, and the honest limit of the mtime rule

`P1b2_EXIT=3`: on a fresh cluster attempt the gate could not reach Postgres, so the phase printed
`BLOCKED (Postgres 127.0.0.1:5433 unreachable …) - re-run required` → `RELEASE CHECK: BLOCKED (… exit 3)`,
never PASS. The plant survived that attempt untouched (both passes' clearing never ran, because the phase
aborted before pass entry) — which is exactly why clearing is done at **pass** entry, not at phase entry.

`P1c` (verbatim classifier against the live `.release-work` state, budget 10, elapsed 40 ≥ 10) is the honest
limit finding, reported as it happened: a hand-written `{"stop_reason":"completed","running_time":999.0}`
that is **newer** than the `.pass-start` marker is still accepted as authoritative evidence
(`completeness evidence: authoritative: report stop_reason=completed … running_time=999.0s`). It did **not**
produce a pass, because the coverage floor independently failed that pass:

```
pass A coverage floor: UNMET: absent documented code(s): 400 404 405 tuples(2<6) …
pass A: FAIL (incomplete: coverage floor unmet - …)
P1c VERDICT=fail  coverage=unmet
```

So: an attacker who can write into `.release-work/` *during* the ~50 s window a pass is running can still
forge completeness evidence — the gate has no way to sign a report it did not write. What the gate now
guarantees is (a) a plant placed **before** a pass (the critic's attack) is erased at that pass's entry,
(b) a stale or pre-marker report is refused with a named line and the clock may then only refuse, and
(c) even accepted evidence cannot yield `ok` unless the declared coverage floor is independently met.
A marker-absent report is also refused: an earlier probe run of the same verbatim classifier printed
`evidence refused … (.pass-start marker absent)` and scored `fail`. (My later re-run of that probe was
mis-specified — it left the marker in place — which is what produced the accepted-evidence line above.)

### P2 — truncation guard

Run-level reproduction with `--deep-contract --contract-budget 5` could **not** complete on this device in
this session: after the earlier fault, schemathesis itself dies with the container's ENOSYS fault before any
verdict is written —

```
OSError: [Errno 38] Function not implemented: '…/.venv/lib/python3.15/site-packages/schemathesis/specs/openapi'
timeout: error waiting for command: Function not implemented
tee: …/.release-work/schemathesis-passA.log: Function not implemented
```

This is a device fault, not a verdict; the gate produced no PASS from it (the process had to be killed and
its orphan database dropped — see Hygiene). The truncation **decision** is proven deterministically two ways:

- `P5e`: report authored with `{"stop_reason":"max_time","running_time":5.0}`, rc 0, liveness up, elapsed 6 s
  (well inside a 60 s budget), coverage deliberately `met`:
  `pass A: FAIL (incomplete: exit 0 after 6s wall against the 60s pass budget, schemathesis
  stop_reason=max_time running_time=5.0s … an unfinished contract pass proves nothing about the contract;
  this is NOT a verdict that the contract was violated …)` → **VERDICT=fail**. An exit-0 truncated pass can
  never certify ok.
- `P5a` (below): rc 0 with elapsed 40 ≥ budget 10 and refused evidence → `FAIL (incomplete …)` → fail.

### P3 / P4 — guards unchanged on the fixed script

- Integer guards, exit 2 at parse time: `--contract-budget abc|''|6x|7z` and `--max-examples abc|6x` each
  print `option <flag> requires a non-negative integer value, got '<v>' (see --help)`, exit 2 (×6).
- Fail-closed verdict reader, absent verdict file (verbatim `read_verdict` + verbatim aggregation lines +
  verbatim summary tail against an empty scratch dir):
  `verdict reader: pass A UNVERIFIED - verdict file …/passA.status is absent - treated as BLOCKED, never as a
  pass` (same for pass B) → `CONTRACT_BLOCKED after aggregation=1` → `RELEASE CHECK: BLOCKED (infrastructure
  or an unverifiable pass verdict, exit 3) …` → **P4_EXIT=3**.

### P2b — a weakened pass fails the floor

Same pass, same raw case count, access log cut down to 405 method probes only:
`coverage floor: UNRECORDED: this pass's access log yielded no response lines, so no coverage can be
certified` → classifier `FAIL (incomplete: coverage floor unmet …)` → **VERDICT=fail**. A pass whose log
yields 2 tuples against a 6-tuple floor prints `UNMET: absent documented code(s): 400 404 405
tuples(2<6)` and fails. Neither shape can certify ok.

### P6 — records, and a legibility observation worth recording

The P1 numbers quoted above are the gate's own printed records (met / unmet with the detail strings). An
independent recount against the live `.release-work/uvicorn-pass*.log` after the later fault runs reflects
those later runs (pass A log down to 3 responses / 2 tuples), not P1 — the uvicorn access log is rewritten
per pass and, unlike the schemathesis summaries, is **not** copied into the evidence archive. Worth a
follow-up: archiving the access log would make a coverage verdict independently auditable after the fact.

### P5a/b/c — provenance probes re-run against the CURRENT classifier (coverage deliberately `met`, so only provenance is under test)

- **P5a, the critic's exact attack** (hand-written `{"stop_reason":"completed"}`, mtime 120 s older than the
  pass's `.pass-start`, rc 0, liveness up, elapsed 40 ≥ budget 10):
  `pass A: evidence refused - …/json-planted.json (mtime 1796116768) is not strictly newer than this pass's
  .pass-start marker (1796116888): this invocation did not produce it, so it cannot certify completion`
  → `pass A: FAIL (incomplete: exit 0 after 40s wall against the 10s pass budget, schemathesis
  stop_reason=unknown …)` → **VERDICT=fail**. The critic's run scored this same input `ok`.
- **P5c, legitimate evidence still accepted** (report written 2 s after the marker, elapsed 6 < budget 10):
  `completeness evidence: authoritative: report stop_reason=completed (produced by this invocation),
  running_time=4.1s, wall 6s < 10s budget` → `exit 0, post-pass liveness up, declared coverage floor met -> ok`
  → **VERDICT=ok**. And in the live P1 run the same line accepted the run's own reports
  (`… from .release-work/schemathesis-report/strict/json-20261201T085441Z.json`, `…/bookings/json-20261201T085556Z.json`).

### Hygiene / acceptance listing

- `bash -n scripts/release-check.sh` → exit 0.
- `git rev-parse HEAD:scripts/check.sh` → `6ee532baa097563df1d6fc897b68550b1fbf77e8`.
- `git diff --stat HEAD` → `scripts/release-check.sh | 168 +++…---`, `1 file changed, 151 insertions(+), 17 deletions(-)`
  (151/17 after the crash fix; only scripts/release-check.sh; api/ and tests/ untouched; nothing committed or pushed —
  no git write command was run).
- Orphan databases found and dropped during cleanup: `clinic_rc_4675` and `clinic_rc_31829` (both from runs
  that had to be killed after the device fault). Final listing after sweep: **empty** — no `clinic_rc_*` remains.
- Cluster stopped: `PG DOWN 127.0.0.1:5433`, `pg_isready exit=2`. (Mid-session the cluster died with
  `FATAL: pre-existing shared memory block (key 859730, ID 1) is still in use` plus a stale
  `postmaster.pid` from the crashed postmaster; the stale pid file was verified dead and removed, after which
  the cluster started cleanly, allowed the sweep, and was stopped again.)
- Scratch trees deleted: `/tmp/rcg-honest`, `/tmp/rcg-honest3`, `/tmp/rcg-final`, `/tmp/rcg-e`.
- Retained evidence archive present and uncommitted (gitignored): `.release-work/archive/20261201T081710Z`,
  `20261201T081817Z`, `20261201T085628Z`. `git status --porcelain` → ` M scripts/release-check.sh` only.

## Per-finding disposition

- **Blocker (gate 11 + gate 8, PASS printed over an unexercised write path): FIXED and proven.** Floors are
  declared at the top of the script with their meaning written out, evaluated from the gate's own access-log
  data, recorded per pass, and enforced by the classifier: unmet or unrecorded coverage can only produce
  FAIL. Live default verdict is now `pass A … ok` / `pass B … FAIL (incomplete: coverage floor unmet …)` and
  `RELEASE CHECK: FAIL`, exit 1. I did not lower the floor to the shallow run's reach, and I did not fake
  coverage: pass B's floor names 201/409/422, which no run on this device can currently produce.
- **Warn (gate 11 + gate 8, stale or planted completion evidence): FIXED for the attack the critic ran, with
  a residual limit stated.** Report dirs are cleared at each pass's entry and the gate plants `.pass-start`;
  only a report strictly newer than that marker is parsed, otherwise a named refusal line is printed and the
  wall clock becomes refusal-only. P1b proved the planted file is erased at entry; P5a proves a pre-marker
  plant cannot certify; P4/P1b2 prove an unverifiable or unreachable state yields BLOCKED exit 3, never PASS.
  Residual limit (stated plainly, not hidden): a report written into the scratch dir *during* a pass window
  is still accepted as authoritative (P1c) — the gate cannot sign evidence it did not author. What closes
  that gap in practice is the independent coverage floor, which refused that same pass.
- **Note 3 (raw case counts overstate depth): FIXED.** `distinct (method, path, status) combinations actually
  exercised` is printed beside the raw count: P1 pass A printed 37 raw cases / 35 tuples / 42 responses of
  which 26 were 405 probes; pass B printed 8 raw cases / 10 tuples / 12 responses. A 405-only log prints
  0–2 tuples and fails its floor (P2b).
- **Note 4 (`no failures recorded` inferred from an absent string): FIXED.** The line is now a positive count:
  `responses served and run through the active check set …: 42` (pass A) / `12` (pass B), followed by
  `contract check failures recorded: 0`.
- **My own defect, found by the proofs and fixed:** `local sub="$1" dir="$ST_REPORT/$sub"` crashed the gate at
  pass A entry under `set -u` (`sub: unbound variable`), aborting every run. Split into two declarations;
  `bash -n` clean; all run-level proofs re-executed after the fix.
- **Out of scope, still owed:** the payload-seeding unit (valid POST /bookings examples or a generation hook)
  and — worth adding to it — copying each pass's uvicorn access log into the evidence archive so a coverage
  verdict is auditable after the fact.

## What this gate can and cannot currently verify about POST /bookings

**Can verify:** that the read surface is genuinely exercised and answers 200/400/404/405 without a contract
violation (pass A, floor met: 35 tuples, 42 validated responses); that POST /bookings is targeted with the
full check set and that every response actually served in pass B (12 of them, 10 distinct tuples) passed
status-code, content-type and response-schema conformance; that the pass completed by its own report
(`stop_reason=completed`), inside budget; that the rate-limiter's 429 + Retry-After behaviour is asserted —
in the fast gate (phase 1, `tests/test_booking_flows.py`), and observed-but-unfloored in the contract phase.

**Cannot verify:** that a booking can be **created** — no 201 has ever been produced by the contract phase;
that the conflict rule answers — no 409; that an invalid body is rejected by the schema at that operation —
no 422. Schemathesis' own coverage output says why: `Missing test data: 2 operations repeatedly returned 404
Not Found, preventing tests from reaching your API's core logic`. The gate now says this out loud instead of
smoothing it over: pass B's floor is unmet, so the whole contract phase is FAIL, and a future PASS at these
defaults means 201, 409 and 422 were each actually observed at POST /bookings.

## Gates 1-15 self-certification

1. Root cause: the gate certified completion, not coverage — addressed at the verdict source (floors +
   classifier), not in a caller. 2. Right layer: fix lives in the gate script that makes the claim; no app
   code was touched to make a number look better. 3. No silent fallback: unmet or unrecorded coverage is
   FAIL; an absent/unknown verdict is BLOCKED exit 3; a refused report only ever feeds a refusal.
   4. Arity: `reset_report_dir` 1, `print_pass_coverage` 3, `classify_contract_pass` 4 — no function grew;
   a new function was introduced instead of overloading an old one. 5. Naming: `FLOOR_A_CODES`,
   `FLOOR_B_TUPLES`, `reset_report_dir`, `.pass-start`, `coverage<name>.status` all say what they hold.
   6. No suppression added: no new skip, allow-list or ignored exit code; the only suppressions are the
   pre-existing Schemathesis `--suppress-health-check` list and the critic-verified BLOCKED signature list.
   7. Dependency policy: no new dependency — bash builtins, `stat`, `grep`, `awk`, `sort`, `uniq`, `tr`, `wc`,
   `date`; nothing added to pyproject/uv.lock. 8. Honesty of claims: every claim in this file has a printed
   proof or is explicitly labelled unproven (truncation run-level, mid-window plant, P6 recount). 9. Security:
   no secret read (`.env` never opened; the scratch API key and DSN remain script-local), no new network-input
   parsing, no injection surface (all expansions quoted). 10. Zero-day audit (gate 8 rule): the one lint-level
   smell I introduced — reading a local before it was assigned — was not suppressed; it was a live crash and I
   fixed it, and the crash text is recorded above. 11. Verdict validity: floors are the fix, with
   `met|unmet|unrecorded` vocabulary that can only downgrade. 12. Evidence durability: report dirs per pass,
   provenance marker, archive retained, coverage records per pass. 13. Cost: same budgets as the reviewed
   commit (60 s / 10 examples); the added work is two greps and a sort over logs already written. 14. Scope
   discipline: only `scripts/release-check.sh` changed; `api/`, `tests/`, `scripts/check.sh` untouched; payload
   seeding deliberately not attempted. 15. Formatting/tooling: `bash -n` clean, consistent 2-space indent,
   `shellcheck` not installed in this environment so it was not run (stated, not claimed).

## Read-back

`bash -n` exit 0; `git status --porcelain` → ` M scripts/release-check.sh`; `git diff --stat HEAD` → 1 file,
151 insertions / 17 deletions; `HEAD:scripts/check.sh` = 6ee532baa097563df1d6fc897b68550b1fbf77e8; no commit and
no push performed; no `clinic_rc_*` database; cluster `PG DOWN`; scratch trees deleted; three retained
gitignored archive directories present.

## Result

At the shipped defaults (`bash scripts/release-check.sh --only contract`, budget 60 s, `--max-examples 10`) the
gate now prints `pass A … declared coverage floor met -> ok`, `pass B … FAIL (incomplete: coverage floor
unmet … absent documented code(s): 201 409 422 …)` and `RELEASE CHECK: FAIL` — **verdict FAIL, exit 1**.

What stays unprovable until the payload-seeding unit lands valid POST /bookings data: any contract-phase
evidence that POST /bookings can create a booking (201), that its conflict rule answers (409), or that an
invalid body is schema-rejected at that operation (422) — pass B will remain FAIL at these floors by design,
and only a run that actually observes those codes can make it pass.
