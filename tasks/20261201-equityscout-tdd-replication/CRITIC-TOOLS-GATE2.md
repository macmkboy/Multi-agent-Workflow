# CRITIC — TOOLS-GATE2 (fixture-shape rejection, scratch guards, sweep failure propagation, warm cluster)

Blind review of local HEADs `06eee04` ("reject unrecognised fixture shapes, guard scratch-root namespace
and empty names, failed sweep now fails the stage") and `eb09509` ("warm the scratch cluster once per gate
run (flake-with-cause: cold-start red runs) + full TOOLS-GATE2 record"). Neither is pushed. Read first:
`CRITIC-TOOLS-GATE1.md` (four follow-ups: non-`.sh`/subdirectory fixtures, root override, degenerate
inputs, sweep-failure leak) and `TOOLS-GATE2-STATUS.md` Steps 1-9. Gates 1-15 plus the dependency policy.
No git writes, no `.env`, `/workspace/clinic-booking-py` and `/workspace/equityscout` untouched. All probes
ran in a throwaway copy at `/workspace/_scratch_tg2c` with `BOOT_TDD_SCRATCH_ROOT` re-pointed inside it
(except the two real-tree gate runs, which used the same re-pointed root so nothing landed in the default
`/workspace/_scratch_boot_tdd`). Copy, scratch trees, probe fixtures and cluster are gone; cluster reports
`127.0.0.1:5433 - no response` and `server stopped`. Commit shape (`git show --stat`): `06eee04` touches
exactly `TOOLS-GATE2-STATUS.md`, `tools/bootstrap-tdd-README.md`, `tools/check.sh` (+19/-3),
`tools/fixtures/fixture_lib.sh` (+52/-3); `eb09509` touches `TOOLS-GATE2-STATUS.md`,
`tools/bootstrap-tdd-README.md`, `tools/check.sh` (+9). No other file is touched by either commit.

## Verdict: PASS-with-notes

All four GATE1 follow-ups are genuinely fixed at runtime, not merely reported, and the fifth defect (a failed
sweep printing FAIL without failing anything) now returns 1 and reddens the stage. The new guards refused
every shape I aimed at them except one: a fixture may still re-root its scratch to any directory whose
basename matches `_scratch_boot*`, and debris left there is invisible to the leftover stage, which scans
only `dirname(default root)/_scratch_boot*`. That is contained (the sweep can only ever delete inside a
`_scratch_boot*` directory) but it hides content from the gate, so it is a warn, not a pass. Two smaller
notes: the inventory stage breaks on a legitimate `fixtures/README.md`, and the warm stage does not make a
cold run deterministic — in my first genuinely cold run the warm-up itself failed with `PG FAILED` and the
gate went red there. It fails closed and names the stage, which is better than the old flake, but
"cold ⇒ green" is not established.

## Verification table (B = builder-claimed, C = critic-verified)

| # | Check | Result | Prov. |
|---|---|---|---|
| 1 | Real-tree `bash tools/check.sh`, run 1 (cluster genuinely cold, builder left it PG DOWN) | **rc=1**: `fixture scratch cluster (pg-local ensure)` printed `PG FAILED` / `FAIL scratch cluster could not be started`, stage **1**; `fixture db_existence: 1`; `NOT DONE` | C |
| 2 | Real-tree `bash tools/check.sh`, run 2 (warm) | **rc=0**: `DONE: tools/check.sh exit 0`; stages: bash -n 0 \| inventory 0 \| foreign names 0 \| warm cluster 0 \| db_existence 0 \| node_fail_closed 0 \| precedence 0 \| ts_local_compiler 0 \| leftovers 0 | C |
| 3 | Replay: `fixtures/zz_ext.bash` | inventory stage **1**, `FAIL unrecognised files under fixtures/`, gate `NOT DONE` rc=1 | C |
| 4 | Replay: `fixtures/sub/zz_sub.sh` | inventory stage **1**, names `sub/zz_sub.sh` ("found, NOT run"), gate rc=1 | C |
| 5 | Replay: fixture overriding its own root (`export BOOT_TDD_SCRATCH_ROOT=…/altroot` before sourcing) | `FAIL zz_alt: scratch root outside the declared _scratch_boot* namespace`, stage **1**, gate rc=1, `altroot` **never created** | C |
| 6 | Replay: empty name to the sweep | `scratch_make ""` rc=1, refused before mkdir/sweep; planted sibling `someone-elses-file` **SURVIVED** | C |
| 7 | Replay: broad root aimed at a foreign dir named like a fixture (`…/broad/precedence`) | refused rc=1, `precious.txt` **SURVIVED** | C |
| 8 | Replay: genuinely failing sweep | `scratch_make` rc=**1** with `FAIL could not sweep stale entries … a failed sweep must fail the fixture, not merely be printed` (rm forced to fail); the same fixture exits 1 and its stage prints `: 1`; propagation to gate exit proven by row 5's stage-1 → rc-1 path and by `run_stage` lines 16-19 | C |
| 9 | Name with spaces / metacharacters / traversal (`a b`, `x;rm`, `../escape`, `evil/../x`) | all rc=1, refused by `fixture_name_ok` (`[!A-Za-z0-9_-]`) | C |
| 10 | Symlinked fixture (`fixtures/zz_link.sh → /tmp/…`) | **accepted**: in the inventory, executed (`OUTSIDE-MARKER`), no complaint | C |
| 11 | Uppercase / wrong extension (`zz_up.SH`, verified via the same branch with `README.md`) | flagged `fixture-shaped file with the wrong extension - found, NOT run` | C |
| 12 | Double extension `zz.sh.sh` | matches `*.sh`, would run as fixture `zz.sh` — source-inferred, not run | C(src) |
| 13 | Scratch root inside the `_scratch_boot*` namespace at a **different parent** (`/tmp/…/_scratch_boot_p`) | **accepted**; debris left there, leftover stage scans only `dirname(default root)` so it stays green | C |
| 14 | Fixture file exists, passes inventory, but is empty / non-executable (0 bytes, mode 644) | runs as a green stage (`fixture zz_empty: 0`), no assertion, no complaint | C |
| 15 | Cold ensure reproducibility | attempt A (run 1): `PG FAILED` rc≠0; attempt B: `PG UP 127.0.0.1:5433` rc=0 — cold start succeeds, not deterministically | C |
| 16 | Cluster stopped mid-run | the DB fixture self-ensures and finished `assertions green` rc=0; when ensure is unavailable the failure is named (`warm rc=127` + `FAIL scratch cluster could not be started`), never a pass | C |
| 17 | Warm stage on a host without `pg-local.sh` | rc=127, `FAIL scratch cluster could not be started` (named; no silent skip) | C |
| 18 | Legitimate non-fixture file in `fixtures/` (`README.md`) | reported `wrong extension - found, NOT run`; stage would exit 1 | C |
| 19 | `bash -n` every shell file under `tools/` and `tools/fixtures/` | 8 files, all 0 (gate stage 1) | C |
| 20 | Commit scope | only `tools/` files plus the run record; no product code, no other tree | C |
| 21 | Scratch / DB / role / cluster at close | no `/workspace/_scratch_boot*`, no `_scratch_tg2c`, cluster `server stopped` / `no response`; direct `pg_database LIKE 'boot%'` audit **not completed** (connected as `postgres`, role absent, cluster stopped first) | C/partial |
| 22 | Flake conclusion (B: "flake-with-cause, environment, gate-side warm-up added") | partially supported: cold-start race is real and now named; "cold ⇒ green" **not** confirmed (row 1) | B, qualified C |

## Findings

1. **warn — gates 12 and 5 (containment), residual root-relocation hole.** `scratch_root_ok` validates
   only `basename "$root"` against `_scratch_boot*`, not its parent. A fixture that exports
   `BOOT_TDD_SCRATCH_ROOT=/tmp/anything/_scratch_boot_p` before sourcing the library is accepted, creates
   `/tmp/anything/_scratch_boot_p/<name>`, sweeps inside it, and can leave debris there. `no_scratch_leftovers`
   globs only `$(dirname "$SCRATCH_ROOT")/${SCRATCH_NAMESPACE}` with check.sh's own root, so the debris is
   invisible and the gate stays green (verified: `made /tmp/tg2c_evil/_scratch_boot_p/zz_hide, leaving
   debris`). Blast radius stays inside a `_scratch_boot*` directory, so this cannot delete ordinary user
   content, but it does hide a fixture's debris from the stage whose whole job is to see it. FIX: require
   `dirname "$root"` to equal `dirname` of the default root (one comparison), or scan the parent of every
   overridden root the fixtures declare.
2. **warn — gate 12 / flake claim, cold run is not deterministic.** Run 1 started from a genuinely cold
   cluster and the new warm stage itself failed (`PG FAILED` → `FAIL scratch cluster could not be started`,
   stage 1, gate red); the next cold attempt started fine. So the intermittent red is now surfaced early and
   by name instead of as four unrelated fixture assertion failures — a real improvement — but "run the gate
   from a genuinely cold cluster and confirm green" does not reproduce reliably. The captured evidence in
   the status file (pg.log timestamps, five warm attempts rc 0, my original red run sitting in a cold-start
   context) still supports "flake with cause, environment"; a *fixture* defect is not fully excluded, because
   the one cold failure I reproduced happened before any fixture ran. What would settle it: a readiness
   retry inside `warm_scratch_cluster` (e.g. up to three `ensure` attempts with a short sleep) plus N≥5
   cold-boot runs each with its own pg.log slice, red runs included.
3. **warn — gate 5 (usability), the inventory stage rejects legitimate layouts.** Every file under
   `fixtures/` that is not a top-level `*.sh` fails the stage, and the only exemption is the hard-coded name
   `fixture_lib.sh`. A `README.md`, a shared helper (`common.sh` becomes a mandatory runnable fixture), or a
   data file all turn the gate red. This repo has no such file today, so it is not a live defect, but the
   stage's rule is "nothing unrecognised", not "nothing unreachable", and the difference will bite the first
   person who documents the fixtures. FIX: a short allowlist (README*, *.md, a `lib/` subdirectory the
   library sources) or move docs out of `fixtures/`.
4. **note — gate 6 (testability/behaviour), a symlinked fixture executes out-of-tree code.** `fixtures/*.sh`
   follows symlinks, `[ -f ]` passes, the inventory lists it and the gate runs it. Nothing is hidden, so it is
   not a bypass, but a fixture can live outside the directory the gate claims to govern.
5. **note — gates 1/12, silent no-ops.** An empty (0-byte) or non-executable `*.sh` still runs as a green
   stage with zero assertions; the gate cannot distinguish a real fixture from a placeholder. Harmless today
   (the four real fixtures assert), worth a minimum-output or assertion-count check only if fixtures become
   numerous.
6. **note — gate 4 (verification completeness), DB/role teardown not independently audited.** The cluster was
   already stopped when I reached the audit and `postgres` is not the harness role, so my `pg_database LIKE
   'boot%'` query failed on authentication rather than returning rows. The gate's own DB fixture created and
   dropped its test database green in run 2, and the builder's Step 8 record shows 0 rows for both queries;
   I could not add independent evidence.
7. **note — gate 11 / dependency policy, no new dependency, one new hard requirement.** The warm stage adds
   no package and no network path; it does make `pg-local.sh` a mandatory file for `check.sh` (absent →
   rc=127, named failure). The gate was already DB-bound through `db_existence`, and the script's exclusion is
   declared in `no_foreign_names`, so nothing new is baked in and no machine-specific path was added by these
   commits.

`tools/check.sh` is now trustworthy as this repo's done-gate: every defeat I replayed fails closed at a named
stage, no path I constructed reaches a green verdict with debris or an unrun fixture outstanding, and the two
real runs ended `NOT DONE` (cold, warm stage named) and `DONE exit 0` (warm).

PASS-with-notes: the four GATE1 follow-ups are fixed in behaviour and the sweep failure now propagates to the stage and to the gate exit, verified by replay rather than by reading the diff. The new guards refused malformed names, traversal, an over-broad root and a foreign root on attempt, and the only way past them I found re-roots scratch into another directory whose basename still matches the `_scratch_boot*` namespace, which hides that fixture's debris from the leftover stage without touching anything outside the namespace. The warm-up stage turns the old intermittent fixture failures into one named early failure, but my first genuinely cold run failed at that stage, so a cold cluster is not yet guaranteed green and I would want a readiness retry plus repeated cold-boot evidence before calling the flake closed. Two smaller notes stand: a README or shared helper in `fixtures/` now breaks the inventory stage, and an empty non-executable fixture passes as a silent green stage. Nothing here blocks shipping to the done-gate, and no scratch, database or cluster state survives this review.
