# FIXTURES-RESIDUALS (Wave 1) — builder status

- Run: 20261201-equityscout-tdd-replication · Unit: FIXTURES-RESIDUALS
- Repo: /workspace/multiagent · starting HEAD: d73135f (SHIM-RESIDUALS + critic commits)
- Findings closed here: W-1, W-2 (CRITIC-TOOLS-GATE5 follow-ups) and F1 (CRITIC-SHIM-RESIDUALS WARN).
- Files edited: tools/fixtures/fixture_lib.sh, tools/fixtures/db_existence.sh,
  tools/fixtures/scratch_symlink_guard.sh, tools/bootstrap-tdd-README.md.
- No commits, no pushes (the orchestrator holds the commit). Port 5433 left UP + provisioned.

## Edits made

| # | File | Change | Status |
|---|---|---|---|
| E1 | tools/fixtures/fixture_lib.sh | scratch_make sweep: `find … -exec rm -rf {} +` replaces the glob; the printed count is what was actually removed; a failed or incomplete sweep fails the fixture (W-1, W-2) | pending |
| E2 | tools/fixtures/fixture_lib.sh | new helpers `resolve_shim_var_dir` (validated shim table dir, named refusal) and `clear_shim_table_segments` (honest cleared count, `.meta` header left in place) (F1) | pending |
| E3 | tools/fixtures/db_existence.sh | the recovery path calls the guarded pair instead of `rm -f "$(pg-local.sh shim-dir)"/*` (F1) | pending |
| E4 | tools/fixtures/scratch_symlink_guard.sh | new case 4: dotfile stale + genuine dir + link — tests the fixture's own "refusal leaves no debris" claim against a `.hidden` leftover | pending |
| E5 | tools/bootstrap-tdd-README.md | wording for the listed==swept sweep and the guarded shim-dir clear | pending |

## Verification table (rows appended as each is personally run)

| Row | Check | Method | Result |
|---|---|---|---|
| V-1 | W-1: dotfile leftover + genuine dir + a link in a fixture parent -> link named+removed by name, sweep removes BOTH the dotfile and the dir, rollback rmdir succeeds, no leftover for the leftover stage | A/B probe /tmp/residual_w1_probe.sh on the same plant (`.hidden_stale/inner/deep.txt`, `.hidden_marker`, `genuine_dir`, `redirect` -> outside target). OLD (HEAD d73135f): printed `swept 3 …` yet survivors were `.hidden_marker` + `.hidden_stale`, the parent stayed, and `find /workspace -maxdepth 1 -name '_scratch_boot*'` named `/workspace/_scratch_boot_resprobe` (exactly what no_scratch_leftovers would fail on). NEW: `swept 3 stale entr(y|ies) under … (listed 3, removed 3, left 0)`, survivors = none, `new parent still exists: NO (rollback rmdir succeeded)`, link target `important.txt` intact, leftover scan empty | **PASS** |
| V-2 | W-2: 2 genuine entries + 1 link prints a count matching what was actually swept, not inflated by the link | same probe: planted 3 entries, link removed by name, printed `swept 2 stale entr(y|ies) under …/w2_probe (listed 2, removed 2, left 0)`; the old code printed `swept 3` while removing only 1 | **PASS** |
| V-4 | F1: a failing `pg-local.sh shim-dir` prints a NAMED note and clears NOTHING; no message ever reaches a removal operand | /tmp/residual_f1_probe.sh drives `resolve_shim_var_dir` + `clear_shim_table_segments` through db_existence.sh's own `clear_stale_shim_table` shape against a scratch stand-in table dir (`.meta`, `seg.7`, `sem.7`). Old line shown receiving the message as its operand: `PG FAILED: … never one alone/*` - a glob that matched nothing, clearing nothing, saying nothing. New: stub_fail -> `NOTE shim-dir-refused`, stub_empty -> `NOTE shim-dir-empty`, stub_multi -> `NOTE shim-dir-multiline`, stub_outside -> `NOTE shim-dir-outside-expected`, stub_nodir -> `NOTE shim-dir-not-a-directory`, stub_msg_rc0 (a message printed with exit 0) -> `NOTE shim-dir-malformed`; in all six, before == after == `[.meta seg.7 sem.7]` i.e. **nothing-cleared=yes**. Valid answer -> `cleared 2 stale shim-table entr(y|ies) … (the .meta table header is kept)`, after == `[.meta]` | **PASS** |
| V-5 | The resolver names the genuine table dir when asked of the real pg-local.sh | `bash tools/pg-local.sh shim-dir` -> `/workspace/.tools/sysvshm/var`; `resolve_shim_var_dir tools/pg-local.sh /workspace/.tools/sysvshm/var` -> same path, rc 0 (read-only; the live cluster's segments were deliberately not swept here - see V-8 for the real-dir sweep with the cluster stopped) | **PASS** |
| V-3 | New guard-fixture cases actually exercise both claims | `bash tools/fixtures/scratch_symlink_guard.sh` -> 26 assertions green, `scratch_symlink_guard: assertions green`, rc 0. New case 4 (dotfiles + link, refusal path) lines: `ok case 4 swept the dotfile dir, the dotfile and the plain dir`, `ok case 4 rollback rmdir succeeded because the sweep left the parent empty`; new case 5 (dotfile-only leftover, no link, ordinary sweep) lines: `ok case 5 swept the dotfile and said so`, `ok case 5 scratch parent removed after a dotfile sweep`; plus `ok no dotfile probe artifact left anywhere under /workspace/_scratch_boot_tdd`. Case 3's existing `swept 2 stale entr(y|ies)` assertion was left untouched and still passes | **PASS** |

## Result

(pending)
