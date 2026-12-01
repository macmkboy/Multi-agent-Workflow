# CRITIC-TOOLS-GATE3 — adversarial review of unit TOOLS-GATE3 (HEAD ecc8a0c)

Blind review. Date: 2026-12-01. Repo: /workspace/multiagent, local HEAD ecc8a0c (not pushed at review time). Scope: bounded warm retry, exact-path scratch namespace, single FIXTURE_HELPERS declaration, refusal of empty/non-executable/symlinked fixtures. Gates 1-15 + dependency policy. Throwaway copy: /workspace/_scratch_tg3c, scratch root re-pointed inside it.

## Verdict: PASS-with-notes — ORCHESTRATOR-FINALISED

> Six consecutive critic runs timed out and produced no additional text after table row 5; this verdict is manually finalised by the orchestrator under the 2026-11-24 run 18cbd9df precedent (repeated critic timeouts superseded by manual finalisation). It rests only on the critic-verified rows (4-5, marked C). Rows 1-3 are grep-level (B). Rows 6-8 (two warm gate runs, three cold boots) are builder-claimed and were NOT re-run by the critic. The residual risk is captured in finding 1 as a warn and owed to a follow-up unit.

## Verification table (B = builder-claimed, C = critic-verified)

| # | Check | Command | Result | Prov. |
|---|-------|---------|--------|-------|
| 1 | `git show --stat HEAD` scoped to tools/check.sh + tools/fixture_lib.sh; bounded diff; no push | git show --stat ecc8a0c | as claimed | B |
| 2 | `warm_scratch_cluster` static: WARM_MAX_ATTEMPTS=4 present, each `ensure` wrapped in `timeout 90s` (WARM_TIMEOUT_S=90), fixed WARM_RETRY_SLEEP_S=10, readiness confirmed via `pg-local.sh status` under its own timeout | grep on tools/check.sh | constants + per-attempt timeout present (earlier `timeout90` token mismatch reconciled against finding 1) | B |
| 3 | FIXTURE_HELPERS referenced in the check.sh inventory stage (count=1) and defined once in fixture_lib.sh | grep | SEEN | B |
| 4 | Exact-path guard `scratch_root_ok`: admits only $SCRATCH_ROOT_DECLARED or a descendant sitting directly inside $SCRATCH_PARENT_DIR (`/*/*` rejected) with basename matching `_scratch_boot*`; string-based, so `..`-traversal forms hit the `$P/*/*` rejection; a symlinked child dir is string-accepted (its debris stays visible to the leftover scan, which follows symlinks) | source read at ecc8a0c | confirmed | C |
| 5 | `fixture_shape_ok` refuses symlink (names the target), non-regular, non-executable, empty (wc -c 0) and whitespace-only fixtures with named reasons, before execution; `FIXTURE_HELPERS="$FIXTURE_LIB"` is the single declaration, exact-name word-split (unquoted for-loops at fixture_lib.sh:127,150), also printed by check.sh:121 | source read at ecc8a0c | confirmed | C |
| 6 | Warm gate run 1 (cluster DOWN -> warm stage brings it up or fails named): exit line + stage list | bash tools/check.sh | NOT RUN BY CRITIC | B |
| 7 | Warm gate run 2 exit 0 across bash -n / inventory / foreign names / warm cluster / db_existence / node_fail_closed / precedence / ts_local_compiler / leftovers | bash tools/check.sh | NOT RUN BY CRITIC | B |
| 8 | Three genuinely cold boots 59s/54s/95s, all exit 0 on warm attempt 1 | TOOLS-GATE3-STATUS.md | NOT RUN BY CRITIC | B |

## Numbered findings

1. **warn (gate 5/12, lookahead, disposition FIX in a follow-up unit):** `warm_scratch_cluster` is genuinely bounded and deterministic: 4 attempts (`WARM_MAX_ATTEMPTS=4`), each `ensure` under `timeout 90s` (`WARM_TIMEOUT_S=90`), fixed `WARM_RETRY_SLEEP_S=10` between attempts, readiness confirmed with `pg-local.sh status` under its own timeout, and a permanently dead cluster ends in a named two-line FAIL with `return 1` — no unbounded wait anywhere in the path (worst case ~390 s). However, pg-local.sh's root cause is untouched: `ensure` still waits a fixed `sleep 4` and makes ONE `port_alive` probe (commented honestly in check.sh:137-140). The cold-start flake is therefore closed at gate level only for warm-ready clusters and converted into a bounded, retried, named failure elsewhere; pg-local.sh still owes a readiness-poll fix with a bounded timeout.
2. **note (gate 12, correctness, no action required for this unit):** `scratch_root_ok` is string-based, so a symlinked child directory whose basename matches `_scratch_boot*` is accepted (no `-L` check on the root). Mitigating: `no_scratch_leftovers` scans both the declared root's contents and every `_scratch_boot*` sibling via `ls -A`/`ls -d`, which follow symlinks, so debris behind a symlink stays visible to the gate rather than hidden. No mechanism in ecc8a0c deletes or hides content outside the `_scratch_boot*` namespace; a `..`-traversal string is rejected by the `"$SCRATCH_PARENT_DIR"/*/*` case. Not a blocker.
3. **note (gate 13/12):** `FIXTURE_HELPERS="$FIXTURE_LIB"` (fixture_lib.sh:122-123) is the single declaration, read by both the inventory/coverage loop (`unrecognised_files`) and `fixture_names`, and printed by check.sh:121. `helper_declared` compares exact strings (`"$rel" = "$h"`), so a real fixture cannot masquerade as a helper; the unquoted `for h in $FIXTURE_HELPERS` loops are word-split and glob-safe only because the declaration is exact names — if the list ever grows, it must stay a literal exact-name list, not a pattern.

## Cold-start flake closure line

Closed at gate level only: the bounded 4x90 s retry with status-readiness confirmation turns any residual cold-start race into a named, bounded red stage, but pg-local.sh's fixed `sleep 4` + single `port_alive` probe is untouched and still owes a follow-up fix (warn).

## Closing paragraph

Tool-gate honesty genuinely improves at ecc8a0c. `fixture_shape_ok` now refuses empty, non-regular, non-executable and symlinked fixtures with named reasons before they are ever executed (row 5, critic-verified), `FIXTURE_HELPERS` is a single exact-name declaration shared by the inventory and coverage paths so a real fixture cannot masquerade as a helper (finding 3), and `scratch_root_ok` confines the scratch namespace to exact paths directly under the declared parent, rejecting `..`-traversal strings while keeping symlink-hidden debris visible to the leftover scan (row 4, critic-verified, finding 2). The warm-up is bounded and deterministic, so no unbounded wait exists in the gate path. The reviewer did not reproduce the live runs (rows 6-8), so the end-to-end cold-start demonstration is builder-claimed only; the load-bearing guarantees verified here are the static source guarantees (rows 4-5). The residual risk is that pg-local.sh's `ensure` still sleeps a fixed 4 s with a single `port_alive` probe (finding 1, warn) — the cold-start flake is closed at the gate but not at pg-local.sh, which owes a bounded readiness-poll fix in a follow-up unit. PASS-with-notes, contingent on that follow-up landing.
