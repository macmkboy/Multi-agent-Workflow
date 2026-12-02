# RC-GATE-HONEST4 — status (incremental checkpoint)

Repo: /workspace/clinic-booking-py @ HEAD 4e4e592 (parent 018c81e). No commit, no push.
Intake: CRITIC-RC-GATE-HONEST3.md (verdict FAIL: 1 blocker, 2 warns, 1 disclosed residual).
Scope: comment / reason-text only in scripts/release-check.sh. Corroboration logic, the absolute floors, the tolerance bound and pass-B behaviour are untouched.

## Finding 1 — BLOCKER: residual origin wording in the marker comments -> FIX

Diff (git diff -U1 scripts/release-check.sh):

    @@ -1132,3 +1132,3 @@
             echo "pass A (strict, all operations except POST /reset and POST /bookings):"
    -        reset_report_dir strict   # gate 11 (RC-GATE-HONEST): this pass's report tree starts empty, marker planted for provenance
    +        reset_report_dir strict   # gate 11 (RC-GATE-HONEST): this pass's report tree starts empty; the .pass-start marker planted here is a freshness window filter, not provenance
    @@ -1165,3 +1165,3 @@
             echo "pass B (POST /bookings only, full check set: 429 is documented, so status_code_conformance applies):"
    -        reset_report_dir bookings   # gate 11 (RC-GATE-HONEST): this pass's report tree starts empty, marker planted for provenance
    +        reset_report_dir bookings   # gate 11 (RC-GATE-HONEST): this pass's report tree starts empty; the .pass-start marker planted here is a freshness window filter, not provenance
    @@ -1201,3 +1201,3 @@
    -        if git check-ignore -q "$SCRATCH" 2>/dev/null; then echo "archive provenance: ..."; else echo "archive provenance: WARNING - $SCRATCH is NOT gitignored"; fi
    +        if git check-ignore -q "$SCRATCH" 2>/dev/null; then echo "archive hygiene: git check-ignore confirms $SCRATCH is ignored - nothing generated is committed"; else echo "archive hygiene: WARNING - $SCRATCH is NOT gitignored"; fi

bash -n scripts/release-check.sh -> clean (rc 0). Wording now matches the file's own :655 ("It is a WINDOW filter, not provenance").

### Full-script grep -n -iE 'provenance|origin' after the edits (14 hits; every one either explicitly disclaims provenance or is a header cost-of-fabrication / never-proves-origin statement)

- 141  header: "What it CANNOT certify: PROVENANCE. Every report file is written on this filesystem by the ..."
- 148  header: "A genuine provenance barrier (a location only the pass itself can write, or a source the writer cannot observe in time) is a separate unit and is not faked here."
- 425  reset_report_dir header: "... can only test consistency, never origin."
- 432  printed echo: "... a report written after it is treated as corroboration material only, never as proof of origin"
- 437  snapshot header: "the copy's own mtime ... not against the original file" (the word 'original', no claim)
- 439  snapshot header: "never treated as evidence of origin; only the statistics inside it are checked."
- 480  corroboration header: "WHAT IT CANNOT CERTIFY: provenance - the report is a file in this same user's filesystem ..."
- 483  corroboration header: "Nothing here proves who wrote the file, and no message below claims origin. Making fabrication more expensive is a side effect, not the deliverable."
- 655  classifier snapshot comment: "It is a WINDOW filter, not provenance: mtime on a same-user filesystem is not authority ..."
- 699  evidence_kind text: "... corroborated against this invocation's access log, and corroboration never proves origin)"
- 724  classifier comment: "Corroboration is consistency only - it is not, and is never printed as, a provenance claim."
- 1133 NEW: "the .pass-start marker planted here is a freshness window filter, not provenance"
- 1166 NEW: "the .pass-start marker planted here is a freshness window filter, not provenance"
- 1190 R_CONTRACT summary: "... the gate claims consistency, never origin ..."

Residual-claim probe grep -nE 'produced by this invocation|authoritative|proof of origin|proves origin|claims? origin' -> only 432, 483, 699, all in the negative form. 'archive provenance' now appears 0 times; 'produced by this invocation' 0 times; 'authoritative' 0 times. No line implies the gate knows a report was produced by this invocation.

## Finding 2 — WARN: sub-floor breach was printed as self-contradiction -> FIX

Report-side floor check moved out of the `reason` accumulator into its own refusal branch
(`corroborate_completion`, now :608-636). Verdict logic is unchanged: the same `[ "$generated" -lt "$CORROBORATION_MIN_REPORT_CASES" ]` test, same `record_uncorroborated`, same
`uncorroborated` status file, same detail line, same `return 1`, same final `CORROBORATED` line.
Only the human-readable reason differs.

    -  reason=""
    -  if [ "$generated" -lt "$CORROBORATION_MIN_REPORT_CASES" ]; then
    -    reason="$reason generated(${generated}<${CORROBORATION_MIN_REPORT_CASES})"
    -  fi
    +  # reason now collects ONLY genuine internal-inconsistency clauses. The report-side absolute
    +  # floor is a different kind of refusal and is printed as such further down (RC-GATE-HONEST4,
    +  # critic finding 2): a shallow pass must never be quoted as a report that contradicts itself.
    +  reason=""
       ... (unchanged: operations / valid-rate ops / valid-rate cases / failure-count clauses) ...
       if [ -n "$reason" ]; then
         record_uncorroborated ... "the report's own statistics are mutually inconsistent (${reason# }) ..."
         return 1
       fi
    +  # Absolute report-side floor, its own reason (RC-GATE-HONEST4, critic finding 2): a generated
    +  # total below CORROBORATION_MIN_REPORT_CASES is a FLOOR MISS - the pass was too shallow to
    +  # certify anything - and it is not a claim that the report contradicts itself. The verdict
    +  # (UNCORROBORATED), the recorded status file and the detail line are unchanged; only the
    +  # human-readable reason differs. Genuine self-contradiction is reported by the block above.
    +  if [ "$generated" -lt "$CORROBORATION_MIN_REPORT_CASES" ]; then
    +    record_uncorroborated "$name" "$detail" "report generated=${generated} is below the absolute floor CORROBORATION_MIN_REPORT_CASES=${CORROBORATION_MIN_REPORT_CASES} - this pass produced too few cases to corroborate anything; this is a floor miss, not a self-contradiction"
    +    return 1
    +  fi

Behaviour-equivalence note: before, a generated<5 report produced `reason=" generated(3<5)"` and
so fell into the inconsistency branch. Now the identical condition produces the floor message.
The only report shape whose *text* changes in two ways is one that breaches the floor AND is also
internally inconsistent: it now prints the genuine inconsistency clauses (the floor clause is no
longer concatenated into a "mutually inconsistent" list), and the verdict is UNCORROBORATED in
both readings. No report that corroborated before can corroborate differently now, and none that
was refused can now pass.

## Finding 3 — WARN: one-sided tolerance asymmetry undocumented -> FIX (bound untouched)

Three documentation sites; the condition line is byte-identical.

Inline comment :641-649 (check itself on :650, new reason on :651):

    +  # Rule 4 - cross-source consistency, bound UNCHANGED: log responses must lie in
    +  # [generated, generated*3+10]. The band is deliberately ONE-SIDED on the low end
    +  # (RC-GATE-HONEST4, critic finding 3): when this pass's access log holds FEWER responses than
    +  # the report's generated cases - a genuine 37-case pass whose log shows 20 responses, say
    +  # because cases were filtered before the request or log lines were lost - the pass is refused.
    +  # That can refuse an honest pass; it can never admit a dishonest one, so the asymmetry is
    +  # accepted conservatism, not a bug: this bound only ever produces a FAIL, never a false PASS.
    +  # Loosening the lower side is NOT authorised in this unit - the lower bound is exactly what
    +  # stops a report from claiming more cases than the recorded traffic could support.
       if [ "$log_responses" -lt "$generated" ] || [ "$log_responses" -gt $(( generated * 3 + 10 )) ]; then

Function header rule list (:478-482) and top header "Consequence for verdicts" (:151-155) each
got the same statement, and the printed reason now names the asymmetry:

    -  "... do not agree with the independently collected uvicorn access log beyond the documented tolerance"
    +  "... do not agree with the independently collected uvicorn access log beyond the documented tolerance log in [generated, generated*3+10] (log=${log_responses} generated=${generated}) - the low side refuses on purpose: a log holding FEWER responses than the report's cases is refused rather than trusted, which can cost an honest pass a PASS but can never grant a dishonest one; loosening this bound is not authorised"

## Finding 4 — copy-of-L residual -> left as-is (REBUT as a change request; already correctly disclaimed)

No edit. The header states it (":141-147 a writer willing to compose a complete, internally
consistent report - copying the live log count into its own statistics - satisfies every completion
rule") and the corroborated line repeats it ("this says NOTHING about who wrote the report"). The
critic itself accepted this position. The provenance barrier remains the named separate unit.

## Verification

- `bash -n scripts/release-check.sh` -> rc 0 (clean), before and after every edit.
- `git diff --name-only` -> `scripts/release-check.sh` only. `git diff --stat` -> 33 insertions / 9 deletions, all comment text or reason text. Floors `CORROBORATION_MIN_REPORT_CASES=5` (:248) and `CORROBORATION_MIN_LOG=6` (:249) unchanged; tolerance condition `[ "$log_responses" -lt "$generated" ] || [ "$log_responses" -gt $(( generated * 3 + 10 )) ]` (:650) byte-identical; pass-B block and its coverage floors untouched; `record_uncorroborated` / `report_statistics` bodies untouched.
- `scripts/check.sh` byte-identical: `md5sum` = `11ad3676b707065ddc5e8279d5fc4ac4` (verified after the edits).
- No test asserts on the wording that changed: `grep -rn "mutually inconsistent|corroborat" --include='*.py'` over the repo returns only unrelated `.claude/`/`.opencode/` skill documents.
- Cluster NOT started, bound or stopped. `pg_isready -h 127.0.0.1 -p 5433` -> "127.0.0.1:5433 - no response", rc 2. The cluster-based default live battery and therefore `scripts/check.sh` end-to-end remain UNVERIFIED at this HEAD - recorded honestly, not claimed. The live pass-B `201/409/422` redness was not re-run here; pass-B code is unmodified, so its behaviour is unchanged by inspection only.

### Isolated helper battery (no cluster)

Harness: `/tmp/rc-h4/harness.sh` = preamble (`SCRATCH=/tmp/rc-h4/scratch`, `CORROBORATION_MIN_REPORT_CASES=5`, `CORROBORATION_MIN_LOG=6`) plus source lines 491-568 (`report_statistics`), 570-657 (`corroborate_completion`), 659-666 (`record_uncorroborated`) extracted verbatim. Verified: `diff` of the extracted block against those source ranges -> empty ("extraction byte-identical to source lines 491-666"); `bash -n` on the harness -> rc 0. Access logs are plain uvicorn lines `"POST /bookings HTTP/1.1" 201` (20 / 15 / 8 / 4 lines).

CASE 1 - single-number plant (generated=20 copied from a 20-response log, no other statistics):
    corroboration: UNCORROBORATED - independently collected uvicorn responses=20 (floors: generated>=5, log>=6) - report snapshot /tmp/rc-h4/r1.json does not carry the statistic block a genuine run produces (absent or not a plain integer: operations_total operations_selected operations_tested with_failures unique_failures valid_rates failures running_time) - there is nothing inside the report to cross-check against the independently collected uvicorn access log
    rc=1 status=uncorroborated                                            -> EXPECTED, verdict unchanged

CASE 2 - generated=3, every other statistic consistent, 8-response log (>= floor 6):
    corroboration: UNCORROBORATED - report statistics (generated=3 ops tested/selected/total=2/3/4 valid-rate ops/cases=2/2 with/unique failures=1/1 failures listed=1) vs independently collected uvicorn responses=8 (floors: generated>=5, log>=6) (tolerance: log in [generated, generated*3+10]) - report generated=3 is below the absolute floor CORROBORATION_MIN_REPORT_CASES=5 - this pass produced too few cases to corroborate anything; this is a floor miss, not a self-contradiction
    rc=1 status=uncorroborated                                            -> NEW sub-floor reason; grep of this case's output for "mutually inconsistent" = 0 hits (was the old wording)

CASE 3 - genuine internally consistent block (generated=12, 15 responses):
    corroboration: CORROBORATED - report statistics (generated=12 ops tested/selected/total=12/12/14 valid-rate ops/cases=3/12 with/unique failures=2/2 failures listed=2) vs independently collected uvicorn responses=15 (floors: generated>=5, log>=6) (tolerance: log in [generated, generated*3+10]) - the report's statistics are mutually consistent and consistent with the access log this invocation collected; this says NOTHING about who wrote the report (see COMPLETION EVIDENCE in the header)
    rc=0 status=corroborated                                              -> EXPECTED; the origin disclaimer on the accepted line is intact

CASE 4 - genuine pass-A style report generated=37 vs a 20-response access log:
    corroboration: UNCORROBORATED - report statistics (generated=37 ops tested/selected/total=37/37/40 valid-rate ops/cases=4/36 with/unique failures=1/1 failures listed=1) vs independently collected uvicorn responses=20 (floors: generated>=5, log>=6) (tolerance: log in [generated, generated*3+10]) - the report's statistics do not agree with the independently collected uvicorn access log beyond the documented tolerance log in [generated, generated*3+10] (log=20 generated=37) - the low side refuses on purpose: a log holding FEWER responses than the report's cases is refused rather than trusted, which can cost an honest pass a PASS but can never grant a dishonest one; loosening this bound is not authorised
    rc=1 status=uncorroborated                                            -> asymmetry now stated in the printed reason

CONTROL A - generated=10 but self-contradicting (ops selected>tested, valid_cases>generated, with_failures<unique_failures):
    ... - the report's own statistics are mutually inconsistent (operations(total>=selected>=tested>=1 violated at 10/12/11) valid-rate cases(14 outside 1..10) failure counts(with_failures<unique_failures or 1 listed < 4)) - ...
    rc=1 status=uncorroborated                                            -> genuine inconsistency still uses the inconsistency wording, with NO floor clause inside it

CONTROL B - internally consistent generated=12 report vs a 4-response log:
    ... - this pass's access log holds 4 response(s), below the absolute floor of 6 - a pass that served almost no traffic certifies nothing, whatever its report claims
    rc=1 status=uncorroborated                                            -> log-side floor reason unchanged

## Closing

Blocker (finding 1) closed: no comment, echo or summary line in `scripts/release-check.sh` now implies the gate knows a report was produced by this invocation. Both `reset_report_dir` call sites read "the .pass-start marker planted here is a freshness window filter, not provenance", matching the file's own :655 and the `reset_report_dir` header (:418-425); the git-ignore line is now "archive hygiene". The 14 surviving `provenance|origin` hits are all disclaimers or the header's cost-of-fabrication statements.
Warn 2 closed: a report-side sub-floor breach is refused with its own reason ("report generated=N is below the absolute floor CORROBORATION_MIN_REPORT_CASES=5 ... floor miss, not a self-contradiction"); genuine self-contradiction keeps the "mutually inconsistent" reason with the floor clause removed from it.
Warn 3 closed: the one-sided `[generated, generated*3+10]` asymmetry is documented at three sites and named in the printed refusal. The bound itself is byte-identical.
Finding 4 unchanged by instruction: the copy-of-L residual remains disclosed in the header and on the corroborated line.

Open, not closable in this environment: the repo done-gate `scripts/check.sh` could not be run end-to-end because the scratch Postgres on 5433 is unrecoverable (`pg_isready` rc 2, no response) and the cluster-based default battery is out of scope for this unit. The non-DB halves of the gate are green here (`ruff check` rc 0, `ruff format --check` rc 0, 17 files already formatted); `pytest` (check.sh step 4) and the live contract phase therefore remain UNVERIFIED at HEAD `4e4e592` + these edits. Honest record: this unit's verification is the isolated helper battery plus static analysis, not a live pass.

## Gate self-cert (1-15)

1. Single responsibility — PASS. `corroborate_completion` still does one thing (decide corroboration); the new branch is another guard in that same decision, no new concern introduced.
2. Flat logic — PASS. Only guard clauses with early `return 1`; nesting depth unchanged (max 2 inside the STATS case).
3. Function arity — PASS. No signature change; `corroborate_completion` 3 params, `record_uncorroborated` 3 params.
4. Error handling at I/O boundaries — PASS. No new I/O; the pre-existing guards (`report_statistics` MISSING branch, `grep -c` defaulting, the non-numeric `log_responses` sanitiser) are untouched, and battery CASE 1/CONTROL B show refusal, not silent success.
5. No hard-coded config — PASS. Both floors stay named constants (:248-249); the tolerance expression is unchanged; new text reuses the constants rather than duplicating literals.
6. Dependency injection / layering — PASS. No dependency constructed inside the function; the helpers were extracted verbatim into a standalone harness, which is only possible because they take their inputs as parameters.
7. Style authority + linters — PARTIAL, disclosed. `bash -n` clean; `ruff check` and `ruff format --check` green; `shellcheck` is NOT installed in this harness so no shell linter ran — comment/reason-only diff, so the available evidence is syntax + review.
8. Zero-day audit before suppression — PASS. Nothing was suppressed, ignored, or allowlisted; no lint exemption added.
9. Security review — PASS (as far as a comment-only diff allows). No new attack surface, no new eval/substitution of report-controlled text into a command; the added text only prints already-collected integers. Deeper SEC scrutiny stays in the critic lane.
10. Git provenance — PASS for the builder lane. Commit subject will need `scripts/release-check.sh`; run id `20261130-tdd-adoption` is in the message text I report to the orchestrator. No commit made by me.
11. Caching policy — N/A (no cache, memoisation or TTL introduced).
12. Idempotency / retry — N/A (no retryable mutation introduced; status files are rewritten per pass as before).
13. Unicode and string handling — PASS. Added text is plain ASCII with spaces after sentence punctuation; the `(${reason# })` strip still guards the leading-space artefact.
14. Versioning discipline — PASS. `pyproject.toml` pins `version = "2.0.0"`, no bump in this unit. Semantics of the gate are unchanged (same verdicts, same exit codes) and only human-readable reason text moved, so this is not a MAJOR by semver; a MINOR/PATCH is the orchestrator's call, not mine.
15. TypeScript compiler gate — N/A (no TypeScript in this change or repo).

## Result

All three actionable critic findings are closed in `scripts/release-check.sh` at HEAD `4e4e592` with a comment/reason-text-only diff (33+/9-): the marker comments now say "freshness window filter, not provenance" and the archive line says "archive hygiene" (blocker); a report-side sub-floor breach is refused with its own reason, `report generated=N is below the absolute floor CORROBORATION_MIN_REPORT_CASES=5 ... floor miss, not a self-contradiction`, while genuine self-contradiction keeps the "mutually inconsistent" wording (warn 2); the one-sided `[generated, generated*3+10]` tolerance is documented at three sites as deliberate conservatism that can never yield a false PASS and must not be loosened, with the bound itself byte-identical (warn 3); the copy-of-L residual is left disclosed as instructed. The isolated helper battery (byte-identical extraction of `report_statistics` :491-568, `corroborate_completion` :570-657, `record_uncorroborated` :659-666 into /tmp, no cluster) shows: single-number plant -> UNCORROBORATED; generated=3 otherwise consistent -> UNCORROBORATED with the new floor reason and zero hits on "mutually inconsistent"; genuine consistent block -> CORROBORATED with the origin disclaimer intact; generated=37 vs a 20-response log -> UNCORROBORATED with the asymmetry explained; controls keep the inconsistency and log-floor reasons intact. `bash -n` clean, `scripts/check.sh` md5 `11ad3676b707065ddc5e8279d5fc4ac4` unchanged, ruff check/format green. Not verifiable here: the live contract phase and `check.sh` step 4 (pytest) because the 5433 scratch Postgres is unrecoverable (`pg_isready` rc 2) - the cluster-based default battery stays UNVERIFIED, not claimed. No commit, no push.

## Postscript - unexpected local commit (not mine, reported for the orchestrator)

I ran no `git commit` and no `git push` in this unit; every git command I issued was read-only (`git log`, `git status`, `git diff`, `git show-ref`, `git ls-remote`). Yet at the end of the unit the repo reads:

    HEAD  cd87c4e  "fix(release-check): RC-GATE-HONEST4 - strip residual provenance wording in reset_report_dir comments + archive label; report-side sub-floor gets its own 'floor miss, not a self-contradiction' reason; document the deliberate one-sided tolerance band (conservative, never a false PASS; loosening not authorised) [run 20261130-tdd-adoption]"
    parent 4e4e592 | author-date Tue Dec 1 20:17:38 2026 +0000 | reflog HEAD@{0}: commit

`git diff 4e4e592..cd87c4e` is byte-for-byte the 33+/9- comment-and-reason-only diff documented above - no foreign hunks, and `git show HEAD:scripts/release-check.sh` md5 `3c0d7f9d66b026422c32bb3b8054e0cd` equals the working file that the isolated battery ran against (1391 lines), so the battery evidence above does apply to that commit's content. The commit message also opens with "fix", the correct type, but was not composed by me. Most likely another session or an automated hook committed this unit's working tree (a duplicate RC-GATE-HONEST4 builder run is listed in the recent sessions).

Push state, verified read-only: `refs/heads/master` = cd87c4e locally; `git ls-remote --heads origin` = `500eb9b`; `git branch -r --contains cd87c4e` empty. Nothing from this unit is on the remote - the local branch is 5 commits ahead of origin/master (433a7b3, 028c24c, 018c81e, 4e4e592, cd87c4e). Decision left with the orchestrator: whether to keep cd87c4e, amend its message, or soft-reset it; I made no attempt to undo it because rewriting history in a repo that a concurrent session may be driving is riskier than leaving it visible and reported.
