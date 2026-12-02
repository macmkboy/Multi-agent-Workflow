#!/usr/bin/env bash
# Fixture - scratch symlink containment (TOOLS-GATE5, closing CRITIC-TOOLS-GATE3 finding 2): fixture scratch
# is never created through, or swept through, a symlink. Three planted cases, every artifact inside this
# fixture's own scratch tree or a namespace entry this fixture removes on exit:
#   1. a symlink standing in for the fixture's scratch child  -> scratch_make refuses before it creates
#   2. a symlink standing in for the scratch ROOT             -> a subshell run refuses before it creates
#   3. a symlink hiding among a parent's stale entries        -> the sweep names it, removes the link only,
#      sweeps the genuine leftovers so nothing is left behind, and the fixture fails instead of running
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

# No probe artifact may survive into the root the leftover stage scans.
leftover="$(find "$SCRATCH_ROOT" -mindepth 1 -maxdepth 1 -not -name "$(basename "$MY_PARENT")" -print 2>/dev/null)"
if [ -z "$leftover" ]; then
  echo "  ok   no probe artifact left in $SCRATCH_ROOT"
else
  echo "  FAIL probe artifacts left in $SCRATCH_ROOT: $leftover"; FAILS=$((FAILS + 1))
fi

fixture_report "scratch_symlink_guard"
