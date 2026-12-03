# FIXTURES-CONTAINMENT — status (run 20261201-equityscout-tdd-replication)

Unit: close the two containment edges left open by CRITIC-FIXTURES-RESIDUALS — F-1 (WARN,
`resolve_shim_var_dir` prefix-tested the raw answer string, so a `..`-bearing answer inside the
allowlist text was ACCEPTED and the following clear deleted out-of-tree files) and F-2 (INFO, a
symlink placed inside the allowlist pointing outside was accepted, harmless only because
`clear_shim_table_segments` is link-safe by construction). Both edges are now named refusals:
the answer and the expected dir are each canonicalised with the same `pwd -P` idiom
`scratch_declared_location` uses, containment is re-checked on the two canonical paths, and an
answer that canonicalises outside the canonical expected dir returns 1 with
`NOTE shim-dir-escapes-expected` and hands the caller no path at all.

Files edited: `tools/fixtures/fixture_lib.sh` (canonical containment block in
`resolve_shim_var_dir`), `tools/fixtures/scratch_symlink_guard.sh` (new cases 6-8 plus the
`shim_clear_attempt` caller mirror used by all three).
Evidence files: `FIXTURES-CONTAINMENT-probe.sh` (green proofs against the fixed resolver),
`FIXTURES-CONTAINMENT-probe-red.sh` (RED against the pre-fix resolver read out of git at HEAD
5294f78), `FIXTURES-CONTAINMENT-guard.log` (guard fixture standalone run),
`FIXTURES-CONTAINMENT-checksh.log` (tools/check.sh).

## Verification table

| # | Row | Proof | Result |
|---|-----|-------|--------|
| 1 | RED, pre-fix resolver at HEAD 5294f78 | `FIXTURES-CONTAINMENT-probe-red.sh` sources `git show HEAD:tools/fixtures/fixture_lib.sh` and drives the two stub answers through the real caller shape | F-1 `…/var_dotdot/../decoy_probe_dotdot`: rc=0 ACCEPTED, `clear_shim_table_segments` then reported `out-of-tree payload DELETED`. F-2 `…/var_link/inner_link`: rc=0 ACCEPTED (target survived only because the clear is link-safe). Both new assertions would have failed. |
| 2 | F-1 named refusal (guard fixture case 6) | `bash tools/fixtures/scratch_symlink_guard.sh`, stub prints `$SHIM_WANT6/../decoy_probe_f1` | `shim-dir-escapes-expected` named, rc=1, sweep reported SKIPPED, out-of-tree decoy FILE `payload.txt` INTACT, nested `inner/deep.txt` INTACT, decoy DIRECTORY INTACT, and the stand-in segment inside the expected dir also stands (nothing cleared). |
| 3 | F-2 named refusal (guard fixture case 7) | same fixture, symlink `inner_link` planted inside the expected dir pointing at `$TMP/outside_target_f2` | `shim-dir-escapes-expected` named, rc=1, the resolved outside location named in the note, planted link untouched, out-of-tree target DIRECTORY INTACT and its file INTACT. |
| 4 | Valid answer still resolves (guard fixture case 8) | same fixture, stub prints the plain expected dir | rc=0, resolver handed over the canonical expected dir (`…/EH0ipN/shimvar_valid`, equal to `cd … && pwd -P`), cleared the 2 stand-in segments, kept `.meta`. |
| 5 | Real pg-local.sh answer (probe) | `FIXTURES-CONTAINMENT-probe.sh` against `tools/pg-local.sh shim-dir` with the allowlist db_existence declares | rc=0, returned `/workspace/.tools/sysvshm/var` == canonical (`cd /workspace/.tools/sysvshm/var && pwd -P`); the live table was left exactly as found (`.meta seg.1 seg.2 seg.3`). |
| 6 | All fixtures green, earlier dotfile cases 4 & 5 included | `FIXTURES-CONTAINMENT-checksh.log`: stage lines `fixture db_existence: 0`, `fixture node_fail_closed: 0`, `fixture precedence: 0`, `fixture scratch_symlink_guard: 0`, `fixture ts_local_compiler: 0`; the log contains 28 `case N` assertion lines and ZERO `FAIL` lines; `ok case 4 … swept every entry it listed, dotfiles included` and `ok case 5 (dotfile-only leftover, no link) sweeps it and proceeds (exit 0)` are both present. Standalone guard run: `FIXTURES-CONTAINMENT-guard.log`, rc 0, `scratch_symlink_guard: assertions green`. | GREEN |
| 7 | bash -n 9/9 | Log lines 2-10 name all nine files (`bootstrap-tdd.sh`, `check.sh`, `pg-local.sh`, and the six fixtures) each with `: 0`; stage verdict `bash -n (tools + fixtures): 0`. `ls tools/*.sh tools/fixtures/*.sh` = 9 files. | 9/9 |
| 8 | FIXTURE_HELPERS single declaration | `grep -n '^FIXTURE_HELPERS=' tools/` -> exactly one hit, `fixture_lib.sh:181`; inventory stage prints `FIXTURE_HELPERS (sourced, never run) = fixture_lib.sh` and exits 0. | 1 declaration |
| 9 | no-foreign-names clean | Stage verdict `no foreign project names: 0` (the four project names appear in no shipped file; the new fixture text uses only `shimvar_f1`, `decoy_probe_f1`, `outside_target_f2`, `shimvar_valid`). | 0 |
| 10 | `resolve_shim_var_dir` + `clear_shim_table_segments` unchanged on db_existence's recovery path | `git diff --stat` shows `db_existence.sh` NOT touched, so its `clear_stale_shim_table` (resolve, print the named refusal, clear only on rc 0) is byte-identical. `FIXTURES-CONTAINMENT-probe-modes.sh` re-runs all six pre-existing conditions against the fixed resolver: rc=1 with `shim-dir-refused`, `shim-dir-empty`, `shim-dir-multiline`, `shim-dir-malformed`, `shim-dir-outside-expected`, `shim-dir-not-a-directory` - same names, same codes. Guard case 8 runs the mirrored caller (`shim_clear_attempt`, the same shape as `clear_stale_shim_table`) against a stand-in durable table dir: rc 0, the two stand-in segments cleared, `.meta` kept. Against the REAL durable dir the resolver returns rc 0 with `/workspace/.tools/sysvshm/var` (row 5) and no clear is issued there, because a live postmaster owns those segments. | unchanged |
| 11 | `bash tools/check.sh` exit code | Run as its OWN persistent background task (`bg_82`), polled to completion: log tail `DONE: tools/check.sh exit 0` then `CHECKSH_EXIT=0`. Every stage verdict 0; `no fixture scratch left behind: 0`. | EXIT 0 |

## Closing

Both containment edges the critic left open are closed by one mechanism, in one place.
`resolve_shim_var_dir` now canonicalises BOTH sides of the containment question with the same
`cd … && pwd -P` idiom `scratch_declared_location` already uses - the answer it was given and the
expected dir it was told to trust - and re-checks containment on those two physical paths. F-1
(`…/var/../decoy_probe`, a path whose TEXT sits in the allowlist while the directory lives outside
it) and F-2 (a symlink planted inside the allowlist whose target lives outside it) both answer
`NOTE shim-dir-escapes-expected`, return 1, print no path the caller could hand to a removal, and
report the sweep as SKIPPED. The proof that matters is on the filesystem: the out-of-tree decoy
FILE, its nested file and its DIRECTORY all survive, and the symlink's target file and directory
survive with the link itself untouched. Against the pre-fix resolver read out of git at HEAD
5294f78 the same two answers returned rc 0 and the F-1 clear deleted the out-of-tree payload - the
RED this unit had to turn green. Nothing about the valid case weakened: `pg-local.sh shim-dir` still
resolves rc 0 to the canonical var dir, the six pre-existing named refusals keep their names and
codes, and a stand-in durable table dir is cleared exactly as before (segments gone, `.meta` kept).
`tools/fixtures/db_existence.sh` was not modified. `bash tools/check.sh` exits 0 with all fixtures
green, 9/9 syntax, one FIXTURE_HELPERS declaration, no foreign names, and no fixture scratch left
behind. The 5433 scratch cluster was left UP and provisioned (held across calls by a persistent
background task rather than by a detached postmaster this sandbox kills). No commit, no push.

## Result

F-1 and F-2 are both named refusals after `pwd -P` canonicalisation of the answer and the expected
dir (`shim-dir-escapes-expected`, rc 1, no path handed to the caller, sweep SKIPPED); decoy file,
nested file, decoy directory, planted link and the out-of-tree target all INTACT; the valid answer
still resolves rc 0 to the canonical var dir (`/workspace/.tools/sysvshm/var` against the real
`pg-local.sh`, `/workspace/_scratch_boot_tdd/scratch_symlink_guard/…/shimvar_valid` in the fixture);
guard fixture standalone rc 0 with `scratch_symlink_guard: assertions green`; `bash tools/check.sh`
EXIT 0 (own background task bg_82, `DONE: tools/check.sh exit 0`, zero FAIL lines, all six
pre-existing resolver refusals unchanged, 9/9 `bash -n`, one FIXTURE_HELPERS declaration,
no-foreign-names 0, no scratch left behind); 5433 UP + provisioned. Files:
`tools/fixtures/fixture_lib.sh`, `tools/fixtures/scratch_symlink_guard.sh`,
`tasks/20261201-equityscout-tdd-replication/FIXTURES-CONTAINMENT-STATUS.md` + its probe and log
files. Needs commit: `tools/fixtures/fixture_lib.sh`, `tools/fixtures/scratch_symlink_guard.sh`
(run 20261201-equityscout-tdd-replication). No commit or push performed by this unit.

## Gates 1-15 self-cert

1. SINGLE RESPONSIBILITY: the canonical containment step is its own block inside the resolver's
   check chain; the fixture's `shim_clear_attempt` is only "resolve, then clear on success" (the
   caller shape), and each case plants and asserts. Clean.
2. FLAT LOGIC: guard clauses with early returns throughout; the deepest new nesting is 2 (`case`
   arm inside the function). Clean.
3. ARITY: `resolve_shim_var_dir` 2 args, `clear_shim_table_segments` 1, `shim_clear_attempt` 2. Clean.
4. ERROR HANDLING AT I/O BOUNDARY: every subprocess/lookup failure path (`shim-dir` exit code,
   empty/multiline/whitespace answer, missing dir, unresolvable canonical path) is a named,
   non-zero, fail-closed outcome - no silent catch-all, and a refusal never emits an operand. Clean.
5. NO HARD-CODED CONFIG / NO DUPLICATION: no new path, port or key literal; the `pwd -P` idiom is
   reused from `scratch_declared_location` rather than re-invented; the caller mirror is one helper
   used by all three new cases, not three copies. Justified: the pre-existing
   `/workspace/.tools/sysvshm/var` allowlist line in `db_existence.sh` is unchanged (it is the
   allowlist, not a used path).
6. TESTABILITY / LAYERING: the resolver is now asserted at fixture level through injected
   `pg-local.sh` stand-ins rather than only via the cluster fixture; filesystem assertions live in
   the fixture, containment logic in the library. Clean.
7. STYLE AUTHORITY: existing fixture conventions (`expect_rc` / `expect_line` / `expect_present`,
   `NOTE …` condition names, comment density, `local` declarations) followed; `bash -n` clean.
8. ZERO-DAY AUDIT: no suppression added, no `|| true` swallowing, no lint ignore; the finding fixed
   is itself a destructive-path hole. Clean.
9. SECURITY / 10. GIT PROVENANCE: critic and orchestrator lanes. `git log -1` = 5294f78 before
   editing; `git diff --stat` afterwards shows only the two fixture files (plus the other unit's
   status file, which this unit did not touch); no commit, no push. Clean.
11. CACHING: N/A - nothing cached; the resolver deliberately asks the filesystem each call.
12. IDEMPOTENCY: N/A for mutations; the guard is idempotent in the relevant sense - a refusal
   changes nothing, so re-running a fixture leaves the same tree.
13. UNICODE/STRINGS: N/A - path containment is byte-path canonicalisation via `pwd -P`, no
   user-facing text comparison introduced.
14. VERSIONING: N/A for a shipped artifact; behaviour change is a hardening of a gate helper,
   recorded here rather than in a released version (the tools/ tree has no published semver).
15. TYPESCRIPT COMPILER: N/A - no .ts file touched; the ts_local_compiler fixture ran green inside
   check.sh (`fixture ts_local_compiler: 0`) as the existing TS gate.

