# TOOLS-GATE5-STATUS — unit TOOLS-GATE5 (backlog 2): scratch symlink containment

Run 20261201-equityscout-tdd-replication. Repo /workspace/multiagent. No commits, no pushes (orchestrator holds them).
Files this unit touches: tools/fixtures/fixture_lib.sh, tools/check.sh, tools/bootstrap-tdd-README.md, this file.
NOT touched: tools/pg-local.sh (critic-reviewed at HEAD), /workspace/clinic-booking-py, /workspace/equityscout, any .env.

## Step 0 — verify-before-fix (read from disk, not memory)

- `git log -1 --format="%h %s"` at start: `ef9feb7 docs(runs): PG-LOCAL-RECOVER2 critic PASS ...`. The dispatcher's stated HEAD `57da59c` is older than this (the repo moved on with the PG-LOCAL-RECOVER commits); `git status --porcelain` shows no modification under tools/, so nothing here is "already fixed in a newer commit" and nothing is a re-apply of a reverted fix.
- Scratch cluster 5433 confirmed UP at start (`bash tools/pg-local.sh status` -> `PG UP 127.0.0.1:5433`), left UP and provisioned.

### The residual, exactly as recorded

- CRITIC-TOOLS-GATE3.md finding 2 (note): `scratch_root_ok` is a pure string check — there is no `-L` test on the root, so a symlinked scratch root (e.g. `/workspace/_scratch_boot_evil -> anywhere`) passes the namespace + parent rules and `scratch_make` then creates through it, outside the declared parent. The critic recorded it as a note only because the leftover glob still sees the debris, and explicitly owed the `-L` hardening forward.
- TOOLS-GATE3-STATUS.md (finding-1 closure) and tools/bootstrap-tdd-README.md:311-319 both claim a root is accepted if it is "the declared root or a descendant of it, directly inside SCRATCH_PARENT_DIR". Those clauses contradict each other: scratch_root_ok's second case rejects `"$SCRATCH_PARENT_DIR"/*/*`, and the declared root sits directly inside SCRATCH_PARENT_DIR, so every descendant is rejected. The descendant branch is dead code and the claim is misleading. (CRITIC-TOOLS-GATE4.md / 4F / 4R carry no scratch-symlink finding; their residuals are pg-local timing.)
- Live code confirmed on disk at HEAD: scratch_root_ok = three `case` blocks, no symlink test; scratch_make calls `mkdir -p "$SCRATCH_ROOT/$name"` with no `-L` guard on the child, then sweeps `rm -rf -- "$SCRATCH_PARENT"/*`.

## Plan (checkpoint after each step)

1. fixture_lib.sh: add `scratch_symlink_free` (refusal when a scratch path, or any component above it, is a symlink) and `scratch_declared_location` (physical containment of what was actually created); call both in scratch_make; name any symlinked child found by the stale sweep and remove it as a link only; correct the dead "descendant" claim in scratch_root_ok's comment and error message; scratch_root_ok keeps only the string job.
2. check.sh: leftover stage names a symlinked scratch root instead of trusting the glob; comment wording updated. No other behaviour change.
3. bootstrap-tdd-README.md: wording fix for the scratch-root bullet + the new symlink refusal.
4. Verify: planted symlinked fixture scratch child -> NAMED refusal, nothing created at the target, no debris; A/B proof against the pre-fix library (extracted with `git show HEAD:` into a throwaway dir); a permanent fixture regression test; all existing fixtures green; warm `bash tools/check.sh` green incl. the coverage stage; `bash -n` on every shell file.
5. Closing paragraph + gates 1-15 self-cert.

## Diff record

(step 1 in progress)

## Step 1 — fixture_lib.sh (done)

`git diff --stat` for this step: `tools/fixtures/fixture_lib.sh` only. New functions, all small and single-job:

- `scratch_symlink_free` (1 arg): absolute-path check, then walks the path and every component above it with
  `[ -L ]`; any symlink is a NAMED refusal that prints the link and its target and says why nothing is created
  there. Nothing dereferences: `-L` tests the link itself, `readlink` only prints it.
- `scratch_declared_location` (2 args: created dir, the dir it must sit directly inside): asks the filesystem
  (`cd … && pwd -P`) where the directory really is; refuses when the physical path differs from the declared
  one (a component resolved through a symlink) or when it does not sit directly inside the declared parent.
- `scratch_make_rollback` (0 args): on any refusal after a creation, `rmdir`s only what this call created.
  `rmdir` cannot remove a symlink and cannot remove a non-empty directory, so a rollback can neither delete a
  link's target nor anything it did not create — a refusal leaves no debris.
- `scratch_root_ok`: the dead descendant branch is gone. It now accepts **exactly** `"$SCRATCH_ROOT_DECLARED"`
  (still requiring it to sit directly inside `SCRATCH_PARENT_DIR` and match the namespace), and its comment says
  so: the old "or a descendant of it" promised a containment the `"$SCRATCH_PARENT_DIR"/*/*` rule already
  rejected, so the branch was dead code. Its job is strings only; symlink refusal is a separate function's.
- `scratch_make` order is now: name → string containment → `scratch_symlink_free $SCRATCH_ROOT` → mkdir root →
  `scratch_declared_location $SCRATCH_ROOT $SCRATCH_PARENT_DIR` → **`scratch_symlink_free $SCRATCH_ROOT/$name`
  (the planted child, checked BEFORE any mkdir, so nothing is created through it)** → mkdir parent →
  `scratch_declared_location $SCRATCH_PARENT $SCRATCH_ROOT` → symlink scan of the parent (a symlinked child is
  named, removed as a LINK only — `rm` never follows a symlink operand — the rest of the stale sweep runs so the
  refusal leaves nothing behind, and the fixture then FAILs with a named reason instead of running) → mktemp.
- The error wording of the root refusal now says "must be exactly the declared root … re-rooting scratch into
  another directory, or deeper than the declared root, is not allowed" — matching what the guard does.
- `bash -n` clean 8/8 after the edit (tools/*.sh + tools/fixtures/*.sh).

## Step 1 verification (scratch cluster 5433 UP, used, left UP)

T-A — planted symlinked **fixture scratch child** against the real fixture:
```
ln -sfn /tmp/tg5_escape /workspace/_scratch_boot_tdd/db_existence   (target contains important.txt)
bash tools/fixtures/db_existence.sh
  REFUSED: /workspace/_scratch_boot_tdd/db_existence is a symlink to /tmp/tg5_escape - fixture scratch is
  never created through a symlink: what would be created there lives outside /workspace, and mkdir, mktemp
  and the stale sweep would each act on that target instead of on fixture scratch
  db_existence rc=1
target after: only /tmp/tg5_escape/important.txt - nothing created through the link, target file untouched
root after:   only the planted link, left VISIBLE (refusing hides nothing; it is deleted by the test, not by the guard)
```
T-B — planted symlinked **scratch root** (`BOOT_TDD_SCRATCH_ROOT=/workspace/_scratch_boot_evil -> /tmp/tg5_root_target`):
named REFUSED line, `node_fail_closed rc=1`, target's `important.txt` still present, nothing created in or under it.

T-C — A/B against the pre-fix library, identical planted state (`git show HEAD:tools/fixtures/fixture_lib.sh` copied to /tmp, never edited in place):
```
OLD lib: scratch_make zz_probe rc=0  TMP=/workspace/_scratch_boot_ab/zz_probe/7F3yCR
         but (cd "$TMP" && pwd -P) = /tmp/tg5_target_old/7F3yCR   <- scratch physically OUTSIDE the declared parent
NEW lib: scratch_make zz_probe rc=1  TMP unset, REFUSED line naming the link, target contents unchanged
```
Cleanup after each: planted links `rm -f` (link only), `rmdir` the scratch root, `rm -rf` the /tmp targets —
`/workspace/_scratch_boot*` empty and no `/tmp/tg5_*` left. The guard leaves a planted link visible rather than
deleting it (same policy as `fixture_shape_ok` for a symlinked fixture): silently deleting an attacker's artifact
would hide the very condition the gate is reporting. Deletion *of links inside the parent* happens only in the
stale sweep, where they are named first.

## Step 2 — check.sh (done)

`git diff` shows only `no_scratch_leftovers` changed (24 lines, 2 guards + wording); every other stage, the stage
runner, the warm retry and the DONE verdict are byte-identical to HEAD.

- New guard 1: if the declared scratch root is a symlink, the stage names it as a symlink (with its target) and
  returns 1 **without listing** anything - the gate no longer reports the contents of a directory that is not
  physically inside `SCRATCH_PARENT_DIR`.
- New guard 2: each namespace sibling reported as leftover is printed as `X is a SYMLINK to Y` when it is a link,
  so a reader sees the redirection instead of a plain path.
- Comment corrected: the old "debris cannot hide from this stage" claim now says what actually makes that true
  (re-rooting refused by `scratch_root_ok`, symlinked scratch paths refused by `scratch_symlink_free` before
  creation) and states that this stage itself refuses to scan through a link.

Isolated proof (function extracted with `sed` into a throwaway shell, no fixture involved, artifacts removed after):
```
L1 root planted as a symlink -> "…/​_scratch_boot_tdd is a SYMLINK to /tmp/tg5_left - a scratch root must be a
   real directory directly inside /workspace, and this stage does not list through a link"   rc 1
L2 namespace sibling planted as a symlink -> "_scratch_boot_leftover is a SYMLINK to /tmp/tg5_left"           rc 1
L3 clean state -> "clean: nothing left inside …"                                                            rc 0
```

## Step 3 — README wording (done)

`tools/bootstrap-tdd-README.md`: the scratch-root bullet no longer claims a descendant is accepted - it says the
guard accepts **exactly** the declared root, and records that the previous wording described a permission the
depth rule already refused (the claim was corrected instead of the guard loosened). A new bullet documents the
symlink rule end to end: `scratch_symlink_free` before any creation, `scratch_declared_location` after it, the
stale-sweep link handling, and that nothing is dereferenced to make a path look contained. `no_scratch_leftovers`
wording updated to the symlink-naming behaviour. No other README section touched.

## Step 4 — new regression fixture `tools/fixtures/scratch_symlink_guard.sh`

Red-first for a tools-only repo: the behaviour change gets a permanent test instead of a one-off manual planting.
Three planted cases, all cleaned by the fixture's own teardown (its `MY_PARENT` is pinned because the probe calls
reuse `SCRATCH_PARENT`), 15 assertions, all green standalone and inside the gate:

| case | planted condition | asserted |
|---|---|---|
| 1 | symlink standing in for the fixture's scratch child (`$SCRATCH_ROOT/symlink_probe_child -> $TMP/escape_child`) | `scratch_make` rc 1, the REFUSED line names the link **and** its target, target directory stays empty (nothing created through the link) |
| 2 | symlink standing in for the scratch ROOT via the override (`/workspace/_scratch_boot_probe_root -> $TMP/escape_root`, subshell probe) | rc 1, REFUSED line names it, target stays empty |
| 3 | symlink parked among a parent's stale entries beside a genuine stale dir + stale file | rc 1; the link is named; the genuine leftovers are swept ("swept 2 stale entr(y|ies)"); the target's `important.txt` **and** its `inner/` directory survive (the sweep never entered the link); the refused parent itself is rmdir'd by the rollback, so no debris |

plus "no probe artifact left in `$SCRATCH_ROOT`" - the gate's own leftover stage confirms it (it ran green
immediately after this fixture, five times).

## Step 5 — gate run

`bash tools/check.sh` (warm; `TOOLS-GATE5-checksh.log` holds the full run):
```
bash -n (tools + fixtures): 0                 <- 9 files now, all clean (8 pre-existing + the new fixture)
fixture inventory covers every file in fixtures/: 0   <- the new fixture is auto-registered; FIXTURE_HELPERS
                                                        is still the single declaration (fixture_lib.sh only)
no foreign project names: 0
fixture scratch cluster (pg-local ensure): 0
fixture db_existence: 0
fixture node_fail_closed: 0
fixture precedence: 0
fixture scratch_symlink_guard: 0
fixture ts_local_compiler: 0
no fixture scratch left behind: 0
DONE: tools/check.sh exit 0
```
Three consecutive green runs of the same tree; every pre-existing fixture unchanged and green; no
`/workspace/_scratch_boot*` left after any of them.

Cluster note (environment, not this unit): the persistent keeper for 5433 died partway through this unit and the
postmaster was found dead with a stale pidfile on each re-entry. `pg-local.sh ensure` was used (never edited, never
stopped by this unit) and each re-entry printed the recorded-key REAPED note plus `no-live-postmaster-for:` proof
before restarting; the cluster is left **UP and provisioned** (`PG UP 127.0.0.1:5433`, role `clinic` confirmed via
`pg-local.sh sql`, which connects to `clinic_test`, so the scratch identity exists). Nothing here was torn down.

## Scope check

- Touched: `tools/fixtures/fixture_lib.sh` (+116/-…), `tools/check.sh` (+24), `tools/bootstrap-tdd-README.md`
  (+18/-6), new `tools/fixtures/scratch_symlink_guard.sh`, this status file, `TOOLS-GATE5-checksh.log`.
- Untouched: `tools/pg-local.sh` (absent from `git diff`), `tools/bootstrap-tdd.sh`, both app repos, any `.env`.
- No `git add`, no commit, no push - `git status` shows the three modified files and the new fixture still unstaged.

## Gates 1-15 self-cert

- **1 pass** - every assertion verifies one behaviour; the new fixture's cases are one condition each
  (child / root / stale-sweep), and the refusal assertions read the refusal, not a side effect.
- **2 pass** - new guards are early-return one-liners; max nesting 3 (while > if > if) inside the stale-sweep link
  loop and `no_scratch_leftovers`.
- **3 pass** - `scratch_symlink_free` 1 arg, `scratch_declared_location` 2, `scratch_make_rollback` 0,
  `expect_empty`/`expect_present` 2.
- **4 pass** - every mkdir/rm/rmdir/find/cd outcome is checked and named; a failed link removal fails the fixture
  rather than continuing.
- **5 pass** - no new literals: the namespace, parent and root all come from the existing single declarations;
  no ≥5-line duplication (the two containment calls are the same helper pair used at both levels); the single
  `FIXTURE_HELPERS` declaration is untouched and the new fixture needed no declaration.
- **6 N/A/pass** - no UI here; the gate/fixture/library separation is preserved (the library owns the guard, the
  gate only reports).
- **7 pass** - shell style matches the file's existing conventions (one-line comment header per function, `local`
  declarations, `${VAR:-}` under `set -u`).
- **8 pass** - no suppression added anywhere; nothing was renamed to dodge a check. The change closes a
  path-containment hole (link redirection of a scratch root/child, and a sweep that would act on a link's target)
  rather than hiding it, and the refusal text is written for a reader who has never seen the code.
- **9 pass (as security review)** - the defect class fixed here is symlink-based write/delete escape from a
  sandboxed scratch namespace; the fix refuses rather than dereferences, and a planted link is left visible for
  the operator instead of being silently deleted (same policy as `fixture_shape_ok`).
- **10 N/A** - orchestrator handles commit/push; no git writes were run (only `git show`/`git diff`/`git status`).
- **11 N/A** - no cache involved.
- **12 pass** - re-running the gate and re-running `scratch_make` converge; a refusal removes what it created and
  leaves nothing that a later run would trip over (proven by the three green runs and the green leftover stage).
- **13 N/A** - no user-facing strings added; paths are printed verbatim.
- **14 pass** - no dependency added (stdlib shell only, dependency policy respected); no shipped API changed - the
  one behaviour change a reader could notice is that a deeper-than-declared scratch root is now described as
  refused, which is what the guard had already been doing.
- **15 N/A** - no TypeScript in this unit (the TS behaviour is covered by the untouched `ts_local_compiler`
  fixture, still green).

## Closing paragraph

TOOLS-GATE5 closes the scratch-symlink residual from CRITIC-TOOLS-GATE3 finding 2 in `tools/fixtures/fixture_lib.sh`
without touching `tools/pg-local.sh`: `scratch_symlink_free` refuses (by name, printing link and target) any scratch
root or fixture scratch child that is a symlink, or any scratch path with a symlinked component above it, and
`scratch_declared_location` then asks the filesystem where a created directory actually is and refuses if it is not
directly inside its declared parent, with `scratch_make_rollback` rmdir-ing only what the refused call created so a
refusal leaves no debris. The planted-symlink tests are decisive: with the current library a symlinked fixture
scratch child gives a named REFUSED line, rc 1, nothing created at the target and the target's file untouched, and an
A/B against the pre-fix library copied from `git show HEAD:` proves the hole was real - the old `scratch_make`
accepted the same plant, rc 0, with a TMP declared under `/workspace/_scratch_boot_ab/zz_probe/…` that was
physically `/tmp/tg5_target_old/…`, i.e. scratch outside the declared parent. The same-rule treatment of a symlinked
root, of a symlink hiding among a parent's stale entries (link named and removed as a link only, genuine leftovers
still swept, target directory and its file provably untouched), and of the leftover stage (which now names a
symlinked root or sibling instead of listing through it) are all covered, and a new auto-registered fixture
(`scratch_symlink_guard.sh`, 15 assertions) keeps them permanently in the gate. `tools/check.sh` stayed green -
three consecutive runs, `bash -n` 9/9, inventory/coverage stage green with `FIXTURE_HELPERS` still a single
declaration, all four pre-existing fixtures green, no scratch left behind - and the second half of the residual was
a wording defect rather than a code one: the "declared root or a descendant of it" claim in the library comment, its
error message and the README described a permission the depth rule had already refused, so the descendant branch was
removed and all three texts now state that exactly the declared root is accepted, which is what `scratch_make`
actually creates under. Nothing was committed or pushed; the scratch cluster 5433 was left UP and provisioned after
its keeper died mid-unit (each re-entry was handled by `pg-local.sh`'s own recorded-key reaper).

## Addendum - state at the end of this unit

`bash tools/pg-local.sh status` at hand-off: **PG UP 127.0.0.1:5433**, scratch role `clinic` / database
`clinic_test` provisioned (verified with `pg-local.sh sql`, which connects to `clinic_test` itself). The keeper
process died four times during the unit and each re-entry found a dead postmaster with a stale pidfile; `pg-local.sh`
handled every one with its recorded-key REAPED note and the `no-live-postmaster-for:` proof before restarting, so no
orphaned shared memory or pidfile was carried over. Whatever is reaping the keeper is an environment matter outside
this unit's file set - nothing in these edits stops a cluster, and no `stop` was ever called here.
Working tree at hand-off: `tools/bootstrap-tdd-README.md`, `tools/check.sh`, `tools/fixtures/fixture_lib.sh`
modified, `tools/fixtures/scratch_symlink_guard.sh` added, `tools/pg-local.sh` absent from the diff - **nothing
staged, no commit, no push**. No `/workspace/_scratch_boot*` and no `/tmp/tg5_*` test artifact remains.
