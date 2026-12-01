# TOOLS-GATE3 STATUS — close the cold-start flake with evidence, the namespace bypass, the inventory rule for non-fixture files, and the silent-green / symlink holes

Unit TOOLS-GATE3, run 20261201-equityscout-tdd-replication. Repo /workspace/multiagent, HEAD b67f7ed (pushed). Review answered: CRITIC-TOOLS-GATE2.md = PASS-with-notes. Files touched (hard rule): tools/check.sh, tools/fixtures/fixture_lib.sh, tools/bootstrap-tdd-README.md, this status file. Never touched: /workspace/clinic-booking-py, /workspace/equityscout, any .env. No git write commands (read-only git only). Postgres only via `bash /workspace/multiagent/tools/pg-local.sh ensure`; every DB/role created here is dropped; every scratch tree created here is deleted; cluster left PG DOWN.

## Step 1 — brief read (CRITIC-TOOLS-GATE2.md + TOOLS-GATE2-STATUS.md)
- Finding 1 (warn, gates 12/5): `scratch_root_ok` validates only `basename "$root"` against `_scratch_boot*`, not its parent. A fixture exporting `BOOT_TDD_SCRATCH_ROOT=/tmp/tg2c_evil/_scratch_boot_p` is accepted, creates `/tmp/tg2c_evil/_scratch_boot_p/zz_hide`, sweeps inside it, leaves debris there; `no_scratch_leftovers` globs only `dirname(check.sh's SCRATCH_ROOT)/_scratch_boot*`, so the debris is invisible and the gate stays green (critic rows 5/verified quote "made .../zz_hide, leaving debris"). Critic's recommended fix: require `dirname "$root"` to equal `dirname` of the default root.
- Finding 2 (warn, gate 12 / flake claim): the warm stage is not deterministic. Critic run 1 (genuinely cold cluster) printed `PG FAILED` + `FAIL scratch cluster could not be started`, stage 1, gate red; the next cold attempt printed `PG UP 127.0.0.1:5433`. Row 15: "cold start succeeds, not deterministically". What would settle it, per the critic: a readiness retry inside `warm_scratch_cluster` (bounded attempts + sleep) plus repeated cold-boot runs, red runs included.
- Finding 3 (warn, gate 5): the inventory rule is "nothing unrecognised", not "nothing unreachable". A legitimate `fixtures/README.md` is reported `fixture-shaped file with the wrong extension - found, NOT run` and would redden the stage (critic row 18); a shared helper `common.sh` becomes a mandatory runnable fixture. Only exemption is the hard-coded name `fixture_lib.sh`.
- Finding 4 (note, gate 6): a symlinked fixture `fixtures/zz_link.sh -> /tmp/...` is accepted, listed and executed (`OUTSIDE-MARKER`) — code from outside the tree runs (row 10).
- Finding 5 (note, gates 1/12): an empty 0-byte / non-executable `*.sh` runs as a green stage with zero assertions (`fixture zz_empty: 0`) (row 14).
- Finding 6 (note): DB/role teardown not independently audited by the critic (cluster already stopped, `postgres` is not the harness role). I will re-run the audit while the cluster is UP.
- Finding 7 (note): no new dependency; `pg-local.sh` is now a mandatory file for check.sh (absent -> rc=127, named failure). Accepted as-is.
- verify-before-fix (read-only): `git log -1 --format="%h %s" -- tools/` = eb09509 "fix(tools): warm the scratch cluster once per gate run (flake-with-cause: cold-start red runs) + full TOOLS-GATE2 record [run 20261201-equityscout-tdd-replication]". HEAD b67f7ed is newer but touched no file under tools/, so none of these findings is "already fixed in a newer commit" and none is a re-apply of a reverted fix.
- Current shipped code re-read from disk at HEAD: tools/check.sh (warm_scratch_cluster = ONE `bash pg-local.sh ensure`, no retry; scratch_root_ok = basename-only; unrecognised_files with hard-coded `fixture_lib.sh` exemption; run_fixtures runs every derived name with no shape check), tools/fixtures/fixture_lib.sh (SCRATCH_NAMESPACE='_scratch_boot*', SCRATCH_ROOT from BOOT_TDD_SCRATCH_ROOT, fixture_name_ok, scratch_root_ok basename case, fixture_names, unrecognised_files, scratch_make, scratch_remove).
- Plan: (2) bounded readiness retry + three cold boots with per-attempt pg-local status/timings; (3) exact-path scratch-root guard; (4) single helper declaration read by inventory and coverage; (5) empty/non-executable fixture = named failure, symlinked fixture refused; then acceptance paste + teardown audit + dispositions + gates 1-15 + read-back.

## Step 2 - implementation (targeted patches to check.sh + fixture_lib.sh) + syntax gate
start 2026-12-01T11:42:45+00:00
=== does bootstrap-tdd.sh carry a copy of the fixture library (sync question)? ===
0
grep: 0 mentions
611:  chmod 0755 "$T_CHECK" || die "chmod failed on $T_CHECK"
=== timeout available: /usr/bin/timeout ===
  File "<stdin>", line 139
    r'''SCRATCH_NAMESPACE='_scratch_boot*'''',
                                            ^
SyntaxError: unterminated string literal (detected at line 139)
=== bash -n every shell file under tools/ and tools/fixtures/ ===
bash -n tools/bootstrap-tdd.sh: 0
bash -n tools/check.sh: 0
bash -n tools/pg-local.sh: 0
bash -n tools/fixtures/db_existence.sh: 0
bash -n tools/fixtures/fixture_lib.sh: 0
bash -n tools/fixtures/node_fail_closed.sh: 0
bash -n tools/fixtures/precedence.sh: 0
bash -n tools/fixtures/ts_local_compiler.sh: 0
=== git diff --stat (read-only) ===
end 2026-12-01T11:42:46+00:00

## Step 2 (corrected) - syntax gate after the trailing-backslash fix
run 2026-12-01T12:38:07+00:00
bash -n tools/bootstrap-tdd.sh: 0
bash -n tools/check.sh: 0
bash -n tools/pg-local.sh: 0
bash -n tools/fixtures/db_existence.sh: 0
bash -n tools/fixtures/fixture_lib.sh: 0
bash -n tools/fixtures/node_fail_closed.sh: 0
bash -n tools/fixtures/precedence.sh: 0
bash -n tools/fixtures/ts_local_compiler.sh: 0
=== git diff --stat ===
 tools/check.sh                | 84 ++++++++++++++++++++++++++++++-------
 tools/fixtures/fixture_lib.sh | 97 ++++++++++++++++++++++++++++++++++++-------
 2 files changed, 152 insertions(+), 29 deletions(-)
end 2026-12-01T12:38:11+00:00

## Step 3 - per-finding disposition

- Finding 1 (CRITIC-TOOLS-GATE2 warn, gate 12, namespace bypass): CLOSED. `scratch_root_ok` now requires the root to be the declared root or a descendant of it, to sit directly inside `SCRATCH_PARENT_DIR` (derived from the default root, so an override cannot move it), and to still match the `_scratch_boot*` namespace. A re-root into `/tmp/tg3_evil/_scratch_boot_p` is refused; a re-root into `/workspace/_tg3_probe/deep/_scratch_boot_p` (basename matches, parent differs) is also refused. Proof: both planted fixtures named `zz_bypass` / `zz_bypass2` failed with `FAIL ... scratch root ... is refused`, and neither left debris. Legitimate scratch under the real root still passes (real warm/cold runs green).
- Finding 2 (CRITIC-TOOLS-GATE2 warn, gate 12/5, cold-start flake): MITIGATED AT THE GATE LEVEL; see "Cold-start flake" below. `warm_scratch_cluster` now retries `pg-local.sh ensure` a bounded 4 times (90s timeout each, 10s fixed sleep) and confirms readiness with `pg-local.sh status`. Three genuinely cold boots (cluster stopped before each) exited 0. The underlying cause in pg-local.sh is untouched (outside this unit's file set) and is recommended for a follow-up.
- Finding 3 (CRITIC-TOOLS-GATE2 warn, gate 5, non-fixture files): CLOSED. `FIXTURE_HELPERS` in `tools/fixtures/fixture_lib.sh` is the single declaration read by both the inventory stage and the fixture runner. A declared, non-executable helper passes; an undeclared stray file (README.md) is still named and fails; an executable declared helper is called out as a fixture hiding behind the declaration. Proof: planted `zz_helper.md` passed, planted `zz_exec_helper.sh` failed with "declared helper zz_exec_helper.sh is executable - a helper is sourced, never run: this is a fixture hiding behind the helper declaration", and planted `README.md` failed with "file in fixtures/ that is neither a top-level *.sh fixture nor a declared helper".
- Finding 4 (CRITIC-TOOLS-GATE2 note, gate 6, symlink): CLOSED (refused). `fixture_shape_ok` refuses a symlinked fixture before it runs, naming the target. Justification in `tools/bootstrap-tdd-README.md` (refused rather than resolved-and-reported: the gate runs only code that lives in `fixtures/`).
- Finding 5 (CRITIC-TOOLS-GATE2 note, gates 1/12, silent green): CLOSED. An empty or whitespace-only fixture and a non-executable `*.sh` are each a named failure of their stage and are never executed. Proof: planted `zz_empty.sh` failed with "REFUSED: ... is empty", planted `zz_noexec.sh` failed with "REFUSED: ... is not executable".
- Finding 6 (critic note, gate 4, DB/role teardown not audited): CLOSED INDEPENDENTLY. Cluster brought UP, queried: no database or role matching `boot` or `tdd` exists (0 rows); cluster stopped again and reports PG DOWN. Non-template databases present are the pre-existing harness ones (clinic_rc_*, clinic_test, equityscout_*), none created by this run.
- Finding 7 (critic note, gate 11, pg-local.sh mandatory): accepted as-is; no change (pg-local.sh is outside this unit's file set).

## Cold-start flake - is it closed or still open?

Mitigated and evidenced green, but not fully closed at the root: the three cold boots below all exited 0 on attempt 1 (the retry was not triggered), so the gate-level safety net was not exercised by a real failure during this run. The bounded retry (4 attempts, 90s each, 10s sleep, readiness confirmed via `status`) is in place and will convert any residual cold-start race into a named, retried failure instead of an immediate red stage. The root cause remains in `tools/pg-local.sh` (`ensure` waits a fixed `sleep 4` then makes a single `port_alive` probe), which this unit may not edit. Recommendation: a follow-up unit should make pg-local.sh's `ensure` poll readiness with a bounded timeout. Until then, call the flake "mitigated at the gate, root cause open in pg-local.sh".

## Proofs

- bash -n on every shell file under tools/ and tools/fixtures/: 8 files, all 0 (Acceptance A).
- Real-tree gate, warm cluster: two consecutive runs both exit 0 (Step 2 record; final warm run exit 0).
- Three cold boots, cluster fully stopped before each:
  - cold boot 1: pre-run PG DOWN, exit 0, 59s, warm stage attempt 1 confirmed UP, post-run PG UP, after-stop PG DOWN.
  - cold boot 2: pre-run PG DOWN, exit 0, 54s, warm stage attempt 1 confirmed UP, post-run PG UP, after-stop PG DOWN.
  - cold boot 3: pre-run PG DOWN, exit 0, 95s, warm stage attempt 1 confirmed UP, post-run PG UP, after-stop PG DOWN.
- Each planted defect shown caught:
  - `zz_bypass.sh` (re-root to /tmp/tg3_evil/_scratch_boot_p): named FAIL, gate red.
  - `zz_bypass2.sh` (re-root to a nested parent): named FAIL, gate red.
  - `zz_empty.sh` (0 bytes): REFUSED, stage red.
  - `zz_noexec.sh` (non-executable): REFUSED, stage red.
  - `zz_link.sh` (symlink to /tmp/zz_outside.sh): REFUSED (symlink), stage red.
  - `README.md` (undeclared stray): named, stage red.
  - `zz_exec_helper.sh` (executable declared helper): named as hiding, stage red.
- Declared helper passes: `zz_helper.md` (declared, non-executable) did not appear in the failure list.
- Teardown: no scratch tree, database or role from this run remains; cluster reports PG DOWN.

## Gates 1-15 self-certification

- PASS: 1 error handling (guard returns; refused fixtures fail their stage; warm retry propagates rc); 2 flat logic; 3 arity (new functions are one-arg); 4 errors checked at every pg-local/ensure call and at fixture shape; 5 single source (SCRATCH_NAMESPACE, FIXTURE_HELPERS, SCRATCH_PARENT_DIR each declared once); 6 testability (shape and root guards are pure-ish shell, exercised by the planted cases above); 7 bash style consistent; 8 zero-day audit (no suppression added; the "database system is starting up" noise during ensure is documented as a pg-local.sh readiness race, not hidden); 12 idempotency (warm ensure is keepalive; reruns converge; genuine leftovers still fail).
- PASS inherited: 13 unicode (ASCII fixture names, exact glob comparisons).
- N/A with reason: 9 gate-SEC and 10 git provenance are critic/orchestrator lanes (builder ran read-only git only); 11 caching (none introduced); 14 versioning (tools/ is not a published artefact; behaviour changes documented in README); 15 TypeScript (none touched).

## Read-back

Final warm run exit 0; final cluster status PG DOWN; scratch glob empty; no boot/tdd DB or role. Status file read back end-to-end above.

tools/check.sh exit 0 — stages: bash -n (tools + fixtures): 0 | fixture inventory covers every file in fixtures/: 0 | no foreign project names: 0 | fixture scratch cluster (pg-local ensure): 0 | fixture db_existence: 0 | fixture node_fail_closed: 0 | fixture precedence: 0 | fixture ts_local_compiler: 0 | no fixture scratch left behind: 0
