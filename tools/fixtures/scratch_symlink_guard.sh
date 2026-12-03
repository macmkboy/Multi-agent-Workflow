#!/usr/bin/env bash
# Fixture - scratch symlink containment (TOOLS-GATE5, closing CRITIC-TOOLS-GATE3 finding 2): fixture scratch
# is never created through, or swept through, a symlink. Eight planted cases, every artifact inside this
# fixture's own scratch tree or a namespace entry this fixture removes on exit:
#   1. a symlink standing in for the fixture's scratch child  -> scratch_make refuses before it creates
#   2. a symlink standing in for the scratch ROOT             -> a subshell run refuses before it creates
#   3. a symlink hiding among a parent's stale entries        -> the sweep names it, removes the link only,
#      sweeps the genuine leftovers so nothing is left behind, and the fixture fails instead of running
#   4. dotfile leftovers alongside such a link (W-1)          -> the sweep removes the dotfiles too, so the
#      rollback's rmdir succeeds and the leftover stage has nothing to name
#   5. a parent holding only a dotfile leftover, no link (W-1) -> the ordinary sweep clears it and proceeds
#   6. the shim-dir resolver asked a fake pg-local.sh whose answer carries `..` (RESIDUALS F-1) -> the answer
#      sits inside the allowlist as TEXT but outside it on disk -> named refusal, decoy left intact
#   7. the same resolver asked a fake pg-local.sh whose answer is a symlink placed inside the expected dir and
#      pointing outside it (RESIDUALS F-2) -> the same named refusal, link and target untouched
#   8. the plain valid resolver answer -> rc 0, the canonical expected dir handed over, stand-in segments
#      cleared and the .meta header kept (the normal recovery path, unchanged)
# Nothing here needs Postgres or the network; the assertions are about what the filesystem ends up holding.
set -uo pipefail
TOOLS="$(cd "$(dirname "$0")/.." && pwd)"
source "$TOOLS/fixtures/fixture_lib.sh"
scratch_make scratch_symlink_guard || exit 1  # this fixture owns this directory and removes all of it on exit
MY_PARENT="$SCRATCH_PARENT"                    # SCRATCH_PARENT is reused by the probe calls below, so pin it

teardown() {  # remove exactly what this fixture created: its temp dir, its own parent, then the root
  if [ -n "${TMP:-}" ]; then rm -rf "$TMP"; fi
  if [ -n "$MY_PARENT" ] && [ -d "$MY_PARENT" ] && [ ! -L "$MY_PARENT" ]; then rmdir "$MY_PARENT" 2>/dev/null; fi
  if [ -n "$SCRATCH_ROOT" ] && [ -d "$SCRATCH_ROOT" ] && [ ! -L "$SCRATCH_ROOT" ]; then rmdir "$SCRATCH_ROOT" 2>/dev/null; fi
}
trap teardown EXIT

expect_empty() {  # label, directory: green only while the directory holds nothing (nothing was created through the link)
  local label="$1" dir="$2" n
  n="$(find "$dir" -mindepth 1 -maxdepth 1 2>/dev/null | grep -c .)"
  if [ "$n" -eq 0 ]; then
    echo "  ok   $label"
  else
    echo "  FAIL $label :: $dir holds $n entr(y|ies) - scratch was created through the link"
    FAILS=$((FAILS + 1))
  fi
}

expect_present() {  # label, path: green only while the path still exists (a sweep or a rollback deleted nothing it does not own)
  local label="$1" path="$2"
  if [ -e "$path" ] || [ -L "$path" ]; then
    echo "  ok   $label"
  else
    echo "  FAIL $label :: $path is gone - something touched content it did not create"
    FAILS=$((FAILS + 1))
  fi
}

# Case 1: the fixture's scratch child is a symlink to a directory that is NOT a scratch parent.
TARGET1="$TMP/escape_child"
mkdir -p "$TARGET1"
PROBE1="$SCRATCH_ROOT/symlink_probe_child"
ln -s "$TARGET1" "$PROBE1"
out1="$TMP/c1.out"
scratch_make symlink_probe_child > "$out1" 2>&1; rc1=$?
expect_rc "case 1 (planted symlinked scratch child) refuses" 1 "$rc1"
expect_line "case 1 names the symlink and its target" "REFUSED: $PROBE1 is a symlink to $TARGET1" "$out1"
expect_line "case 1 says scratch is never created through a symlink" "fixture scratch is never created through a symlink" "$out1"
expect_empty "case 1 created nothing at the link's target" "$TARGET1"
rm -f "$PROBE1"   # link only: the guard deliberately leaves a planted link visible rather than hide it

# Case 2: the scratch ROOT itself is a symlink, declared through the override the guard also covers.
TARGET2="$TMP/escape_root"
mkdir -p "$TARGET2"
ROOT2="$SCRATCH_PARENT_DIR/_scratch_boot_probe_root"   # directly inside the declared parent, matching the namespace
ln -s "$TARGET2" "$ROOT2"
cat > "$TMP/probe_root.sh" <<PROBE
#!/usr/bin/env bash
set -uo pipefail
source "$TOOLS/fixtures/fixture_lib.sh"
scratch_make probe_inner
PROBE
out2="$TMP/c2.out"
BOOT_TDD_SCRATCH_ROOT="$ROOT2" bash "$TMP/probe_root.sh" > "$out2" 2>&1; rc2=$?
expect_rc "case 2 (planted symlinked scratch root) refuses" 1 "$rc2"
expect_line "case 2 names the symlink and its target" "REFUSED: $ROOT2 is a symlink to $TARGET2" "$out2"
expect_empty "case 2 created nothing at the root link's target" "$TARGET2"
rm -f "$ROOT2"

# Case 3: a symlink parked among a parent's stale entries, next to genuine leftovers.
TARGET3="$TMP/escape_sweep"
mkdir -p "$TARGET3/inner"
printf 'must survive\n' > "$TARGET3/important.txt"
PARENT3="$SCRATCH_ROOT/symlink_probe_sweep"
mkdir -p "$PARENT3/stale_dir"
printf 'stale\n' > "$PARENT3/stale_file"
ln -s "$TARGET3" "$PARENT3/redirect"
out3="$TMP/c3.out"
scratch_make symlink_probe_sweep > "$out3" 2>&1; rc3=$?
expect_rc "case 3 (symlink among stale entries) refuses" 1 "$rc3"
expect_line "case 3 names the symlinked stale child and its target" "REFUSED: $PARENT3/redirect is a symlink to $TARGET3" "$out3"
expect_line "case 3 fails the fixture rather than run through the link" "FAIL symlink_probe_sweep: a symlinked child of its scratch parent is a refused condition" "$out3"
expect_line "case 3 still swept the genuine stale entries" "swept 2 stale entr(y|ies) under $PARENT3" "$out3"
expect_present "case 3 left the link target's file untouched" "$TARGET3/important.txt"
expect_present "case 3 left the link target's directory untouched" "$TARGET3/inner"
if [ -e "$PARENT3" ]; then
  echo "  FAIL case 3 left the refused scratch parent behind: $PARENT3"; FAILS=$((FAILS + 1))
else
  echo "  ok   case 3 left no scratch parent behind (rollback rmdirs what it created)"
fi

# Case 4 (FIXTURES-RESIDUALS W-1): the refusal's own "the rest of the sweep runs so nothing is left behind"
# claim, tested against a DOTFILE leftover. The sweep used to list with `find` and remove with
# "$SCRATCH_PARENT"/*, and a glob cannot see a name that starts with a dot: .hidden_stale was counted as swept
# yet survived, the rollback's rmdir failed on the non-empty parent (silently), and the surviving entry is
# exactly what tools/check.sh's no_scratch_leftovers stage names as debris. Four planted entries, one of them a
# link: the link is removed by name, the sweep must take the dotfile dir, the dotfile file and the plain dir,
# and the parent must end up empty enough for rmdir.
TARGET4="$TMP/escape_dotfile"
mkdir -p "$TARGET4"
printf 'must survive\n' > "$TARGET4/important.txt"
PARENT4="$SCRATCH_ROOT/dotfile_stale_sweep"
mkdir -p "$PARENT4/.hidden_stale/inner" "$PARENT4/genuine_dir"
printf 'stale\n' > "$PARENT4/.hidden_stale/inner/deep.txt"
printf 'stale\n' > "$PARENT4/.hidden_marker"
ln -s "$TARGET4" "$PARENT4/redirect"
out4="$TMP/c4.out"
scratch_make dotfile_stale_sweep > "$out4" 2>&1; rc4=$?
expect_rc "case 4 (dotfile leftovers plus a link) refuses" 1 "$rc4"
expect_line "case 4 names the symlinked stale child and its target" "REFUSED: $PARENT4/redirect is a symlink to $TARGET4" "$out4"
expect_line "case 4 swept every entry it listed, dotfiles included" "swept 3 stale entr(y|ies) under $PARENT4 (listed 3, removed 3, left 0)" "$out4"
reject_line "case 4 did not report an uncleared parent it had claimed to sweep" "FAIL the sweep left" "$out4"
expect_present "case 4 left the link target's file untouched" "$TARGET4/important.txt"
if [ -e "$PARENT4/.hidden_stale" ] || [ -e "$PARENT4/.hidden_marker" ] || [ -e "$PARENT4/genuine_dir" ]; then
  echo "  FAIL case 4 left a stale entry (dotfile or plain dir) inside $PARENT4 - a glob sweep survived its own listing"; FAILS=$((FAILS + 1))
else
  echo "  ok   case 4 swept the dotfile dir, the dotfile and the plain dir"
fi
if [ -e "$PARENT4" ]; then
  echo "  FAIL case 4 left the refused scratch parent behind: $PARENT4 (rmdir cannot remove a non-empty parent, and this entry would fail the leftover stage)"; FAILS=$((FAILS + 1))
else
  echo "  ok   case 4 rollback rmdir succeeded because the sweep left the parent empty"
fi

# Case 5 (FIXTURES-RESIDUALS W-1, ordinary path): a parent holding only a dotfile leftover, no link anywhere.
# In a subshell so this fixture's own TMP stays its own. The sweep must clear the dotfile and scratch_make must
# then succeed, which is the case the old glob silently failed.
cat > "$TMP/probe_dotfile.sh" <<PROBE
#!/usr/bin/env bash
set -uo pipefail
source "$TOOLS/fixtures/fixture_lib.sh"
mkdir -p "$SCRATCH_ROOT/dotfile_normal_probe/.hidden_stale"
printf 'stale\n' > "$SCRATCH_ROOT/dotfile_normal_probe/.hidden_stale/deep.txt"
scratch_make dotfile_normal_probe
rc=\$?
scratch_remove
exit "\$rc"
PROBE
out5="$TMP/c5.out"
bash "$TMP/probe_dotfile.sh" > "$out5" 2>&1; rc5=$?
expect_rc "case 5 (dotfile-only leftover, no link) sweeps it and proceeds" 0 "$rc5"
expect_line "case 5 swept the dotfile and said so" "swept 1 stale entr(y|ies) under $SCRATCH_ROOT/dotfile_normal_probe (listed 1, removed 1, left 0)" "$out5"
if [ -e "$SCRATCH_ROOT/dotfile_normal_probe" ]; then
  echo "  FAIL case 5 left its scratch parent behind: $SCRATCH_ROOT/dotfile_normal_probe"; FAILS=$((FAILS + 1))
else
  echo "  ok   case 5 scratch parent removed after a dotfile sweep"
fi

# Cases 6-8 (FIXTURES-CONTAINMENT, closing CRITIC-FIXTURES-RESIDUALS findings F-1 and F-2): resolve_shim_var_dir
# and clear_shim_table_segments live in the shared library yet had NO fixture-level assertion - they were reached
# only indirectly, through db_existence.sh's recovery path, so "the guard holds" was never actually tested here.
# All three cases drive the resolver directly against a fake pg-local.sh stub, and run it through
# shim_clear_attempt - the same caller shape db_existence.sh uses (resolve, then clear ONLY on rc 0) - so what is
# asserted is the filesystem a caller would leave behind, not just a return code.
shim_clear_attempt() {  # two args: pg-local.sh stand-in, the directory its answer must be inside.
  local pgl="$1" want="$2" dir rc
  dir="$(resolve_shim_var_dir "$pgl" "$want")"; rc=$?
  if [ "$rc" -ne 0 ]; then printf '%s\n' "$dir"; return 1; fi
  printf '%s\n' "$dir"
  clear_shim_table_segments "$dir"
  return 0
}

# Case 6 (F-1): the answer's TEXT starts with the expected dir, but a `..` component puts it elsewhere. The
# resolver used to accept it, and the critic's repro showed the clear destroying files outside the allowlist.
SHIM_WANT6="$TMP/shimvar_f1"; SHIM_DECOY6="$TMP/decoy_probe_f1"
mkdir -p "$SHIM_WANT6" "$SHIM_DECOY6/inner"
printf 'must survive\n' > "$SHIM_DECOY6/payload.txt"   # the shape a maxdepth-1 clear would remove by name
printf 'deep\n' > "$SHIM_DECOY6/inner/deep.txt"
printf 'stand-in segment\n' > "$SHIM_WANT6/seg.9"
cat > "$TMP/pg_dotdot.sh" <<STUB
#!/usr/bin/env bash
printf '%s\n' "$SHIM_WANT6/../decoy_probe_f1"
STUB
out6="$TMP/c6.out"
shim_clear_attempt "$TMP/pg_dotdot.sh" "$SHIM_WANT6" > "$out6" 2>&1; rc6=$?
expect_rc "case 6 (answer carries .. and lands outside the expected dir) refuses" 1 "$rc6"
expect_line "case 6 names the escape as shim-dir-escapes-expected" "shim-dir-escapes-expected" "$out6"
expect_line "case 6 reports the sweep as SKIPPED with nothing cleared" "the sweep is SKIPPED and nothing was cleared" "$out6"
expect_present "case 6 left the out-of-tree decoy file intact" "$SHIM_DECOY6/payload.txt"
expect_present "case 6 left the decoy's nested file intact" "$SHIM_DECOY6/inner/deep.txt"
expect_present "case 6 left the out-of-tree decoy directory intact" "$SHIM_DECOY6"
expect_present "case 6 cleared nothing at all, so even the stand-in segment inside the expected dir stands" "$SHIM_WANT6/seg.9"

# Case 7 (F-2): a symlink placed INSIDE the expected dir whose target lies outside it. Acceptance was cosmetic
# before (the clear is link-safe), but an escape that is only accidentally safe is not a containment rule; the
# resolver now canonicalises and refuses it by name, so the caller never reaches a removal.
SHIM_WANT7="$TMP/shimvar_f2"; SHIM_OUTSIDE7="$TMP/outside_target_f2"
mkdir -p "$SHIM_WANT7" "$SHIM_OUTSIDE7/inner"
printf 'must survive\n' > "$SHIM_OUTSIDE7/inner/payload.txt"
ln -s "$SHIM_OUTSIDE7" "$SHIM_WANT7/inner_link"
cat > "$TMP/pg_link.sh" <<STUB
#!/usr/bin/env bash
printf '%s\n' "$SHIM_WANT7/inner_link"
STUB
out7="$TMP/c7.out"
shim_clear_attempt "$TMP/pg_link.sh" "$SHIM_WANT7" > "$out7" 2>&1; rc7=$?
expect_rc "case 7 (answer is a symlink inside the expected dir, target outside) refuses" 1 "$rc7"
expect_line "case 7 names the escape as shim-dir-escapes-expected" "shim-dir-escapes-expected" "$out7"
expect_line "case 7 names the resolved location it refused" "$SHIM_OUTSIDE7" "$out7"
expect_present "case 7 left the planted link itself untouched" "$SHIM_WANT7/inner_link"
expect_present "case 7 left the out-of-tree target directory intact" "$SHIM_OUTSIDE7"
expect_present "case 7 left the out-of-tree target's file intact" "$SHIM_OUTSIDE7/inner/payload.txt"

# Case 8: the guard must not weaken the case it exists for. A plain answer naming the expected dir resolves
# (rc 0), hands over that directory's canonical location, and the clear behaves exactly as in db_existence.sh's
# recovery path - segments gone, .meta header kept.
SHIM_WANT8="$TMP/shimvar_valid"
mkdir -p "$SHIM_WANT8"
printf 'header\n' > "$SHIM_WANT8/.meta"
printf 'stand-in segment\n' > "$SHIM_WANT8/seg.1"
printf 'stand-in segment\n' > "$SHIM_WANT8/seg.2"
cat > "$TMP/pg_valid.sh" <<STUB
#!/usr/bin/env bash
printf '%s\n' "$SHIM_WANT8"
STUB
out8="$TMP/c8.out"
shim_clear_attempt "$TMP/pg_valid.sh" "$SHIM_WANT8" > "$out8" 2>&1; rc8=$?
WANT8_PHYS="$(cd "$SHIM_WANT8" && pwd -P)"
expect_rc "case 8 (plain valid answer) resolves" 0 "$rc8"
if [ "$(head -1 "$out8")" = "$WANT8_PHYS" ]; then
  echo "  ok   case 8 handed over the canonical expected dir: $WANT8_PHYS"
else
  echo "  FAIL case 8 handed over '$(head -1 "$out8")' instead of the canonical expected dir $WANT8_PHYS"; FAILS=$((FAILS + 1))
fi
expect_line "case 8 cleared the stand-in segments and kept the table header" "cleared 2 stale shim-table entr(y|ies) under $WANT8_PHYS" "$out8"
expect_present "case 8 kept the .meta table header" "$SHIM_WANT8/.meta"
if [ -e "$SHIM_WANT8/seg.1" ] || [ -e "$SHIM_WANT8/seg.2" ]; then
  echo "  FAIL case 8 left a stand-in segment behind in $SHIM_WANT8"; FAILS=$((FAILS + 1))
else
  echo "  ok   case 8 cleared both stand-in segments (the normal recovery path is unchanged)"
fi

# No probe artifact - dotfile, directory or link - may survive into the root the leftover stage scans.
leftover="$(find "$SCRATCH_ROOT" -mindepth 1 -maxdepth 1 -not -name "$(basename "$MY_PARENT")" -print 2>/dev/null)"
if [ -z "$leftover" ]; then
  echo "  ok   no probe artifact left in $SCRATCH_ROOT"
else
  echo "  FAIL probe artifacts left in $SCRATCH_ROOT: $leftover"; FAILS=$((FAILS + 1))
fi
hidden="$(find "$SCRATCH_ROOT" -name '.hidden*' -print 2>/dev/null)"
if [ -z "$hidden" ]; then
  echo "  ok   no dotfile probe artifact left anywhere under $SCRATCH_ROOT"
else
  echo "  FAIL dotfile artifacts left under $SCRATCH_ROOT: $hidden"; FAILS=$((FAILS + 1))
fi


fixture_report "scratch_symlink_guard"
