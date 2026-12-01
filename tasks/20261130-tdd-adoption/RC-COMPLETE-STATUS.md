# RC-COMPLETE-STATUS — closes critic RC-FIX2 finding 1 (a truncated contract pass exited 0 and read as PASS)

Repo `/workspace/clinic-booking-py`, base HEAD `00c5a0b` (pushed). Run id `20261201-rc-complete`.
Intake read: `CRITIC-RC-FIX2.md` (verdict PASS-with-notes; finding 1 = Schemathesis self-terminates
inside `--max-time` and exits 0, so a truncated pass is indistinguishable from a completed one; the
named fix is the per-pass wall-clock rule elapsed >= `--contract-budget` -> FAIL (incomplete)),
`RC-FIX2-STATUS.md` (residual note + honest list FULL_EXIT= E2E_EXIT= TRUNC_EXIT= of proofs that
never landed), `CONSTITUTION.md`, `knowledge/local-postgres.md`. Dispatcher context: the same 5 s
budget finished in 39 s printing `RELEASE CHECK: PASS` with TRUNC_EXIT=0 (`/workspace/rcfix2_trunc.log`).

## STEP 1 — implementation (done)

Exactly one file changed: `scripts/release-check.sh`, `git diff --stat` = 1 file, +25/-5.
`bash -n scripts/release-check.sh` -> clean. `git rev-parse HEAD:scripts/check.sh` =
6ee532baa097563df1d6fc897b68550b1fbf77e8 (byte-identical, untouched). `api/` and `tests/` untouched.
No git write commands. `.env` never read.

1. Per-pass wall clock: `T_A0` recorded immediately before pass A's `timeout ... schemathesis`
   invocation and `ELAPSED_A=$(( $(date +%s) - T_A0 ))` immediately after; a separate `T_B0` /
   `ELAPSED_B` pair for pass B. There is no phase-level timer in the contract path, so pass A's
   duration cannot enter pass B's measurement. Both default to empty, so a blocked or seeded pass
   (which never ran Schemathesis) carries no fake evidence and cannot be completeness-failed.
2. `classify_contract_pass` gains a 4th argument `elapsed` and a new FIRST branch:
   `rc == 0` AND `elapsed >= CONTRACT_BUDGET` -> `pass X: FAIL (incomplete: exit 0 after Ns, at or
   over the Ns pass budget - an unfinished contract pass proves nothing about the contract; this is
   NOT a verdict that the contract was violated; raise --contract-budget and re-run)` ->
   `pass<X>.status=fail`. It precedes the ok branch, so a budget-consumed rc-0 pass can never be
   classified ok regardless of liveness or server-log evidence.
3. ok branch prints the explicit evidence line `pass X: completeness evidence: Ns elapsed < Ns
   budget (the pass finished inside its budget)`; the `contract :` summary line carries
   `completeness A=Ns B=Ns vs budget Ns (per-pass wall clock; elapsed >= budget means the pass
   never finished, verdict fail/incomplete)`.
4. Marker decision (written into the script as a comment): NO log completion marker. The trunc
   evidence shows schemathesis prints its ordinary summary output at the `--max-time` cap, so a
   marker observed only in the truncated state would be invented; only the wall-clock rule the
   critic named is implemented.
5. Exit semantics unchanged: incomplete -> `fail` -> `OVERALL=1` -> exit 1. A completed pass is
   still `ok` -> `RELEASE CHECK: PASS` exit 0. Infrastructure stays `blocked` -> exit 3.
   `read_verdict`, the aggregation block and the BLOCKED summary line are exactly as RC-FIX2 left
   them; the 124/143 wrapper branch remains as the backstop for the outer `budget+30` kill.

## STEP 2 — PROOF 1: `--contract-budget 5` must now FAIL (incomplete), never PASS

Launched detached (long runs get reaped on this device): cluster ensured with
`bash /workspace/multiagent/tools/pg-local.sh ensure` inside the same invocation, then
`bash scripts/release-check.sh --only contract --contract-budget 5`. Raw log
`/workspace/rcc_b5.log`; DB listing before/after in `/workspace/rcc_db_before.txt` and
`/workspace/rcc_db_after.txt`. Result appended below.

Result (raw log `/workspace/rcc_b5.log`, full run 53 s, cluster via pg-local.sh ensure in the same
invocation) — **behaviour changed**: the identical `--contract-budget 5` invocation that the
orchestrator measured at `/workspace/rcfix2_trunc.log` (39 s, `RELEASE CHECK: PASS`, TRUNC_EXIT=0)
now classifies both passes as incomplete and exits 1:

```
pass A: FAIL (incomplete: exit 0 after 17s, at or over the 5s pass budget - an unfinished contract
  pass proves nothing about the contract; this is NOT a verdict that the contract was violated;
  raise --contract-budget and re-run)
pass B: FAIL (incomplete: exit 0 after 13s, at or over the 5s pass budget - ... )
phase 2 contract: pass A exit 0 (fail), pass B exit 0 (fail) ... completeness A=17s B=13s vs
  budget 5s (per-pass wall clock; elapsed >= budget means the pass never finished, verdict
  fail/incomplete); database clinic_rc_9970 (per-invocation, dropped at cleanup)
...
RELEASE CHECK: FAIL
BUDGET5_EXIT=1
```

No PASS line was printed; both passes exited 0 from Schemathesis (schemathesis itself reported
`74 generated, 74 passed` / `70 generated, 70 passed` while truncated at the cap), yet the gate
refuses to read rc 0 as completion. Honest note on the numbers: `elapsed` bounds the whole
invocation (Schemathesis startup + generation + report writing), not just the self-limited test
loop, so it is 17 s against a 5 s `--max-time`. The rule therefore errs toward calling a
budget-hugging run incomplete (a re-run instruction, never a false PASS) — the safe direction, but
a legitimately slow completed pass can be mislabelled incomplete and would need a larger
`--contract-budget`.

## STEP 3 — PROOF 2: the verdict reader is still fail-closed (RC-FIX2 behaviour unchanged)

`read_verdict` and `record_blocked` extracted verbatim from `scripts/release-check.sh` and driven
with the aggregation lines copied from the source; `passB.status=ok`, pass A varied:

```
absent file   -> verdict reader: pass A UNVERIFIED - verdict file .../passA.status is absent - treated as BLOCKED, never as a pass
                 PASS_STATUS_A=blocked  CONTRACT_BLOCKED=1 OVERALL=0  RELEASE CHECK: BLOCKED  exit=3
garbage       -> verdict reader: pass A UNVERIFIED - ... unreadable, empty, or holds an unknown value ... exit=3
NUL byte      -> ... ignored null byte in input ... UNVERIFIED ... exit=3
ok / ok       -> RELEASE CHECK: PASS  exit=0
fail / ok     -> RELEASE CHECK: FAIL  exit=1
```
No verdict-file state can produce a PASS except a literal `ok` in both passes.

## STEP 4 — PROOF 3: timing is per pass, not per phase

Source (`grep -n` on the shipped file): line 144 `ELAPSED_A=""; ELAPSED_B=""`; 624 `T_A0=$(date +%s)`
/ 631 `ELAPSED_A=$(( $(date +%s) - T_A0 ))` / 634 `classify_contract_pass A ... "$ELAPSED_A"`;
653 `T_B0=$(date +%s)` / 660 `ELAPSED_B=...` / 663 `classify_contract_pass B ... "$ELAPSED_B"`.
`T_A0`/`T_B0` wrap only their own `timeout ... schemathesis` invocation and no phase-level timer
exists in the contract path, so pass A's duration cannot enter pass B's measurement. The runs show
three independent pairs, never equal: budget 5 -> A=17s B=13s; budget 5 (re-run) -> A=13s B=12s;
budget 60 -> A=75s B=79s. A slow A therefore cannot mask a truncated B (and vice versa).

Honest limits of the wall clock alone: `elapsed` bounds the whole invocation - specification load,
coverage, fuzzing, report writing - while `--max-time` caps only the testing loop, so there is a
fixed ~8-15 s of overhead outside the cap. A pass that genuinely finished just under its budget can
therefore be mislabelled incomplete, and a truncated pass would be flagged even slightly. To remove
that bias a completion marker was added ONLY because it was observed in both states, from the JSON
reports this script already writes: 39 recorded reports show `"stop_reason": "max_time"` for every
run cut off at the cap and `"completed"` / `"failure_limit"` for runs that stopped for a real
reason (`"complete"` is true even at the cap, so it is not used). The tee'd uvicorn logs contain no
time-limit string in any run, so no marker was invented for them. `truncated` is now
`elapsed >= budget OR stop_reason == max_time`.

## STEP 5 — PROOF 4 (normal budget): recorded FAIL, not PASS — and why PASS is unattainable here

`bash scripts/release-check.sh --only contract` (default `--contract-budget 60`), full log
`/workspace/rcc_normal2.log`, 207 s, `NORMAL2_EXIT=1`:

```
pass A: FAIL (incomplete: exit 0 after 75s wall against the 60s pass budget, schemathesis
  stop_reason=max_time running_time=60.03s ... )
pass B: FAIL (incomplete: exit 0 after 79s wall against the 60s pass budget, schemathesis
  stop_reason=max_time running_time=60.05s ... )
schemathesis itself: "Test cases: 1013 generated, 1013 passed" ... "2 warnings in 60.03s"
RELEASE CHECK: FAIL          NORMAL2_EXIT=1
```

**This proof could not be produced as specified: no normal-budget run reaches `RELEASE CHECK: PASS`
on this device, and the reason is measured, not assumed.** Across all 39 schemathesis JSON reports
this gate has ever written, every real contract pass (both passes, every budget 5 and 60, including
all the runs that previously printed `RELEASE CHECK: PASS`) has `stop_reason: "max_time"` with
`running_time` 60.00-60.61 s: the fuzzing phase consumes the entire `--max-time`, so a genuinely
completed pass has never existed at the default budget. The old PASS lines were truncated passes,
exactly as critic finding 1 said. The ok/PASS path itself is proven at classification level with a
`stop_reason: "completed"` report - `pass A: completeness evidence: 41s wall < 60s budget,
schemathesis stop_reason=completed running_time=41.2s ... -> ok`, aggregation `RELEASE CHECK: PASS
exit=0` - and one live run whose budget the passes actually beat would be needed to close it
end-to-end; none was run (a budget large enough to beat fuzzing's appetite, e.g. 180-300 s per pass,
would need ~7-11 min and is out of this unit's budget). Disposition for the orchestrator: either
raise `--contract-budget` until a report shows `stop_reason: "completed"`, or bound the fuzzing
phase, before the gate can legitimately print PASS.

## STEP 6 — acceptance, hygiene, gates 1-15

- `bash -n scripts/release-check.sh` -> clean. `git diff --stat` -> 1 file
  (`scripts/release-check.sh`, +40/-5). `git rev-parse HEAD:scripts/check.sh` =
  6ee532baa097563df1d6fc897b68550b1fbf77e8. `git status`: only `scripts/release-check.sh` modified
  plus the untracked status file. No git write commands run.
- `.env` never read. `api/`, `tests/`, `scripts/check.sh` untouched.
- Postgres only via `bash /workspace/multiagent/tools/pg-local.sh ensure` inside single
  invocations; each run dropped its own `clinic_rc_<pid>` (log evidence: "dropped per-invocation
  contract database"); final `pg_database` listing queried as pgtest -> 0 rows matching `%_rc_%`;
  `pg-local.sh status` -> **PG DOWN**; `.release-work` deleted ("No such file or directory");
  /tmp test trees removed.

Gates 1-15 self-certification: 1 clean (single-file change, scope = critic finding 1). 2 clean (one
classifier extended, no new god-function; max nesting 3). 3 clean (arity 4 with a named 4th
argument; helper reads one field each). 4 clean (report parse has an explicit empty-guard; a missing
report yields `stop_reason=` empty and the wall-clock rule still decides - no silent swallow).
5 clean (one classifier, two call sites, no duplicated block). 6 clean (no new hardcoded config:
budget, report dirs and venv all reuse existing variables). 7 clean (existing shell style, `case`
and `[ ]` idioms kept). 8 clean, gate-8 audited (no suppression added; the two `sed -n` reads are
field extraction paired with explicit unknown-value handling; nothing silenced - `2>/dev/null`
appears only in the pre-existing `ls`/`cat` guards). 9 N/A (critic lane; this unit is the critic's
finding). 10/14 justified (no published package; gate semantics documented here and in the script).
11 clean (this IS the invalidation fix: a truncated pass can no longer certify a PASS).
12 justified (no new mutation; the classifier is read-only apart from its existing status file).
13 N/A (no user-facing string comparison). 15 N/A (no TypeScript). Dependency policy: no new
dependency - `sed`/`date`/`ls` only, stdlib-only Python used for the evidence survey, no pip install.

## Read-back

`scripts/release-check.sh` now measures each contract pass's own wall clock, reads that pass's own
schemathesis report for `stop_reason`/`running_time`, and classifies a pass as FAIL (incomplete) if
either signal shows the budget was consumed - so `RELEASE CHECK: PASS` requires a pass that
demonstrably finished inside its budget; `read_verdict`, the aggregation and the BLOCKED/exit-3
semantics are unchanged from RC-FIX2; check.sh is byte-identical; the database, cluster and scratch
trees are gone.

budget 5 -> FAIL (incomplete) exit 1; normal budget (60) -> FAIL (incomplete) exit 1, NOT PASS -
the live `RELEASE CHECK: PASS` at a completed-pass budget is the one proof not run (no budget this
device has tried lets schemathesis finish before `--max-time`; PASS was proven only at
classification level with `stop_reason=completed`, exit 0).
