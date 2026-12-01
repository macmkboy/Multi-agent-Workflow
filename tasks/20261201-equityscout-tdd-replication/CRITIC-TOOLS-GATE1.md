# CRITIC — TOOLS-GATE1 (derived fixture inventory + self-sweeping scratch_make)

Blind review of local commit `3c93763` "fix(tools): fixture inventory derived from one source so a new
fixture cannot be inert; scratch_make sweeps its own parent after abnormal exits", not pushed. Read first:
`CRITIC-BOOTSTRAP-R5.md` (the warn on the duplicated inventory and the note on stale scratch parents) and
`TOOLS-GATE1-STATUS.md`. Gates 1-15 plus the dependency policy. No git writes, no `.env`,
`/workspace/clinic-booking-py` and `/workspace/equityscout` untouched. Every probe ran in the throwaway
copy `/workspace/_scratch_tg1c/tools` with `BOOT_TDD_SCRATCH_ROOT` re-rooted inside that copy; the copy,
its scratch trees and the cluster are gone/stopped. Commit shape: `3c93763` is two docs commits below HEAD
(`90f898c`, `167fe7c`, docs only) and touches exactly three files — `tools/check.sh` (+21/-4),
`tools/fixtures/fixture_lib.sh` (+36/-2), `tools/bootstrap-tdd-README.md` (+4/-1).

## Verdict: PASS-with-notes

The central claim is real and I could not defeat it for the documented fixture shape: the inventory is a
single directory-derived list (`fixture_names` globbing `fixtures/*.sh` minus `fixture_lib.sh`, exposed as
`FIXTURE_NAMES`), `check.sh` runs exactly that list in one loop, and a sixth `*.sh` fixture executes on its
own, leaves its debris, and turns the gate red at stage 1. The sweep is confined in every reachable
configuration I could construct for the default and empty-string root. What survives are narrower
silent-ignore paths (a non-`*.sh` fixture, a fixture in a subdirectory, and a fixture that overrides its own
scratch root) plus a sweep failure that prints FAIL without failing the stage. None of them reproduces the
original defect — a whole fixture in the fixtures directory never running — and none is a reason to narrow
the sweep; they are guard-rails worth adding.

## Verification table (B = builder-claimed, C = critic-verified)

| # | Check | Result | Provenance |
|---|---|---|---|
| 1 | `bash tools/check.sh`, run 1 on the real tree | **rc=1**: `fixture db_existence: 1`, other three fixtures 0, leftover stage 0, `NOT DONE` | C |
| 2 | `bash tools/check.sh`, run 2 on the real tree | rc=0, `DONE: tools/check.sh exit 0`, zero `FAIL` lines | C |
| 3 | `bash tools/fixtures/db_existence.sh` twice in isolation | rc=0, `db_existence: assertions green` both times, `DONE: check.sh exit 0` reached | C |
| 4 | Inventory derived from one source | `fixture_names()` globs `"$d"/*.sh`, skips `fixture_lib.sh`, prints basenames; `FIXTURE_NAMES` assigned once at line 82 | C |
| 5 | `check.sh` consumes only that list | single `for name in $FIXTURE_NAMES` loop; empty inventory is an explicit stage failure (`no fixtures found`) | C |
| 6 | Sixth fixture, standard name, leaves debris (copy) | executed automatically (`RUN-MARKER zz_six`, `fixture zz_six: 0`), debris under its parent, `LEFTOVER scratch trees`, `NOT DONE`, rc=1 | C |
| 7 | Sixth fixture with unexpected extension (`zz_bad.bash`) | never executed, zero mentions in gate output, no scan of it | C |
| 8 | Fixture in a subdirectory (`fixtures/sub/zz_sub.sh`) | never executed, zero mentions (`*.sh` is not recursive) | C |
| 9 | Fixture overriding `BOOT_TDD_SCRATCH_ROOT` to a non-`_scratch_boot*` path and leaving debris | fixture executed, debris survived at `<altroot>/zz_alt/{tmp,debris}`, leftover stage printed `no fixture scratch left behind: 0` | C |
| 10 | Fixture that exits 0 and registers nothing | runs as a green stage (`fixture zz_noop: 0`), no assertion, no output | C |
| 11 | Sweep on a stale entry (normal case) | `swept 1 stale entr(y|ies) under .../demo`, stale file gone, new TMP created, `scratch_remove` cleaned everything | C |
| 12 | `BOOT_TDD_SCRATCH_ROOT=""` | resolves to `/workspace/_scratch_boot_tdd` (`:-` treats empty as unset) — safe | C |
| 13 | `scratch_make ""` (empty fixture name) | `SCRATCH_PARENT` becomes `$SCRATCH_ROOT/`, the glob sweeps every sibling directly under the root: planted `blast/someone-elses-file` was deleted, only the new mktemp dir left | C |
| 14 | Broad root (`BOOT_TDD_SCRATCH_ROOT=/workspace/.../broad`) with a foreign dir named like the fixture | `broad/victim/precious.txt` deleted; no check that the root carries the `_scratch_boot*` namespace | C |
| 15 | Sweep reports failure rather than ignoring it | `rm -rf ... || echo "FAIL could not sweep..."` — prints FAIL, returns 0, does not increment `FAILS`, so the stage stays green (source-verified, lines 101-102) | C |
| 16 | No third copy / stale comment | no hand-written fixture list anywhere in `tools/`; only `FIXTURE_NAMES` reads at check.sh:76,85 and lib:82; the old four `run_stage` lines are gone | C |
| 17 | Consistency of consumers: stage loop, leftovers message, syntax scan, foreign-name scan | loop and message share `FIXTURE_NAMES`; syntax scan and foreign-name scan use `*.sh` / `fixtures/*.sh` globs, so they agree with the inventory by construction | C |
| 18 | `entr(y|ies)` wording | prints `swept 1 stale entr(y|ies)` — cosmetic, unambiguous in context | C |
| 19 | Newline-laden `FIXTURE_NAMES` | unquoted in `for name in $FIXTURE_NAMES`: IFS splits on newlines correctly; line 76's message prints the inventory across several lines (cosmetic misreport). A name containing a space would split into two names and fail loudly (`fixtures/<word2>.sh` → bash 127), not silently | C |
| 20 | `bash -n` on every shell file under `tools/` and `tools/fixtures/` (8 files) | all 0 | C |
| 21 | No scratch left after the runs | no `/workspace/_scratch_boot*` tree, nothing scratch-named at `/workspace` | C |
| 22 | Cluster/roles/databases after review | `pg-local.sh stop` → `server stopped`, `PG DOWN 127.0.0.1:5433`; no `boot%` database or role matched by the drop query | C |
| 23 | grep sweep of `rm -f`/`|| true`/skips in the changed hunks | none; no new suppression | C |
| 24 | Gate-5 single-definition claim (B) | holds for the fixture inventory | B, confirmed C |
| 25 | Gate-12 "sweep judged safe" claim (B) | holds for the default and empty root; false for an empty fixture name and an unvalidated broad root | B, qualified C |
| 26 | Dependency policy (stdlib first, no new package, no network) | no new dependency, no network path added | C |

## Findings

1. **warn — gate 5 (correctness), silent-ignore survivors.** Three shapes still disappear without a word:
   a `fixtures/*.bash` (or any non-`.sh`) fixture, a fixture inside `fixtures/<subdir>/`, and a fixture
   that exports its own `BOOT_TDD_SCRATCH_ROOT` (test 7-9). The first two are never executed and never
   mentioned; the third executes but its leftovers are invisible to the leftover stage, which globs only
   `$(dirname "$SCRATCH_ROOT")/_scratch_boot*` and therefore printed `clean: no scratch tree left` while
   `<altroot>/zz_alt/debris` sat on disk. The original defect (an inert `${name}.sh` in `fixtures/`) is
   closed; the class "a fixture-looking file in `fixtures/` is silently not a fixture" is not.
   **Disposition: FIX (cheap)** — reject unexpected files with one line in `no_scratch_leftovers` or a new
   stage (`find fixtures -mindepth 1 -maxdepth 1 ! -name '*.sh'`), and either drop the `BOOT_TDD_SCRATCH_ROOT`
   override from the fixtures or assert the fixture's root matches the `_scratch_boot*` namespace.
2. **warn — gate 12 (edge/robustness), sweep blast radius under degenerate inputs.** `scratch_make` has no
   guard on either input. `scratch_make ""` makes `SCRATCH_PARENT="$SCRATCH_ROOT/"`, and the glob then
   deletes every sibling directly under the scratch root — proven, a planted `someone-elses-file` was
   removed (test 13). A broad `BOOT_TDD_SCRATCH_ROOT` with no namespace check wipes any directory whose
   name matches a fixture name — proven, `broad/victim/precious.txt` was removed (test 14). Today no caller
   passes an empty name and the default root is correct, so this is latent, not live; the only guard is
   the operator's environment variable. **Disposition: FIX (two lines)** — `[ -n "$name" ] || return 1`, and
   refuse a root that does not end in `_scratch_boot*`.
3. **warn — gate 1 (error handling), a failed sweep does not fail anything.** `rm -rf -- "$SCRATCH_PARENT"/* ||
   echo "  FAIL could not sweep stale entries under $SCRATCH_PARENT"` prints the word FAIL, then falls
   through to `mktemp`, returns 0, and the fixture's `FAILS` counter is untouched, so `fixture_report`
   exits 0 and the stage stays green (lines 101-102). The output claims a failure the exit code denies —
   exactly the reporting pattern the fixture library exists to prevent. **Disposition: FIX** — increment
   `FAILS` (or `return 1`) on that branch.
4. **warn — gate 11 (reproducibility), first run of the gate was red.** Run 1 on the real tree exited 1 with
   `fixture db_existence: 1`; run 2 and two isolated `db_existence.sh` runs were green. I deleted the run-1
   capture before reading its failing assertion, so I cannot name the trigger: it is either first-run state
   dependence in `db_existence` or an environment flake. The unit's done-criteria ("run it twice, both
   green") is met on the second and every later attempt, but a done-gate that is red once and green after
   is not hermetic. **Disposition: FIX-OR-INVESTIGATE** (not blocking this unit; `db_existence` is outside
   its diff).
5. **note — gate 12 (cosmetics).** `entr(y|ies)` is ugly but unambiguous; the newline-laden `FIXTURE_NAMES`
   is only misreported by the single-line leftovers message (test 19), and because the loop is unquoted it
   would fail loudly, not silently, on a name with a space. No action required.

## Design ruling

Keep the derived inventory and the self-sweep; the sweep must not be narrowed — its scope is the fixture's
own private parent in every reachable case, and widening the leftover stage to the fixture's own root plus a
non-empty-name guard is the correct hardening, not a retreat.

I read the diff, the two prior reports and the status file, copied `tools/` to a throwaway tree and drove
eight probe shapes through it: a sixth `*.sh` fixture executes and its debris fails stage 1, a `.bash`
fixture and a subdirectory fixture are silently skipped, a fixture that moves its own scratch root leaves
invisible debris behind a `clean: 0` message, an empty fixture name sweeps every sibling under the root and
a broad root wipes a foreign directory named like the fixture, the normal-case sweep works and cleans up,
and a failed sweep prints FAIL without failing the stage. On the real tree `bash -n` was clean on all eight
shell files, run 2 of `bash tools/check.sh` was fully green, run 1 was red on `db_existence` and would not
reproduce in two isolated reruns (I destroyed that output before reading it). No stale second inventory
survives, the leftover-stage message and the stage loop share the one list, and the copy, its scratch trees,
every scratch tree under `/workspace`, the fixture databases and roles are gone with the cluster reporting
PG DOWN. I recorded PASS-with-notes: the unit closes the inert-fixture defect it was written for, while
three narrow silent skips, a printed-but-unenforced sweep failure and one non-reproducible red first run
are the notes.
