# TOOLS-GATE4F — close the two WARN residuals of CRITIC-TOOLS-GATE4R (status: COMPLETE, uncommitted)

Repo: /workspace/multiagent, HEAD verified at build start:
`387dc41 docs(runs): close-out - CRITIC-TOOLS-GATE4R PASS(warns) + ...` (git log -1, read before any edit).
Files touched: tools/pg-local.sh (+40/-7), tools/bootstrap-tdd-README.md (+5/-1), knowledge/local-postgres.md (+7).
NOT touched: tools/check.sh, tools/fixtures/fixture_lib.sh, any fixture (git diff shows only the three files).
No commit, no push (orchestrator owns git).
5433 scratch cluster: never bound/stopped/fought. All verification ran on isolated copies under
/workspace/gate4f/iso (own ROOT/PGDATA, dummy ports 5481/5482, both confirmed FREE before use); the only
5433 contact was read-only `status`/`dsn` probes ("PG DOWN 127.0.0.1:5433", as expected).

## Target findings (CRITIC-TOOLS-GATE4R warns closed)
- Warn 2 (absurd-magnitude knob): PG_READY_TIMEOUT_S=999999999999999999999999 (10^24) passed
  is_whole_number, then `[ "$PG_READY_TIMEOUT_S" -gt "$cap" ]` (old line 71) errored with bash 64-bit
  overflow ("integer expression expected"); the clamp never printed and, because bash 5.2 SILENTLY WRAPS
  huge literals in $(( )) (10^24 -> 2003764205206896639), READY_DEADLINE became effectively infinite,
  bounded only by the gate's external `timeout 90`. Now: overflow-safe clamp via a new digits-only
  comparator; absurd values are announced-clamped to the cap (80 s = gate warm 90 - 10 headroom).
- Warn 4 (sleep-vs-probe): plain README + knowledge lines added stating the bound governs SLEEPING only;
  total wall time = bound + probe cost (~0.8 s per python3 probe); the 10 s headroom absorbs probe cost;
  the bound is not a hard wall-clock guarantee.

## Step 0 — environment facts verified
- bash 5.2.21 (aarch64): `$((999999999999999999999999))` = 2003764205206896639 (silent mod-2^64 wrap,
  rc 0); `[ 999999999999999999999999 -gt 80 ]` errors rc 2. Exactly the warn-2 mechanism.
- pg_isready present (/usr/bin + /usr/lib/postgresql/18/bin). Dummy ports 5481-5485 free.

## Step 1 — RED (pre-fix reproduction, isolated copy of HEAD script, closed dummy port 5481)
`timeout 15 env PG_READY_TIMEOUT_S=999999999999999999999999 bash pg-local-old.sh ensure`
-> rc=124 (external kill; the wait was still running, not name-failing); stderr:
`pg-local-old.sh: line 71: [: 999999999999999999999999: integer expression expected`; 0 "clamped" lines.
No postgres left; port never bound.

## Step 2 — the fix (diff snapshot: /workspace/gate4f/gate4f.diff)
1. NEW `digits_exceed(value, ceiling)` validator helper: 0 when value > ceiling, decided by digit count
   and, at equal digit counts, plain string order. Leading zeros normalised; the value is never converted
   to an integer, so no knob magnitude can overflow the comparison it guards.
2. `ready_budget` clamp rewritten: `if digits_exceed "$PG_READY_TIMEOUT_S" "$cap"` — announced clamp to
   the cap for ANY value above it, 300 or 10^24 alike, with the existing clamp message unchanged.
3. NEW announced clamp for `PG_READY_POLL_S` whole part above the cap (that whole part is what
   poll_sleep's `-ge` compares — the same overflow route), so an absurd poll value cannot send
   `sleep` off the rails either.
4. NEW magnitude guards for the gate-mirror knobs (`PG_KNOB_MAX=999999`, ~11.6 days): absurd
   GATE_WARM_TIMEOUT_S / PG_READY_HEADROOM_S are named-rejected, keeping the cap subtraction itself
   overflow-free. PG_READY_TIMEOUT_S is deliberately NOT rejected — it is clamped per spec.
5. `is_positive_number`: `[ "${v%%.*}" -ge 1 ]` replaced by a digits-only case match — the last numeric
   test a huge poll knob could reach. Accept/reject semantics for normal values verified identical.
6. Post-fix audit: the only remaining numeric comparisons in the script are on operands proven bounded
   (cap <= PG_KNOB_MAX, nap <= cap, poll_whole <= cap, digit-lengths). `READY_DEADLINE` arithmetic can
   no longer see a huge value.

## Step 3 — knob tests on the fixed script (isolated copies, dummy ports 5481/5482)
Unit battery (source + call ready_budget), 15 cases, ALL PASS:
| knob | outcome |
|---|---|
| PG_READY_TIMEOUT_S=999999999999999999999999 | announced clamp to 80s, budget=80, NO error |
| PG_READY_TIMEOUT_S=300 | announced clamp to 80s, budget=80 |
| PG_READY_TIMEOUT_S=60 | accepted unchanged, no NOTE |
| PG_READY_TIMEOUT_S=80 (== cap) | accepted unchanged, no NOTE (same semantics as old -gt) |
| PG_READY_POLL_S=10^24 | announced clamp to 80s, poll_whole=80 |
| PG_READY_POLL_S=0.5 / 1.5 | accepted, unchanged |
| GATE_WARM_TIMEOUT_S=10^24 | named failure "above 999999s", rc 1 |
| PG_READY_HEADROOM_S=10^24 | named failure "above 999999s", rc 1 |
| gate abc / timeout abc / timeout -4 / poll 1o / poll 0 / cap 0 | every pre-existing named failure intact, rc 1 |

Long e2e under `timeout 90` on closed dummy port 5481 (full `ensure` path):
- absurd 10^24: "clamped to 80s" announced, then named failure "never opened its listen socket within
  80s", rc=1, elapsed=80s. NO "integer expression expected" anywhere in the log (0 occurrences), NO rc=124
  — the ensure named its own failure inside the bound, exactly as required.
- 300: "clamped to 80s" announced, named failure within 80s, rc=1, elapsed=80s.
- 60: NO clamp NOTE, named failure "within 60s", rc=1, elapsed=60s — accepted unchanged.
Fast e2e on 5482:
- poll 10^24 + 4s bound: poll clamp announced; named failure at 6.2s real = 4s bound + probe cost
  (warn-4 arithmetic demonstrated live), well inside 90s.
- poll 10 + 3s bound (TOOLS-GATE4 finding-2 regression): named failure at 2.9s — no overshoot to 4s.
- timeout 0: immediate named failure, unchanged (critic note 5 semantics preserved).
Log noise note: 182 `ld.so ... cannot be preloaded (file too short)` lines in the long log come from the
EMPTY stub shim.so in the isolated copy (created with `:`); the real shim is a compiled .so. Stub artifact
only, not script behavior. No postgres processes left after tests; dummy ports confirmed closed after.

## Step 4 — doc lines (warn 4)
- tools/bootstrap-tdd-README.md, inside the bullet that claims "ensure names its own failure before this
  stage's `timeout 90s` can kill it": "The bound governs SLEEPING only: total wall time = bound + probe
  cost (each `python3` probe measures ~0.8 s), and the 10 s headroom exists to absorb that probe cost -
  the bound is not a hard wall-clock guarantee (TOOLS-GATE4F, CRITIC-TOOLS-GATE4R warn 4)."
- knowledge/local-postgres.md, new section "The readiness bound governs sleeping only" before "Test
  discipline": same plain statement, incl. that announced clamping to the 80 s cap covers absurd values.

## Verification sweep
- `bash -n` clean on all 8 shell files (bootstrap-tdd.sh, check.sh, pg-local.sh, all 5 fixtures).
- Subcommand dispatch intact: status|init|ensure|run|stop|dsn|sql all present; `dsn` prints the standard
  DSN; `status` on the real script returns "PG DOWN 127.0.0.1:5433" (read-only probe); bad subcommand ->
  usage, rc 2.
- git diff --stat: exactly the three permitted files. check.sh and fixture_lib.sh untouched.
- 5433 never bound/stopped/fought; nothing left listening; no stray processes.

## Known residual (honest, out of this unit's control)
tools/check.sh's DONE-GATE still cannot run green because the shared 5433 scratch cluster is unrecoverable
and this unit was instructed not to fight it. Every unit-relevant invariant was verified on dummy ports /
stand-ins instead. A green `check.sh` on a working scratch cluster remains the orchestrator's pre-push step.

## Closing + gate self-cert (gates 1-15)
Gates 1-5 PASS (one behavior per test — 15 isolated knob units + scenario-separated e2e; flat guard
clauses <=2 nesting; arity <=2 new helper; validation at the knob I/O boundary with named failures; no
>=5-line duplication, clamp ceiling named as PG_KNOB_MAX, clamp messages single-sourced). Gate 6 N/A
(shell tooling, no UI layer). Gate 7 PASS (file conventions preserved; bash -n clean sweep on all shell
files). Gate 8 PASS (no suppressions added or removed; the overflow root cause fixed rather than muted).
Gate 9 N/A (critic's role; change is input-validation hardening). Gate 10 N/A (orchestrator owns git —
nothing committed or pushed). Gate 11 N/A (no caches). Gate 12 PASS (script idempotent; repeated runs on
isolated copies gave identical results). Gate 13 N/A (no user-facing strings changed). Gate 14 N/A (no
dependency/contract changes). Gate 15 N/A (no TypeScript; shell equivalent gate = bash -n, clean).
VERIFY-BEFORE-WRITE honored: HEAD read first, RED reproduced before the fix, every claim above backed by
a command actually run in this session. Status docs written incrementally throughout.
