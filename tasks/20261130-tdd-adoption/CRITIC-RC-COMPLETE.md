# CRITIC — RC-COMPLETE: per-pass wall clock + schemathesis stop_reason completeness rule

Repo: /workspace/clinic-booking-py @ 500eb9b (local HEAD, one commit ahead of origin/master, not pushed).
Diff: `scripts/release-check.sh` only, +40/-5. `scripts/check.sh` blob 6ee532baa097563df1d6fc897b68550b1fbf77e8
(== 6ee532ba, byte-identical); `api/`, `tests/`, `scripts/check.sh` untouched in this commit (git diff --stat
empty). `bash -n` clean. `.env` never read. No git write commands run. Blind: builder identity not considered;
judged only artefacts, the shipped script, and the claims in RC-COMPLETE-STATUS.md.

## Verdict: PASS-with-notes

The blocker from CRITIC-RC-FIX2 finding 1 is fixed and independently proven live: a rc-0 contract pass that
consumed its budget is now `FAIL (incomplete)` and the gate exits 1 with no PASS line. The completeness marker
is read from the pass's own JSON report, not from a tee'd log, and a missing report cannot certify completion.
Two residual issues are recorded: the wall-clock OR-rule is biased by 8-12 s of harness overhead (fail-closed
direction, so no false PASS, but it can block a genuinely completed pass at a tight budget), and the 39-report
survey that backs the history claim was deleted by the unit's own hygiene and cannot be re-inspected (in-kind
corroboration survives and is sufficient for the user's "do not re-verify history" ruling).

## Verification table

| # | Check | Command / method | Result |
|---|---|---|---|
| 1 | History claim: every real pass ended `stop_reason=max_time` | searched /workspace for surviving schemathesis reports | **No report JSON survives** — `.release-work` (incl. all 39 reports) was deleted at cleanup; only schemathesis' internal crash cache remains. Survey count (39/39) **unverifiable**; marked builder-claimed |
| 2 | History claim: old PASS lines were truncated passes | read `/workspace/rcfix2_trunc.log` (surviving artefact, 5 s budget, pre-fix binary behaviour) | `2 warnings in 5.02s`, `pass A: exit 0 ... -> ok`, `pass B: ... -> ok`, `RELEASE CHECK: PASS`, `TRUNC_EXIT=0` — **previous PASS verdicts did certify truncated passes**. Confirmed |
| 3 | Recorded default-budget run (207 s; 60.03/60.05) | read `/workspace/rcc_normal2.log` | both passes `FAIL (incomplete: ... 75s/79s vs 60s)`, `RELEASE CHECK: FAIL`, `NORMAL2_EXIT=1`, `stop_reason=max_time` — builder artefact, in-kind corroborated by row 5 |
| 4 | Rule, live decisive case | `pg-local.sh ensure` + `bash scripts/release-check.sh --only contract --contract-budget 5` (in one invocation) | **LIVE_EXIT=1**; `pass A: FAIL (incomplete: exit 0 after 17s wall against the 5s pass budget, schemathesis stop_reason=max_time running_time=5.034659769000427s from .../json-20261201T063422Z.json)`; `pass B: FAIL (... 13s ... 5.030356231000042s ...)`; summary `RELEASE CHECK: FAIL`; **no PASS line anywhere**. Independently reproduced, matches the builder's claimed output |
| 5 | Per-pass (not per-phase) timers | source lines 144, 624/631/634, 653/660/663; live run A=17s B=13s (builder: 5→17/13, re-run 13/12, 60→75/79) | distinct per-pass values every run; `T_A0`/`T_B0` wrap only their own schemathesis invocation, no phase timer. Confirmed |
| 6 | Marker is the pass's own report | source `classify_contract_pass` + live evidence line quoting `$ST_REPORT/strict/json-<ts>.json` that this run wrote | reads `stop_reason` and `running_time` from the newest JSON in this run's report dir; no log-marker invention. Confirmed |
| 7 | Missing/unparseable report cannot default to completed | source: `report="$(ls -1t ... | head -1)"`, empty → `stop_reason=""`; `truncated` = elapsed>=budget OR stop_reason==max_time | empty report leaves `truncated` to the wall clock, which still flags truncation because truncation requires consuming `--max-time` == budget (measured 17 s wall against a 5 s cap). Confirmed |
| 8 | `failure_limit` is a legitimate completion | source: only `stop_reason = max_time` sets truncated; `failure_limit` falls through to the ok branch and is printed in the evidence line | not silently failed; and rc!=0 still routes real failures to the violation branch, so `failure_limit` cannot print PASS. Confirmed |
| 9 | Signal precedence at the boundary | source lines: `if elapsed >= BUDGET -> truncated=1` then `if stop_reason = max_time -> truncated=1` then `if rc==0 && truncated -> FAIL` | **wall clock wins even when the report says `completed`**. Deliberate, fail-closed, but see finding 1 |
| 10 | No regression of the 00c5a0b fail-closed reader | verbatim `read_verdict` extracted from the shipped file and sourced against planted verdict files | `ok`→rc=0 `ok`; absent→rc=1 `UNVERIFIED ... absent - treated as BLOCKED`+`blocked`; `garbage`→rc=1 `UNVERIFIED ... unknown value ...`+`blocked`; `ok\0bad`→rc=1 NUL warning + `UNVERIFIED`+`blocked`; `fail`→rc=0 `fail`; `blocked`→rc=0 `blocked`. Unchanged, no hunk touches it |
| 11 | Exit semantics intact | live run + logs | incomplete→fail→OVERALL=1→exit 1; UNVERIFIED→blocked→exit 3 (row 10); ok→PASS. Confirmed for the fail path live, the blocked path at function level |
| 12 | `scripts/check.sh` untouched | `git hash-object scripts/check.sh` | 6ee532baa097563df1d6fc897b68550b1fbf77e8 — PASS |
| 13 | Hygiene (mine) | same-invocation `pg-local.sh ensure`; post-run `*_rc_*` listing; `pg-local.sh stop`; `.release-work` removed | gate dropped its own `clinic_rc_32354` (1 "dropped per-invocation" line); 0 `*_rc_*` rows after; cluster stopped; scratch tree gone |
| 14 | Gate 15 (TypeScript) | explicit N/A — the diff is bash; no TS config/file in scope | N/A |
| 15 | Gates 1-7, 10-15 (static) | source read of the 45-line diff | 1: one decision in one classifier. 4: guard present (`-n "$elapsed"`). 5: no duplicated block. 6: no new hardcoded config. 8: no suppression added; no silent catch. Dependency policy: no new dependency (`date`/`sed`/`ls` only) |

All rows not marked builder-claimed were run by me in this review. Rows 1 and 3 are the only builder-dependent
claims; row 2 and my own live run (row 4) supply the load-bearing part of the history claim independently.

## Findings

1. **warn — gate 11 (verdict validity), correctness panel — FIX (next unit; not a blocker here).**
   Precedence is `truncated = (elapsed >= budget) OR (stop_reason == max_time)`, evaluated in that order, so a
   report that says `stop_reason: completed` is still overruled by wall clock. The wall clock covers the whole
   invocation (~8-12 s of specification load/coverage overhead outside `--max-time` on this device: 17 s and 13 s
   wall against a 5 s cap, 75 s/79 s against 60 s), so a pass that genuinely completes at a running_time inside
   ~10 s of the budget is mislabelled incomplete. Direction is fail-closed — it can never certify a truncated
   pass — which is why this is not a blocker against the spec's done criteria; but at any budget the device can
   actually reach, a completed pass may be permanently unprintable. Required: make a parseable
   `stop_reason ∈ {completed, failure_limit}` authoritative, with the wall clock as the fallback only when the
   report is absent/unreadable (or when elapsed >= budget + a stated overhead margin). Do not do both as an OR.

2. **note — gate 8 (honesty/evidence), test-value panel — FIX (archive reports in future runs).**
   The 39-report survey is the sole evidence for "every real pass, including every PASS, ended at max_time", and
   the unit's cleanup deleted `.release-work` including all 39 JSON reports. No report survives anywhere on disk,
   so the exact 39/39 count cannot be checked by any later reviewer. The claim is nevertheless sound in kind:
   `/workspace/rcfix2_trunc.log` shows a pre-fix `RELEASE CHECK: PASS` whose passes ended at 5.02 s against a 5 s
   cap, and my live run shows `stop_reason=max_time running_time=5.03` at the same budget. Next time: copy the
   report JSONs to a kept artefact dir before cleanup.

3. **note — gate 4 / correctness, lookahead panel — no action this unit.**
   `[ "$elapsed" -ge "$CONTRACT_BUDGET" ]` assumes `--contract-budget` is numeric; no validation of that flag was
   seen in the diff and it is not exercised here. A non-numeric value would make this comparison and the outer
   `timeout $(( CONTRACT_BUDGET + 30 ))` both degenerate. Cheap guard: reject a non-integer budget at argument
   parsing with a BLOCKED-style message. Not a defect of the shipped behaviour at any numeric budget.

4. **note — gate 1 / design — justified, no action.** `classify_contract_pass` grew to arity 4 and now does
   liveness + report extraction + arithmetic, but it remains one decision (is this pass a pass?) with one call
   site per pass; splitting the report read into its own helper may be worth it only once the precedence in
   finding 1 is rewritten.

## Rebuttals

None received in this round. The intake was CRITIC-RC-FIX2 finding 1 (a warn-class condition on trusting the
PASS line); this unit implements exactly that finding and adds the observed report marker the prior review said
could not be invented for the tee'd log.

## Ruling on the next step (user-authorised options a/b)

- **Default for the on-device gate: (a) bound fuzzing so a pass genuinely completes inside a ~60 s budget.**
  `--max-examples 30/15` per operation is still enough to consume the whole 60 s (1013 cases in 60.03 s in the
  recorded run), so a lower raw count alone is a token bound. A `--max-examples` bound must preserve, per
  operation: every documented status code exercised (bookings 201/400/404/409/422/429; slots 200/404/422; reset
  204/405), schema conformance on a success response for each documented status code, and mutation of required
  path/query/body fields — i.e. coverage of the documented status-code and response-schema surface, not a case
  count. (b) `--contract-budget` up to ~600 s is the right **opt-in** for an idle device (deep run), never the
  default: 2 passes × 10 min blocks the gate for 20+ min on a phone.
- **What the gate must print** for a bounded-but-complete pass to be distinguishable from a truncated one: the
  pass's own `stop_reason`, `running_time`, and wall clock against the budget (already printed), plus the
  generated/passed case count and the observed documented-status-code coverage, and PASS only when both passes
  report `stop_reason ∈ {completed, failure_limit}` AND wall clock < budget. A `completed` pass at a low case
  count must still show its coverage, or it is indistinguishable from a token run.

## Explicit answer

Can `RELEASE CHECK: PASS` now be read as "the contract phase completed"? **Only in the negative sense: a truncated
pass can no longer produce that line (proven live at `--contract-budget 5`, exit 1, no PASS).** On this device the
line is currently unreachable at the default budget — every measured pass ends `stop_reason=max_time` — so the
gate is truthful and red. For a completing pass to be achievable, the fuzzing phase must be bounded by
case/coverage count (default, ~60 s) with the report's `stop_reason=completed` as the authoritative completion
signal and wall clock demoted to fallback; a ~600 s budget stays available as an explicit idle-device option.

Verdict: PASS-with-notes. The RC-FIX2 finding-1 blocker is fixed and independently reproduced; the completeness
marker is evidence-based (the pass's own report) and cannot default to completed; the fail-closed reader,
aggregation and exit codes are unchanged and re-proven; `scripts/check.sh`, `api/` and `tests/` are untouched; my
postgres database, cluster and scratch tree are cleaned up. Residual: the wall-clock OR-rule's ~10 s overhead bias
(finding 1, fail-closed, FIX in the next unit) and the deleted 39-report evidence set (finding 2).
