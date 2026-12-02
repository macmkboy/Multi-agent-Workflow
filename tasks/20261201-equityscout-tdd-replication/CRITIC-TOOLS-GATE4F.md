# CRITIC-TOOLS-GATE4F — blind adversarial review of tools/pg-local.sh + tools/bootstrap-tdd-README.md + knowledge/local-postgres.md at HEAD a201237

Reviewer note: verdict formed only from checks I ran myself. `TOOLS-GATE4F-STATUS.md` was NOT read and no builder
conclusion was deferred to. The unit claims to close CRITIC-TOOLS-GATE4R **warn 2** (absurd-magnitude whole-number
knobs bypassed the `-gt` clamp) and **warn 4** (the sleeping-vs-wall-clock nature of the readiness bound was never
stated plainly).

Environment honesty: the durable scratch cluster is gone — `/workspace/.local/pgdata` does not exist, `pg_isready`
on 5433 answers "no response" (rc 2) and `pgrep postgres` is empty. 5433 was contacted read-only (pg_isready
probes) and never bound, stopped or raced. Disclosed side effect: `pg-local.sh` hardcodes `PGPORT=5433` (it is not
env-overridable), so my very first isolated copies (before I edited that line) ran `ensure` against 5433; their
`start_detached` attempts died at "could not access the server configuration file" inside the ISOLATED PGDATA
before any bind — verified afterwards (5433 still refused connection, no postgres process, no postmaster.pid).
Every later test used edited copies (PGDATA under `/workspace/critic-gate4f/...`) against dummy ports 5501-5508,
5510, 5521-5524 or a live stand-in cluster on 5510. Parallel execution is unavailable in this container (a parallel
batch died with `fork: Function not implemented` and killed its listeners); all tests after that ran sequentially.
No commits, no pushes.

Verdict: **PASS (warns)** — both claimed warn closures are genuine and reproduced, the clamp is overflow-proof for
every knob magnitude I could construct, and no pre-existing named failure or clamp behaviour regressed. Four
warn/note items, none load-bearing; the standing pre-push caveat (gate not runnable here) is unchanged.

## Verification table

| # | Check | Command / evidence | Result | Prov |
|---|---|---|---|---|
| 1 | HEAD + diff scope | `git log --oneline -8`; `git show --stat a201237`; `git diff --name-only 387dc41 a201237`; `git diff 387dc41 a201237 -- tools/check.sh tools/fixtures/fixture_lib.sh` | HEAD = a201237. Changed: `knowledge/local-postgres.md` (+7), `TOOLS-GATE4F-STATUS.md`, `tools/bootstrap-tdd-README.md` (5 +-), `tools/pg-local.sh` (47 +-). check.sh + fixtures diff = **0 lines** | B (self) |
| 2 | `digits_exceed` is correct and never converts to an integer | Functions extracted verbatim from HEAD, diff-tested against Python big-int comparison over 140 (value, ceiling) pairs: magnitudes 0 → 10^52, equal-length near-misses (79/80/81, 999998/999999/1000000), leading zeros, all-zero strings, 10^24 vs 80 | **140/140 match, 0 mismatches.** Logic = strip leading zeros, compare digit counts, then string order `[ "$v" \> "$n" ]` | B (self) |
| 3 | Every clamp decision witnessed without waiting (HEAD's `ready_budget`+`digits_exceed`+`is_*`+`fail` extracted and called) | `PG_READY_TIMEOUT_S=10^24` → "PG NOTE: ... clamped to 80s (gate warm timeout 90s minus 10s headroom)", budget = 80s; `300` → clamped to 80; `60` → unchanged (no note); `999989` → clamped to 80; **5000-digit** knob → clamped to 80; `000000999999999999999999` → clamped to 80; `PG_READY_POLL_S=10^24`, `10^24.75`, `999999.9`, 5000-digit → poll clamped (poll_whole=80); `GATE_WARM_TIMEOUT_S=10^24` and `PG_READY_HEADROOM_S=10^24` → named rejection "above 999999s" | All clamp branches decided on digit logic; READY_DEADLINE − SECONDS = 80 (never a wrapped 10^24); zero "integer expression expected" | B (self) |
| 4 | Runtime, absurd timeout, gate-style `timeout 90`, **accepting stage** (bound-but-never-accepting stand-in on 5522) | `env PG_READY_TIMEOUT_S=10^24 timeout 90 bash iso/new-5522.sh ensure` | rc **1**, wall **84 s**: clamp announced, then own named failure "127.0.0.1:5522 listens but pg_isready never reported accepting connections within 80s: the cluster is not usable for SQL"; stderr **empty** (no integer error, no `set -u` crash) — i.e. it reaches its own failure 6 s inside the 90 s kill, not rc 124 | B (self) |
| 5 | Runtime, same absurd knob on a closed port (5502/5501/5433) | `... timeout 90 bash iso/new-55xx.sh ensure` (and the earlier copy) | rc 1, wall 80–81 s, clamp announced, stage-1 named failure, stderr empty | B (self) |
| 6 | `300` → announced clamp to exactly 80 | `env PG_READY_TIMEOUT_S=300 timeout 90 bash iso/new-5501.sh ensure` | rc 1 wall 80 s; stdout "PG NOTE: PG_READY_TIMEOUT_S=300 clamped to 80s (gate warm timeout 90s minus 10s headroom)" = 90 − 10 | B (self) |
| 7 | `60` → accepted unchanged | `env PG_READY_TIMEOUT_S=60 timeout 90 bash iso/new-5503.sh ensure` | rc 1 wall **60 s**, **no** clamp note, named failure "never opened its listen socket within 60s" | B (self) |
| 8 | Absurd `PG_READY_POLL_S` whole part clamped (the `poll_sleep -ge` path) | `env PG_READY_TIMEOUT_S=6 PG_READY_POLL_S=10^24 timeout 30 bash iso/new-5504.sh ensure` | rc 1 wall 6 s: "PG NOTE: PG_READY_POLL_S=10^24 clamped to 80s (a poll interval above the readiness cap would break the sleep clamp's whole-part comparison the same way)", then named failure, stderr empty | B (self) |
| 9 | Absurd `GATE_WARM_TIMEOUT_S` / `PG_READY_HEADROOM_S` name-rejected so the cap subtraction stays safe | both knobs set to 10^24 via `ensure` and via the extracted `ready_budget` | named failures "is above 999999s: no plausible gate timeout/headroom, and the readiness cap could not be computed safely", rc 1 in 0 s, before any arithmetic | B (self) |
| 10 | RED-first honesty: the pre-fix HEAD really had the defect | `git show 387dc41:tools/pg-local.sh` clamp line is `[ "$PG_READY_TIMEOUT_S" -gt "$cap" ]`; running that exact line in bash 5.2.21 → **"integer expression expected"**, test rc 2 → clamp branch skipped. The pre-fix deadline line `$(( SECONDS + 10^24 ))` → **2003764205206896639** (silent wrap); pre-fix `cap` with absurd GATE_WARM → 2003764205206896629. Runtime on an isolated 387dc41 copy, accepting stand-in (5521): `env PG_READY_TIMEOUT_S=10^24 timeout 90 bash old-5521.sh ensure` → stderr "line 71: integer expression expected", **no clamp note**, rc **124** at 90 s (killed by the external timeout = effectively infinite deadline). Same knob under `timeout 15` → rc 124 at 15 s | Defect reproduced in the pre-image (overflow error + wrapped effectively-infinite deadline), not hypothetical. A/B on identical stand-ins: OLD rc 124@90s vs NEW rc 1@84s | B (self) |
| 11 | Pre-fix poll knob (same overflow class) | 387dc41 `is_positive_number` ends in `[ "${v%%.*}" -ge 1 ]` → for 10^24 it errors (line 111) yet the `case ... *[1-9]*` fallback still accepts the value; `bash -x` trace of an isolated 387dc41 copy with `PG_READY_POLL_S=10^24`: `poll_sleep` errors at line 85 (`[ 10^24 -ge 1 ]`) and executes **`sleep 999999999999999999999999`**; measured `timeout 3 sleep 999999999999999999999999` → rc 124 (GNU coreutils 9.4 really stalls) | The poll knob had a real stall-capable hole pre-fix; the new poll clamp closes it. (One replay instead failed fast at 6 s because the budget was already spent before the first poll_sleep — the stall path is reachability, not certainty.) | B (self) |
| 12 | Regression: pre-existing named knob failures still named; no new `set -u` / integer-expression crash | extracted `ready_budget` over `abc`, `1.5`, `-4`, `9o`, `''`, poll `0`, timeout `0`; plus runtime `ensure` runs | "not a whole number of seconds" for abc/1.5/-4/9o; "not a positive number ... (0 would spin)" for poll 0/abc/9o; cap<=0 named ("the readiness cap is 0s / -10s"). Across every HEAD-code run in this review: **no** "integer expression expected", **no** "unbound variable" | B (self) |
| 13 | `is_positive_number` numeric guard still sound after replacing `[ whole -ge 1 ]` with a digit test | accept/reject sweep: accepts `1`, `007`, `1.0`, `0.5`, `0.05`, `10^24`, `10^24.5`; rejects `0`, `00`, `0.0`, `0.000`, `.5`, `..`, `1.2.3`, `abc`, `-4`, `9o`, `0x10`, `''` | Guard is equivalent to >= 1 for validated strings, keeps rejecting zero and junk, and now never puts a huge knob into a numeric test | B (self) |
| 14 | Shared `READY_DEADLINE` / `poll_sleep` clamp behaviour unchanged for normal values | `env PG_READY_TIMEOUT_S=3 PG_READY_POLL_S=2.5 timeout 20 bash iso/new-5507.sh ensure` → rc 1 at **3 s** (no 4 s overshoot); `60`-bound run → 60 s; live stand-in runs below | Sleep clamping to "time left" preserved; only the absurd-magnitude branches are new | B (self) |
| 15 | Live stand-in cluster (isolated initdb on 5510, never 5433) — success path with the new clamp | `iso/new-5510.sh init` → INIT OK (21 s); `ensure` → "PG UP 127.0.0.1:5510" rc 0 (5 s); `status` → "PG UP ... (accepting)" rc 0; second `ensure` (already accepting) → rc 0 in 1 s; `ensure` with `PG_READY_TIMEOUT_S=10^24` → clamp note + **PG UP rc 0**; `ensure` with `PG_READY_POLL_S=10^24` → poll clamp note + **PG UP rc 0**; `sql "select 1"` → row returned; `stop` → "server stopped"; `ensure` after stop (genuinely cold boot) → **PG UP rc 0 in 7 s**; `stop` again | The clamp does not break the success path, cold boot finishes 83 s inside the 90 s budget, and the already-accepting single-probe path is intact. Cluster stopped afterwards; `pgrep postgres` empty | B (self) |
| 16 | Probe cost vs the documented bound | timed probes: `python3` port probe 1001 / 600 / 742 ms; `pg_isready -t 2` against dummies 98–202 ms; accepting-stage run (row 4) overshot the 80 s bound by **4 s** (84 s wall) | README/knowledge "~0.8 s per python3 probe" matches measurement (0.6–1.0 s). The bound is honoured for sleeping; wall exceeded the bound by up to 4 s in my worst run — inside the 10 s headroom | B (self) |
| 17 | Docs: bound governs SLEEPING only, plainly | `git diff 387dc41 a201237 -- tools/bootstrap-tdd-README.md knowledge/local-postgres.md` | README bullet now says: "The bound governs SLEEPING only: total wall time = bound + probe cost ... the 10 s headroom exists to absorb that probe cost - the bound is not a hard wall-clock guarantee"; `knowledge/local-postgres.md` adds a dedicated section "The readiness bound governs sleeping only" with the same statement plus the clamp-to-80 rule "absurd magnitudes included". Both cite TOOLS-GATE4F / CRITIC-TOOLS-GATE4R warn 4 | B (self) |
| 18 | Syntax stage (`bash -n`) on all 8 shell files | loop over `tools/*.sh tools/fixtures/*.sh` (identical to check.sh's `syntax_all`) | 8/8 rc 0, `syntax_all rc=0` | B (self) |
| 19 | Subcommands intact | `grep -n "^  [a-z]*)$"` + usage line; and every subcommand exercised at runtime (row 15): `status`, `init`, `ensure`, `stop`, `dsn` ("postgres://clinic@127.0.0.1:5510/clinic_test"), `sql`; `run` verified by syntax + code read | `status\|init\|ensure\|run\|stop\|dsn\|sql` all present, usage line unchanged (exit 2 for unknown) | B (self) |
| 20 | check.sh / fixture_lib.sh untouched; no new dependencies | row 1 diff = 0 lines; dependency grep over pg-local.sh | Only bash builtins + `pg_isready`/`initdb`/`pg_ctl`/`psql`/`postgres` + `runuser` + pre-existing `gcc` shim build + `python3` (pre-existing probe). No new package, no new port, nothing shipped | B (self) |
| 21 | Gate stage `no foreign project names` still clean after the README edit | extract `FOREIGN_NAMES='clinic\|easeapply\|koya\|equityscout'` and scan the changed docs; `git diff ... \| grep "^+"` | The unit added **none** of the four names; existing README hits are only the `tasks/<run-id>/` provenance shape the stage deliberately blanks out first (pg-local.sh is a declared exclusion) | B (self) |
| 22 | Leading-zero knobs (out-of-scope probe of the new clamp) | `env PG_READY_TIMEOUT_S=010 timeout 30 bash iso/new-5507.sh ensure` → rc 1, wall **8 s** (not 10 s); identical run on the 387dc41 copy → identical 8 s; `PG_READY_HEADROOM_S=090` → "value too great for base (error token is \"090\")" rc 1, and the same on the 387dc41 copy; `PG_READY_HEADROOM_S=0000010` silently yields cap 82 instead of 80 | bash reads a leading-0 literal as **octal** in `$(( ))`. Present at HEAD and at 387dc41 identically → not introduced by this unit, but it breaks the touched function's own "every bad knob is a NAMED failure" invariant. See finding 3 | B (self) |

## Findings

### Blockers (must fix)
- **NONE.**

### Warns (should fix)

1. **[warn] Overshoot is larger than the docs' arithmetic implies.** The new docs quantify only the `python3`
   probe (~0.8 s, matching my 0.6–1.0 s measurement) but the accepting-stage probe is `pg_isready -q -t 2`, bounded
   by its own 2 s timeout, and each stage-2 loop iteration also re-probes. My worst accepted-clamp run (row 4:
   bound clamped to 80 s) named its failure at **84 s** — 4 s of overshoot against a 10 s headroom, so the safety
   property held, but on a slower device the margin is thinner than "a couple of seconds". REBUTTAL-RESISTANCE:
   the unit's claim is "not a hard wall-clock guarantee", which is exactly what I measured; the warn is only that
   the probe figure quoted is for the cheaper of the two probes. Disposition: warn, no code change required.
2. **[warn] `PG_READY_TIMEOUT_S=0` is still accepted** (whole number) and gives a 0 s budget → immediate named
   failure, while `PG_READY_POLL_S=0` is explicitly rejected. Inconsistent but harmless, and unchanged by this unit
   (carried forward from CRITIC-TOOLS-GATE4R note 5). Disposition: warn/note.
3. **[warn] Leading-zero knob values are parsed as octal (pre-existing, identical at 387dc41).** `PG_READY_TIMEOUT_S=010`
   produces an 8 s budget where the operator wrote 10 (measured on both HEAD and the pre-fix copy, row 22), and
   `PG_READY_HEADROOM_S=090` / `GATE_WARM_TIMEOUT_S=0000090` make the cap subtraction abort with bash's
   "value too great for base" and stop on a bash error message rather than a `PG FAILED:` line — contradicting the
   invariant comment inside the very function this unit rewrote ("Every bad knob is a NAMED failure, not a bare
   `set -u` crash"). The unit's stated claim is narrower ("no clamp comparison performs an integer conversion a
   huge knob could overflow") and that claim is verified true. Disposition: warn against a follow-up unit
   (one-line fix: normalise a leading `0` away in `is_whole_number`'s accepted value, or reject leading zeros).
4. **[warn] Stale cross-reference in a comment adjacent to the new block**: `GATE_WARM_TIMEOUT_S` says it "mirrors
   tools/check.sh:91"; the actual `WARM_TIMEOUT_S=90` is at `tools/check.sh:150`. The line was introduced at f8cc806
   and is untouched by a201237 (diff context line), so this is not churn from this unit. Disposition: note.

### Notes (optional)

5. `pg-local.sh` hardcodes `PGPORT`/`PGDATA` (not env-overridable), which is correct for a canonical scratch
   control script but means any test of it must edit the copy — worth stating in the README's "limits" so the next
   reviewer does not accidentally point `ensure` at 5433 the way my first batch briefly did (disclosed above; no
   bind occurred).
6. `digits_exceed` is used only for the four knob comparisons (lines 76, 77, 80, 85) — the remaining integer
   tests (`cap`, `nap`, `PG_READY_POLL_WHOLE -ge nap`, digit-count compares) only ever see values already bounded
   to <= 999999 or small computed quantities. That is the structural reason the overflow-proofing holds.

## DONE-GATE audit (v6.1)

- Gate command: the repo-level machine gate for this unit is `bash tools/check.sh` (no `scripts/check.sh` exists in
  `/workspace/multiagent`).
- Ran? **Not end-to-end, by environment order.** `tools/check.sh`'s `fixture scratch cluster (pg-local ensure)`
  stage runs `timeout 90 bash pg-local.sh ensure`, which targets the canonical port 5433 with the durable PGDATA —
  and this review was instructed not to bind/start/stop 5433. That durable PGDATA is also **gone**
  (`/workspace/.local/pgdata`: No such file or directory), so the stage cannot go green on this host today.
- Gate output for the part this unit's change can actually affect — `syntax_all` (`bash -n` on all 8 shell files),
  reproduced stage-for-stage with the same loop: **8/8 rc 0**; plus the `no_foreign_names` scan on the edited
  README: clean (row 21). Every other stage of check.sh is untouched by this commit (check.sh diff = 0 lines).
- Verdict vs gate: `FAIL (unverified)` for the cluster-dependent stages — **environment**, not code; the identical
  caveat was already carried by CRITIC-TOOLS-GATE4R (its warn 3), and the work is required to show `tools/check.sh`
  green on a working scratch cluster before any push. It does not reopen anything in this unit.
- Self-audit: no new dependency (no package, no port, no image); the new helper is a bash function in the same
  file; the changed docs are prose; nothing is shipped into a generated repo.

## Builder closing paragraph (mandated by AGENTS.md, written by the critic)

The unit closed CRITIC-TOOLS-GATE4R warn 2 by replacing every clamp comparison in `ready_budget` with the
digits-only comparator `digits_exceed` (plus a magnitude ceiling on the gate-mirror knobs and a new clamp of an
absurd `PG_READY_POLL_S` whole part), and closed warn 4 by stating plainly in both `tools/bootstrap-tdd-README.md`
and `knowledge/local-postgres.md` that `PG_READY_TIMEOUT_S` bounds sleeping only and that wall time is the bound
plus probe cost with the 10 s headroom absorbing it. Gates 1-3 pass trivially (no package, port or image added,
no shipped-repo surface, `set -uo pipefail` preserved); gate 4 N/A (no data/API surface touched); gate 5 N/A
(shell/bash change, `bash -n` clean on all 8 files); gate 6 N/A (no app code, no UI); gate 7 N/A (no config or
auth touched); gate 8 justified (no suppression added — the new failure branches are named `PG FAILED:` paths
rather than ignored errors, and the bash octal quirk of finding 3 was reported rather than papered over); gate 9
N/A (no network endpoint; readiness witness remains `pg_isready`, no `ss`); gate 10 justified (no new async,
blocking added only inside the existing bounded poll); gates 11-14 pass (the defect is reproduced in the pre-image
and the fix is the minimal direct replacement, error states stay named with operator-readable text including the
announced clamp, `is_positive_number`'s guard is preserved in digit form, no duplicated logic — one comparator is
reused for all four knob decisions); gates 15-17 N/A (no tests, no CI, no docs-generation tooling involved; the
docs edited are prose records). DONE-GATE: `tools/check.sh` was not run end-to-end because its scratch-cluster
stage requires port 5433, which this environment forbids and whose durable PGDATA no longer exists — the affected
`syntax_all` and `no_foreign_names` stages were reproduced stage-for-stage and pass 8/8 and clean.

## Closing

The unit does what its commit message claims, and both warn closures are genuine rather than asserted. Warn 2 is
closed: with the digits-only comparator, `PG_READY_TIMEOUT_S=10^24` is announced-clamped to 80 s (= gate warm 90 −
headroom 10) and `ensure` reaches its own named failure inside the gate's `timeout 90` (rc 1 at 80–84 s), while the
identical command against the pre-fix HEAD dies with "integer expression expected" and rc 124 at the kill — the
effectively-infinite wrapped deadline is gone. An absurd `PG_READY_POLL_S` whole part is now clamped too, and absurd
`GATE_WARM_TIMEOUT_S` / `PG_READY_HEADROOM_S` are name-rejected before the cap subtraction, so no knob magnitude I
could construct (10^24, 5000 digits, leading zeros with an absurd tail, `10^24.75`) reaches an integer conversion.
Warn 4 is closed in both named docs, plainly and in the right place, and my measurements support it (python3 probe
0.6–1.0 s as documented; 80 s bound overshooting to 84 s at the accepting stage, inside the 10 s headroom). Nothing
regressed: abc/1.5/-4/9o/0 knobs are still named failures, `is_positive_number` remains sound, normal-value clamping
behaves exactly as before (60 accepted unchanged, bound 3 with poll 2.5 finishing at 3 s, live stand-in cluster
UP/cold-boot/SQL all rc 0), `bash -n` is clean on all 8 shell files, all seven subcommands work, and check.sh plus
fixture_lib.sh are untouched. Verdict: **PASS (warns)** — no blockers; the clamp is now overflow-proof; the
remaining items are a documentation-precision warn, the accepted-timeout-zero inconsistency, a pre-existing octal
leading-zero quirk in the knob arithmetic that deserves its own small follow-up unit, and the unchanged
environment caveat that `tools/check.sh` must be shown green on a working scratch cluster before any push.
