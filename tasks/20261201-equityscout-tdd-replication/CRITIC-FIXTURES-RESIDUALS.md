# CRITIC — FIXTURES-RESIDUALS (Wave 1), blind adversarial re-review

- Run: 20261201-equityscout-tdd-replication
- HEAD reviewed: 37ec960 "fix(tools): FIXTURES-RESIDUALS ..."
- Scope: tools/fixtures/fixture_lib.sh, tools/fixtures/db_existence.sh,
  tools/fixtures/scratch_symlink_guard.sh, tools/bootstrap-tdd-README.md
- Blind: builder identity unknown; FIXTURES-RESIDUALS-STATUS.md deliberately NOT opened.
- Panels: security / design / correctness-contract / test-value / lookahead, mapped to gates 1-15.

Verdict: PASS

Closing: The post-fix `scratch_make` sweep removes what it lists. Reproduced independently in a fresh root:
a parent holding `.hidden_stale/` (with a file inside), `.hidden_marker`, `genuine_dir/` and a planted link to
an out-of-tree target yielded `swept 3 … (listed 3, removed 3, left 0)`, the link removed by name with its
target's sentinel intact, the rollback rmdir succeeding, and `find /workspace -maxdepth 1 -name '_scratch_boot*'`
empty afterwards — the exact failure the glob sweep produced before. The sweep is one
`find -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +`, and an injected failing `find` still fails the fixture with a
named FAIL and a visible debris parent. The W-2 count is measured post-removal, not from the pre-removal listing:
2 genuine entries + 1 link printed "swept 2 … (listed 2, removed 2, left 0)". All six F1 failure modes
(exit!=0, empty, multiline, exit-0 failure message, outside-expected, non-directory) print their own
`shim-dir-*` note, return nonzero, emit no path, and left a populated real table's `.meta`+`seg.1..3` byte-intact;
the valid case resolves `/workspace/.tools/sysvshm/var`, and `db_existence.sh` now calls the guarded pair with the
old raw glob surviving only in the comment that explains the closed hole. Regressions are green: all six fixtures
(case 4/5 dotfile cases included), precedence, node_fail_closed, ts_local_compiler, `bash -n` 9/9, one
`FIXTURE_HELPERS` declaration, no-foreign-names clean, and my own `bash tools/check.sh` reached
`DONE: tools/check.sh exit 0` (EXIT=0) — with `check.sh` untouched by the commit and no skips, xfails or
suppressions added. Symlink safety is unchanged: each link is removed by `rm -f -- "$link"` before the
`-exec rm -rf` residue sweep, never followed. No blocker was found. Two containment weaknesses were probed and
are recorded as non-blocking: F-1, WARN — the resolver prefix-tests the raw string, so a `..`-bearing answer
escapes the allowlist and would delete an out-of-tree directory (unreachable in production, because
`pg-local.sh shim-dir` prints a compile-time constant); F-2, INFO — a symlink inside the allowlist is accepted,
but the clear is link-safe so the target survived. Residuals: `.meta` is spared by name rather than by type, and
the resolver has no fixture-level assertion. Nothing here blocks the unit; the W-1 hole, the W-2 honesty defect
and the F1 failure-message-as-operand defect are all genuinely closed.

## Verification table

| # | Command / check | Result |
|---|---|---|
| 1 | W-1 independent repro: parent planted with `.hidden_stale/` dir, `.hidden_marker` file, `genuine_dir/`, and `planted_link` -> `/workspace/_w1_target`; then `scratch_make w1probe` | PASS — "swept 3 ... (listed 3, removed 3, left 0)"; link removed BY NAME (pre-list shows 4 entries, post no parent), `_w1_target/sentinel.txt` INTACT, target dir INTACT, PARENT-GONE, ROOT-GONE, `find /workspace -maxdepth 1 -name '_scratch_boot*'` EMPTY |
| 2 | W-1 shape: sweep is one `find … -exec rm -rf {} +` (fixture_lib.sh ~L322) | PASS — `stale="$(find "$SCRATCH_PARENT" -mindepth 1 -maxdepth 1 -print)"` then `if ! find "$SCRATCH_PARENT" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +; then echo FAIL …; return 1` (failed sweep fails the fixture) |
| 3 | W-2 count honesty: parent with exactly 2 genuine entries (`entry_one`, `entry_two`) + 1 planted link | PASS — printed "swept 2 … (listed 2, removed 2, left 0)"; NOT inflated by the separately-removed link; parent GONE, no leftover |
| 4 | F1 `resolve_shim_var_dir` driven through 6 failure modes with fake pg-local.sh stubs (exit!=0; empty answer; multiline; failure message printed with exit 0 = malformed; answer outside expected dir; non-directory) | PASS — each printed its named `NOTE shim-dir-{refused,empty,multiline,malformed,outside-expected,not-a-directory}`, returned rc=1, and emitted NO path (nothing handable to a removal) |
| 5 | F1 "clears nothing" observed on a REAL populated table: `/workspace/.tools/sysvshm/var` snapshot before/after all six failure modes | PASS — REAL-DIR-UNCHANGED (`.meta`, `seg.1`, `seg.2`, `seg.3` intact) |
| 6 | F1 valid case: `resolve_shim_var_dir tools/pg-local.sh <real var>` | PASS — resolved exactly `/workspace/.tools/sysvshm/var`, rc=0 |
| 7 | F1 valid case + `clear_shim_table_segments` on a populated stand-in (3 segments + `.meta`) | PASS — "cleared 3 stale shim-table entr(y|ies)", segments gone, `.meta` kept |
| 8 | F1 wiring: `db_existence.sh` uses the guarded pair instead of the raw glob | PASS — `clear_stale_shim_table()` calls `resolve_shim_var_dir "$PGL" "$SHIM_TABLE_DIR"`, prints the resolver's note on nonzero, returns 1, else `clear_shim_table_segments "$dir"`; the old `rm -f "$(bash pg-local.sh shim-dir)"/*` exists only in a comment describing the closed hole |
| 9 | `bash -n` over tools/*.sh + tools/fixtures/*.sh | PASS — 9/9 ok, 0 FAIL |
| 10 | `FIXTURE_HELPERS=` single declaration | PASS — exactly one assignment, fixture_lib.sh:181 |
| 11 | no-foreign-names stage (`no_foreign_names` from check.sh, executed directly) | PASS — all 8 scanned files "clean", rc=0 |
| 12 | Failed-sweep still fails the fixture: PATH-injected `find` wrapper that refuses the `-exec rm -rf` leg, real `scratch_make` code path | PASS — printed "FAIL could not sweep stale entries … a failed sweep must fail the fixture, not merely be printed", rc=1, parent left with debris (no false success) |
| 13 | Boundary classes: entry with an embedded newline; unicode+space name `héllo wörld`; `-dashfile`; `.é` dotdir | PASS — newline case: listed 2, removed 2, left 0, rc=0; unicode case: listed 3, removed 3, left 0, rc=0 (counts honest under `grep -c .` on both sides) |
| 14 | Symlink-safety not weakened: `rm -f -- "$link"` per-link (no `-r`, no follow) then `find -exec rm -rf` on the residue | PASS — reproduced W-1 target INTACT twice; `rm` never follows a symlink operand and the link is removed by name before the sweep |
| 15 | Degenerate-name refusals intact (TOOLS-GATE2): empty, space, `../x`, `*glob*`, `.hidden`, `/tmp/abs` via `scratch_make`; unsafe re-root `/tmp/_scratch_boot_evil` | PASS — all rc=1 with named FAILs; `-dash` is accepted by `fixture_name_ok` (in the charset, pre-existing, unchanged by this commit) |
| 16 | `bash tools/check.sh` (own background task, cluster UP) | PASS — every stage 0 (bash -n, inventory, foreign names, cluster warm, db_existence, node_fail_closed, precedence, scratch_symlink_guard, ts_local_compiler, no leftover), `DONE: tools/check.sh exit 0`, EXIT=0 |
| 17 | Anti-churn / gate weakening: `git show --stat 37ec960` and diff scan for skips/xfails/suppressions | PASS — check.sh untouched by this commit; no skip/xfail/noqa/set+e/`exit 0` masking added; the only removals are the old raw `rm -f "$(…shim-dir)"/*` line and stale comments |

## Findings

### F-1 — `resolve_shim_var_dir` containment is a STRING prefix test, so a `..` answer escapes it — WARN (non-blocking)

- **Gate:** 9 (security / path-traversal input validation), panel: security. Disposition: FIX (hardening, not a blocker).
- **Where:** `tools/fixtures/fixture_lib.sh`, `resolve_shim_var_dir` case arm `"$want"|"$want"/*) : ;;` (fixture_lib.sh ~L386).
- **Observed (independent, this review):** a stand-in `pg-local.sh` answering
  `/workspace/.tools/sysvshm/var/../decoy_probe` with exit 0 is **accepted** (rc=0), the string passes the
  prefix arm, and `clear_shim_table_segments` then removed the decoy's file:
  `decoy after clear: DESTROYED`. The string is never normalised (`realpath`/`pwd -P`) before the prefix test.
- **Why non-blocking:** the only producer of the answer in production is `pg-local.sh shim-dir`, which prints
  `$SHIM_VAR_DIR` derived from `shim_layout.h` (a constant, no `..`, no user input, pg-local.sh L1723-1727).
  Reaching this requires a broken or malicious `pg-local.sh` — i.e. the guard is defeated only by the very
  file it is guarding against being replaced. It is not reachable from fixture data, a cluster, or an env var:
  `BOOT_TDD_SHIM_TABLE_DIR` only moves the *allowlist* `$want`, and then the attacker must still land inside it.
  No caller in the unit passes `..`. The stated F1 contract — "a failure message never becomes a removal
  operand, and a non-conforming answer clears nothing" — holds for every malformed/failing case tested.
- **Fix (cheap, defence-in-depth):** canonicalise before the case arm —
  `phys="$(cd "$out" 2>/dev/null && pwd -P)"` (or `realpath -m`) and prefix-test `$phys` against
  `$(cd "$want" && pwd -P)`, refusing with the existing `shim-dir-outside-expected` note otherwise. The same
  normalise-then-contain pattern `scratch_declared_location` already uses.

### F-2 — a symlink *inside* the expected dir, pointing outside it, is accepted — INFO (non-blocking)

- **Gate:** 9 (security), panel: security. Disposition: note (no action required; documented behaviour gap only).
- **Observed:** stand-in answering `/tmp/f1/st2/inner_link` (a symlink to `/tmp/f1/outside`, i.e. textually
  inside the allowlist) is **accepted** (rc=0). The subsequent clear nonetheless left the outside target
  **INTACT** (`outside target after clear: INTACT`) — `clear_shim_table_segments` lists with `find
  -mindepth 1 -maxdepth 1` (no `-L`) so the link is one entry, and `rm -f` removes the link by name and never
  enters its target. The same probe answering a path *outside* the allowlist was refused with
  `shim-dir-outside-expected`.
- **Why non-blocking:** acceptance is cosmetic; the removal primitive is link-safe by construction, so no
  out-of-tree deletion is possible. Same unreachability argument as F-1 (only a replaced `pg-local.sh` can
  return it). Worth one line in the README if the resolver is ever reused by a caller whose clear is `rm -rf`.

### Residuals (non-blocking, carried forward)

- `clear_shim_table_segments` keeps `.meta` **by name only** (`find … ! -name '.meta'`): a directory or a
  symlink named `.meta` would also be spared. Harmless for the table's real shape (`.meta` is the header file),
  but it is a name rule, not a type rule.
- Both `resolve_shim_var_dir` and `clear_shim_table_segments` live in the shared `fixture_lib.sh` yet are
  exercised only indirectly, via `db_existence.sh`'s recovery path and this critic's own stubs; no fixture
  file asserts them. `no_scratch_leftovers`/`db_existence` green does not prove the guard. A stand-in
  `BOOT_TDD_SHIM_TABLE_DIR` case inside `db_existence.sh` already exists as an override hook but has no
  assertion attached to the six failure modes.

### Environment note (end of review)

- 5433 left **UP + provisioned**: `pg_isready -h 127.0.0.1 -p 5433` -> "accepting connections",
  `pg-local.sh status` -> `PG UP 127.0.0.1:5433`, databases `postgres, clinic_test`, roles `pgtest, clinic`.
  The postmaster is held by a persistent background task because this sandbox SIGKILLs a detached
  postmaster when the launching shell exits (observed repeatedly: ensure printed PG UP, then status went
  DOWN one call later). Recovery each time was the documented path — `shm-list`, `reclaim-shm`
  (freed the dead postmaster's recorded key + drained the accumulated orphans), `ensure`, then hold.
  No cluster other than 5433 was touched; no commits, no pushes.
- `find /workspace -maxdepth 1 -name '_scratch_boot*'` is EMPTY at end of review (no leftover scratch).
