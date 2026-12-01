# CRITIC — re-review of clinic pre-release gate after RC-FIX2

Repo: /workspace/clinic-booking-py @ 00c5a0b (HEAD, one file: scripts/release-check.sh, +46/-8).
Scope reviewed: the RC-FIX blocker from CRITIC-RC-FIX.md, the CONTRACT_BLOCKED / read_verdict
fail-closed path, phase-entry state clearing, the truncation gap the unit flagged against its own
reviewer, the phase-1 venv pin, hygiene and honesty. Gates 1-15 + dependency policy.
Blind: the builder's identity was not considered; only the artefacts and the claims in
RC-FIX2-STATUS.md were judged.

## Verdict: PASS-with-notes

The RC-FIX blocker is FIXED and independently proven. One residual defect (truncation vs rc 0)
is real, honestly recorded, and is a condition on trusting the gate's PASS line - not a
regression of the fail-closed machinery.

## Verification table

| Check | Command / method | Result |
|---|---|---|
| Blocker fixed: reader fail-closed, verdict file absent | `read_verdict` extracted verbatim and sourced; SCRATCH/passA.status absent | `UNVERIFIED - ... is absent - treated as BLOCKED`; stdout `blocked`; rc 1 — PASS |
| ... garbage content | file = `garbage` | `UNVERIFIED - ... unreadable, empty, or holds an unknown value`; `blocked`; rc 1 — PASS |
| ... NUL byte | file = `ok\0bad` | bash warns "ignored null byte in input", value not in vocabulary -> `blocked`; rc 1 — PASS |
| ... legitimate ok | file = `ok` | `ok`; rc 0 — PASS |
| ... legitimate fail | file = `fail` | `fail`; rc 0 — PASS |
| Same reader for both passes | source inspection, lines 648-649: `PASS_STATUS_A="$(read_verdict A)"`, `PASS_STATUS_B="$(read_verdict B)"`; both drive `CONTRACT_BLOCKED` / `OVERALL` | confirmed |
| `2>/dev/null` inside reader paired with explicit unknown branch | source: `cat ... 2>/dev/null` then `case ok|blocked|fail`, with a distinct message for absent vs present-but-bad, then `printf 'blocked'; return 1` | confirmed, no silent swallow |
| Stale-state clearing scope | line 494: `rm -f "$SCRATCH"/passA.status "$SCRATCH"/passB.status "$SCRATCH"/liveness-*.status "$SCRATCH"/seed.status` | only this phase's records; directory untouched |
| Stale-state proof | planted `passA.status=ok`, `liveness-postA.status=up`, `seed.status=up` plus decoy `uvicorn-passA.log`; ran the exact line-494 command | passA/liveness/seed all GONE; decoy log SURVIVES — PASS |
| Other phases read uncleared state? | source: mutation reads only `$MUTDIR/{mutmut-run.log,mutmut-results.txt,survived.txt}`, each truncated by this run's own `>` redirection before any read; empty total -> `BLOCKED` (line 786) | no stale-read hazard |
| Phase-1 venv pin | lines 468-475: `if [ ! -x "$PYVENV/bin/python" ]` -> `BLOCKED (project venv missing ... refuses an ambient fallback ...)`; else `PATH="$PYVENV/bin:$PATH" bash scripts/check.sh` | pin present, missing venv is BLOCKED, no fallback |
| `scripts/check.sh` untouched | `git hash-object scripts/check.sh` = `6ee532baa097563df1d6fc897b68550b1fbf77e8` (== 6ee532ba); last commits touching it are cf12036, 2ac71d2 | unchanged in 00c5a0b |
| `api/`, `tests/` unchanged | `git show --stat HEAD` -> only `scripts/release-check.sh` | unchanged |
| Syntax | `bash -n scripts/release-check.sh` | clean (exit 0) |
| Truncation evidence | /workspace/rcfix2_trunc.log (`--contract-budget 5`): pass A `2 warnings in 5.02s`, pass B `5.01s`, both exit 0, classified `ok`, `RELEASE CHECK: PASS`, `TRUNC_EXIT=0` | rc 0 accepted at/over the budget with no completeness test |
| Postgres hygiene | `pg-local.sh ensure`, then listing `_rc_` DBs; `pg-local.sh stop` | 0 `*_rc_*` databases created or found; postmaster already down (stop: "No such process"); scratch trees 0 |
| Gate 15 (TypeScript) | explicit N/A — the diff and the repo path touched are bash; no TS configs or files in scope | N/A |
| Builder claims not reproducible here | `FULL_EXIT`, `E2E_EXIT` — no artefact on disk; the default-budget full contract run is reaped on this device | builder-claimed only, marked as such |

## Findings

1. **warn — gate 11 (state/verdict validity), correctness panel — FIX (condition on trusting PASS).**
   `classify_contract_pass` accepts `rc 0` + liveness `up` as `ok` with no completeness evidence.
   Schemathesis' own `--max-time` termination returns 0 and prints a normal `SUMMARY` block
   (evidence: rcfix2_trunc.log, both passes ended at 5.01-5.02s against a 5s budget with full
   summaries and `RELEASE CHECK: PASS`). The script's own principle — "an unfinished pass proves
   nothing" (mutation, rc 124/143) — is not applied to the contract phase.
   Required fix: per-pass **wall-clock rule**. Record t0 before and t1 after each
   `"$ST_BIN" "${ST_COMMON[@]}"` invocation; if `t1-t0 >= CONTRACT_BUDGET`, write `fail` with the
   existing "incomplete ... proves nothing" wording and set OVERALL=1, regardless of rc.
   Do **not** use a completion-marker on a tee'd log: the trunc log shows schemathesis prints the
   same `SUMMARY` section whether or not it hit the cap, so a marker cannot discriminate; elapsed
   time can (this same run would have been flagged at 5.02 >= 5).

2. **note — gate 11, design panel — no action.** Mutation phase is free of the stale-state class:
   every file it reads is truncated by the current run's own redirection before parsing, and an
   empty/absent summary yields `BLOCKED` (line 786-789). The phase-entry clear correctly limits
   itself to `pass{,A,B}.status`, `liveness-*.status`, `seed.status`; logs and reports survive.

3. **note — honesty/test-value, gate 8 — no action.** FULL_EXIT and E2E_EXIT were recorded as
   empty rather than silently dropped, which is the correct behaviour. Neither is reproducible
   here (no artefact; full runs are reaped on this device). This does not weaken finding-0
   verification: the fail-closed path was proven directly by executing `read_verdict`, which is
   stronger evidence than an end-to-end run that would exercise the same five lines.

4. **note — gate 6, design panel — harness cleanup still required in addition to the pin.**
   The venv pin correctly refuses an ambient fallback, which is what protects this script from
   `/root/.local/bin/pytest` (no asyncpg) on this device. The stray global pytest remains a hazard
   for any tooling that is not pinned (ad-hoc invocations, other scripts); removing or shadowing it
   is still worth doing, but it is harness hygiene, not a defect of this unit.

5. **note — gate 4 / gate 9 security checklist (api-security: credential handling) — no action.**
   `export API_KEY="u4-release-scratch-key"` is a literal, but it is scoped to the scratch uvicorn
   process this script starts and is documented as such; the script never reads `.env` (verified in
   header and in the exported DSN path). Not a leaked credential. No zero-day.

## Explicit answer

Is `scripts/release-check.sh` now safe to trust as the pre-release gate? **Yes for fail-closed
behaviour and for FAIL/BLOCKED reporting, but not yet for the meaning of its PASS line on the
contract phase.** The BLOCKED/UNVERIFIED path is verified end to end (absent, garbage and NUL
verdict files -> named UNVERIFIED line, `blocked`, exit 3; `ok` -> PASS; `fail` -> exit 1), stale
per-phase state is cleared and proven, and phase 1 refuses an ambient interpreter. The one change
required before "RELEASE CHECK: PASS" can be read as "the contract phase completed" is the
per-pass wall-clock completeness rule in finding 1 (elapsed >= `--contract-budget` -> fail,
incomplete). Nothing else is required for this unit.

Verdict: PASS-with-notes (RC-FIX2 blocker fixed and proven; one warn-class residual - the
truncation gap - recorded as FIX before the PASS line is trusted; proof gaps FULL_EXIT/E2E_EXIT
remain builder-claimed only).