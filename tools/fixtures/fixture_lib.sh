#!/usr/bin/env bash
# Shared fixture helpers: honest assertions + a poisoned (no-network) environment.
# Sourced by the fixtures in this directory; never run on its own.
# One job per function, <=3 arguments, no silent catch-alls: every assertion prints its own
# verdict and counts itself into FAILS, which fixture_report turns into the exit code.

FAILS=0

expect_line() {  # label, pattern, captured-output file
  local label="$1" pattern="$2" file="$3"
  if grep -qF -- "$pattern" "$file"; then
    echo "  ok   $label"
  else
    echo "  FAIL $label :: expected line absent: $pattern"
    FAILS=$((FAILS + 1))
  fi
}

reject_line() {  # label, pattern, captured-output file
  local label="$1" pattern="$2" file="$3"
  if grep -qF -- "$pattern" "$file"; then
    echo "  FAIL $label :: line present that must not be: $pattern"
    FAILS=$((FAILS + 1))
  else
    echo "  ok   $label"
  fi
}

expect_rc() {  # label, wanted exit code, actual exit code
  local label="$1" want="$2" got="$3"
  if [ "$want" -eq "$got" ]; then
    echo "  ok   $label (exit $got)"
  else
    echo "  FAIL $label :: expected exit $want, got $got"
    FAILS=$((FAILS + 1))
  fi
}

fixture_report() {  # fixture name
  local name="$1"
  if [ "$FAILS" -eq 0 ]; then
    echo "$name: assertions green"
    return 0
  fi
  echo "$name: $FAILS assertion(s) failed"
  return 1
}

poison_env() {  # make every outbound path a gate could take unreachable; loopback stays direct
  export http_proxy="http://127.0.0.1:9" https_proxy="http://127.0.0.1:9"
  export HTTP_PROXY="$http_proxy" HTTPS_PROXY="$https_proxy"
  export no_proxy="127.0.0.1,localhost" NO_PROXY="127.0.0.1,localhost"
  export UV_OFFLINE=1 npm_config_offline=true npm_config_audit=false npm_config_fund=false
  export npm_config_cache="${TMP:?fixture temp dir must be set before poison_env}" NO_UPDATE_NOTIFIER=1
}

# Scratch ownership (CRITIC-BOOTSTRAP-R4 finding 4): every fixture creates its OWN parent directory
# under this root and removes everything it created - temp dir, then the parent, then the root when it
# is left empty. There is no shared fixed parent that a run recreates and nobody deletes; tools/check.sh
# has a final stage (no_scratch_leftovers) that fails the gate if any of them survives the run. Override
# the root with BOOT_TDD_SCRATCH_ROOT; nothing here writes outside it.
SCRATCH_ROOT_DEFAULT='/workspace/_scratch_boot_tdd'
# SCRATCH_PARENT_DIR is derived from the DEFAULT root, never from an override, so no fixture - and no
# environment variable - can move the directory the leftover stage in tools/check.sh scans.
SCRATCH_PARENT_DIR="$(dirname "$SCRATCH_ROOT_DEFAULT")"

# Declared scratch namespace (TOOLS-GATE2, CRITIC-TOOLS-GATE1 findings 2-3): every scratch parent a
# fixture may create - and therefore every directory the sweep in scratch_make may touch - must live
# under a directory named _scratch_boot*. A root outside it is refused before anything is created, so
# a fixture that overrides its own root can neither hide debris from the leftover stage nor expose
# foreign directories to the sweep.
SCRATCH_NAMESPACE='_scratch_boot*'
# The scratch root for the whole run: the caller's declaration if there is one, else the default. It is
# exported so every fixture process inherits exactly the root the gate scans; a fixture that re-exports a
# different root is refused by scratch_root_ok rather than followed (TOOLS-GATE3 finding 1).
SCRATCH_ROOT_DECLARED="${BOOT_TDD_SCRATCH_ROOT:-$SCRATCH_ROOT_DEFAULT}"
export BOOT_TDD_SCRATCH_ROOT="$SCRATCH_ROOT_DECLARED"
SCRATCH_ROOT="$SCRATCH_ROOT_DECLARED"

fixture_name_ok() {  # one arg: candidate fixture name. Refuses empty names and anything outside [A-Za-z0-9_-].
  case "$1" in
    ''|*[!A-Za-z0-9_-]*) return 1 ;;
    *) return 0 ;;
  esac
}

# Exact-path containment, not a basename pattern (TOOLS-GATE3 finding 1, CRITIC-TOOLS-GATE2 finding 1):
# validating only basename "$root" let a fixture re-root its scratch into ANY other directory whose name
# still matched the namespace (e.g. /tmp/anything/_scratch_boot_p), sweep inside it, and leave debris that
# the leftover stage - which globs only the gate's own scratch parent - could never see.
# What is accepted, stated precisely (TOOLS-GATE5): EXACTLY the declared root, nothing deeper. The wording
# here used to claim "the declared root or a descendant of it" while the SCRATCH_PARENT_DIR rule below already
# rejected every deeper path - a descendant of a root that itself sits directly inside SCRATCH_PARENT_DIR
# matches "$SCRATCH_PARENT_DIR"/*/* - so that branch was dead code promising a containment the guard did not
# implement. What scratch_make actually creates is this root plus one fixture parent under it plus that
# parent's mktemp dir; containment of the directories actually created is enforced physically by
# scratch_declared_location, not by this string rule. Strings are this function's only job; refusing a
# symlinked path is scratch_symlink_free's.
scratch_root_ok() {  # one arg: scratch root path, as a string.
  local root="$1"
  case "$root" in
    "$SCRATCH_ROOT_DECLARED") : ;;
    *) return 1 ;;
  esac
  case "$root" in
    "$SCRATCH_PARENT_DIR"/*/*) return 1 ;;
    "$SCRATCH_PARENT_DIR"/*) : ;;
    *) return 1 ;;
  esac
  case "$(basename "$root")" in
    ${SCRATCH_NAMESPACE}) return 0 ;;  # unquoted on purpose: the namespace value is a glob pattern
    *) return 1 ;;
  esac
}

# Symlink containment (CRITIC-TOOLS-GATE3 finding 2 - the guard the gate owed forward; closed by TOOLS-GATE5).
# scratch_root_ok is a string rule, so a SYMLINK named like the namespace used to pass it: plant
# /workspace/_scratch_boot_evil -> /somewhere/else and mkdir, mktemp and the stale sweep all acted on
# /somewhere/else while the gate believed the scratch sat inside SCRATCH_PARENT_DIR. No scratch path is
# followed or resolved any more. A scratch root, a fixture's scratch child, or any directory component above
# them that is a symlink is a NAMED refusal, raised before anything is created.
scratch_symlink_free() {  # one arg: absolute scratch path. Named refusal if it, or any component above it, is a symlink.
  local p="$1"
  case "$p" in
    /*) : ;;
    *) echo "  REFUSED: scratch path '$p' is not absolute - containment against $SCRATCH_PARENT_DIR cannot be checked"; return 1 ;;
  esac
  while [ "$p" != "/" ]; do
    if [ -L "$p" ]; then
      echo "  REFUSED: $p is a symlink to $(readlink "$p" 2>/dev/null) - fixture scratch is never created through a symlink: what would be created there lives outside $SCRATCH_PARENT_DIR, and mkdir, mktemp and the stale sweep would each act on that target instead of on fixture scratch"
      return 1
    fi
    p="$(dirname "$p")"
  done
  return 0
}

# Where a directory ACTUALLY is, asked of the filesystem rather than read off the string (TOOLS-GATE5).
# pwd -P resolves every component, so a declared path that passes through a symlink reports a different
# physical location and is refused even if a link appeared between the -L walk and the mkdir.
scratch_declared_location() {  # two args: created directory, the directory it must sit directly inside.
  local p="$1" inside="$2" phys
  phys="$(cd "$p" 2>/dev/null && pwd -P)"
  if [ -z "$phys" ]; then
    echo "  REFUSED: cannot resolve the physical location of $p - its containment cannot be proven"
    return 1
  fi
  if [ "$phys" != "$p" ]; then
    echo "  REFUSED: $p resolves to $phys - the declared path passes through a symlink, so what exists is not where it was declared"
    return 1
  fi
  if [ "$(dirname "$phys")" != "$inside" ]; then
    echo "  REFUSED: $p sits directly inside $(dirname "$phys"), not directly inside $inside - scratch is created one level under its declared parent and nowhere else"
    return 1
  fi
  return 0
}

# Undo only what scratch_make created in the call that just failed, so a refusal never leaves debris:
# rmdir removes an empty directory and refuses a symlink and a non-empty one, so it can neither delete a
# link's target nor anything it did not create.
scratch_make_rollback() {  # no args.
  if [ -n "${SCRATCH_PARENT:-}" ] && [ -d "$SCRATCH_PARENT" ] && [ ! -L "$SCRATCH_PARENT" ]; then rmdir "$SCRATCH_PARENT" 2>/dev/null; fi
  if [ -n "${SCRATCH_ROOT:-}" ] && [ -d "$SCRATCH_ROOT" ] && [ ! -L "$SCRATCH_ROOT" ]; then rmdir "$SCRATCH_ROOT" 2>/dev/null; fi
  return 0
}

# The fixture inventory is DERIVED from the fixtures directory itself (CRITIC-BOOTSTRAP-R5 finding 1):
# every *.sh here except this library is a fixture, and tools/check.sh runs exactly this list. There is
# no hand-maintained second copy, so a new fixture file registers itself the moment it lands here and
# can never be scanned-but-never-executed.
fixtures_dir() {  # no args. Absolute directory holding this library.
  cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd
}

# The ONE place that names what lives under fixtures/ without being a runnable fixture (TOOLS-GATE3
# finding 3). Both the inventory (fixture_names) and the coverage stage (unrecognised_files) read this
# list - there is no second copy. FIXTURE_LIB is the exception to the helper rule: it is the library
# that declares the system.
FIXTURE_LIB='fixture_lib.sh'
FIXTURE_HELPERS="$FIXTURE_LIB"

helper_declared() {  # one arg: path relative to fixtures/. 0 if that path is declared as a helper.
  local rel="$1" h
  for h in $FIXTURE_HELPERS; do
    if [ "$rel" = "$h" ]; then return 0; fi
  done
  return 1
}

fixture_names() {  # no args. Fixture names = fixtures/*.sh minus this library, sorted.
  local d f
  d="$(fixtures_dir)" || { echo "  FAIL cannot locate the fixtures directory" >&2; return 1; }
  for f in "$d"/*.sh; do
    [ -f "$f" ] || continue
    helper_declared "$(basename "$f")" && continue
    # -e not -f: a broken symlink must reach the inventory so fixture_shape_ok can name it (TOOLS-GATE3 finding 4).
    [ -e "$f" ] || continue
    basename "$f" .sh
  done
}

FIXTURE_NAMES="$(fixture_names)"

unrecognised_files() {  # no args. Files under fixtures/ that neither run as a fixture nor are declared helpers.
  local d f rel h out=0 subdir
  d="$(fixtures_dir)" || { echo "cannot locate the fixtures directory" >&2; return 1; }
  for h in $FIXTURE_HELPERS; do
    if [ ! -f "$d/$h" ]; then echo "declared helper does not exist: $h"; out=1; fi
  done
  while IFS= read -r f; do
    rel="${f#"$d"/}"
    case "$rel" in */*) subdir=1 ;; *) subdir=0 ;; esac
    if helper_declared "$rel"; then
      if [ "$rel" != "$FIXTURE_LIB" ] && [ -x "$f" ]; then
        echo "declared helper $rel is executable - a helper is sourced, never run: this is a fixture hiding behind the helper declaration"
        out=1
      fi
      continue
    fi
    if [ "$subdir" -eq 0 ] && [ "${rel##*.}" = "sh" ]; then continue; fi  # top-level *.sh: in the inventory, and it runs
    if [ "$subdir" -eq 1 ]; then
      echo "file in a fixtures/ subdirectory (the inventory is not recursive) - found, NOT run, not declared a helper: $rel"
    else
      echo "file in fixtures/ that is neither a top-level *.sh fixture nor a declared helper - found, NOT run: $rel"
    fi
    out=1
  done < <(find "$d" -mindepth 1 ! -type d | sort)
  if [ "$out" -ne 0 ]; then return 1; fi
  return 0
}

fixture_shape_ok() {  # one arg: fixture path. Named failure for a fixture that asserts nothing or is not the file the gate governs.
  local p="$1" size
  if [ -L "$p" ]; then
    echo "REFUSED: $p is a symlink to $(readlink "$p" 2>/dev/null) - the gate runs only code that lives in fixtures/; a symlinked fixture would execute code from outside the tree it claims to govern"
    return 1
  fi
  if [ ! -f "$p" ]; then echo "REFUSED: $p is not a regular file"; return 1; fi
  if [ ! -x "$p" ]; then echo "REFUSED: $p is not executable - a fixture the gate cannot run must not pass as a green stage"; return 1; fi
  size="$(wc -c < "$p" 2>/dev/null)"
  if [ -z "$size" ] || [ "$size" -eq 0 ]; then echo "REFUSED: $p is empty - a fixture with no assertions must not pass as a green stage"; return 1; fi
  if ! grep -q '[^[:space:]]' "$p"; then echo "REFUSED: $p holds only whitespace - a fixture with no assertions must not pass as a green stage"; return 1; fi
  return 0
}

scratch_make() {  # one arg: fixture name. Exports TMP (this fixture's dir) and SCRATCH_PARENT (its parent).
  local name="$1" stale links link links_found=0 listed left swept
  # Degenerate inputs are refused before anything is created or swept (TOOLS-GATE2 findings 2-3): an
  # empty or malformed name would make SCRATCH_PARENT the shared root itself, whose sweep wipes every
  # sibling; a root outside the declared namespace would put the sweep inside foreign content.
  if ! fixture_name_ok "$name"; then
    echo "  FAIL refusing scratch_make with empty or malformed fixture name: '$name' (its parent would not be a fixture scratch parent)"
    return 1
  fi
  if ! scratch_root_ok "$SCRATCH_ROOT"; then
    echo "  FAIL $name: scratch root $SCRATCH_ROOT is refused - it must be exactly the declared root $SCRATCH_ROOT_DECLARED, directly inside $SCRATCH_PARENT_DIR, named ${SCRATCH_NAMESPACE}; re-rooting scratch into another directory, or deeper than the declared root, is not allowed"
    return 1
  fi
  # Both levels are then asked of the filesystem, not of the string: neither the root nor any component
  # above it may be a symlink, and the root must physically sit directly inside the declared parent.
  if ! scratch_symlink_free "$SCRATCH_ROOT"; then return 1; fi
  if ! mkdir -p "$SCRATCH_ROOT"; then
    echo "  FAIL cannot create scratch root $SCRATCH_ROOT"
    return 1
  fi
  if ! scratch_declared_location "$SCRATCH_ROOT" "$SCRATCH_PARENT_DIR"; then
    scratch_make_rollback
    return 1
  fi
  SCRATCH_PARENT="$SCRATCH_ROOT/$name"
  # The fixture's own scratch child is checked the same way before it is created (TOOLS-GATE5, the planted
  # symlink case): a link at $SCRATCH_ROOT/$name aimed elsewhere made `mkdir -p` succeed without creating
  # anything, so TMP, every write and the stale sweep landed inside the link's target - scratch, and
  # deletion, outside the declared parent. Nothing is created through a link any more.
  if ! scratch_symlink_free "$SCRATCH_PARENT"; then
    scratch_make_rollback
    return 1
  fi
  if ! mkdir -p "$SCRATCH_PARENT"; then
    echo "  FAIL cannot create scratch parent $SCRATCH_PARENT"
    scratch_make_rollback
    return 1
  fi
  if ! scratch_declared_location "$SCRATCH_PARENT" "$SCRATCH_ROOT"; then
    scratch_make_rollback
    return 1
  fi
  # Abnormal-exit recovery (gate 12, CRITIC-BOOTSTRAP-R5 finding 2): a fixture killed mid-run (SIGKILL,
  # OOM, harness teardown) cannot clean up, and its mktemp dir would sit inside this parent forever,
  # making every later run print "scratch parent not empty" and hold the leftover stage red until a
  # human intervenes. Sweep the stale entries FIRST. Scope is strictly this fixture's own private parent
  # ($SCRATCH_ROOT/<fixture>, inside the declared BOOT_TDD_SCRATCH_ROOT namespace) - the same directory
  # scratch_remove already owns and rmdirs - so no user content can be in it by contract. Leftovers at
  # the PARENT level (an unexpected /workspace/_scratch_boot* tree) are never swept here; the leftover
  # stage in tools/check.sh still fails on them.
  # A symlink inside the parent is not leftover scratch, it is a redirection (TOOLS-GATE5): name it, remove
  # the LINK only - rm never follows a symlink operand, so the target is neither entered, swept, nor deleted -
  # then sweep everything else so the refusal leaves no debris, and fail the fixture rather than run through it.
  links="$(find "$SCRATCH_PARENT" -mindepth 1 -maxdepth 1 -type l -print 2>/dev/null)"
  if [ -n "$links" ]; then
    while IFS= read -r link; do
      [ -n "$link" ] || continue
      echo "  REFUSED: $link is a symlink to $(readlink "$link" 2>/dev/null) inside scratch parent $SCRATCH_PARENT - the stale sweep never runs through a symlink; the link itself is removed and its target is left untouched"
      if ! rm -f -- "$link"; then
        echo "  FAIL could not remove the symlinked child $link"
        return 1
      fi
      links_found=1
    done <<< "$links"
  fi
  # W-1 (CRITIC-TOOLS-GATE5 warn 1, gates 8/12): listing with find while removing with "$SCRATCH_PARENT"/*
  # made two different sets. A glob cannot see a name that starts with a dot, so a .hidden leftover was
  # counted as swept yet survived; the rollback's rmdir then failed on the non-empty parent (its "not
  # empty" is silenced), and the surviving _scratch_boot* entry made the gate's no_scratch_leftovers stage
  # red for every later run. One find now does the listing AND the removing, so listed == swept by
  # construction, dotfiles included.
  stale="$(find "$SCRATCH_PARENT" -mindepth 1 -maxdepth 1 -print 2>/dev/null)"
  if [ -n "$stale" ]; then
    listed="$(printf '%s\n' "$stale" | grep -c . || true)"
    if ! find "$SCRATCH_PARENT" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +; then
      echo "  FAIL could not sweep stale entries under $SCRATCH_PARENT - a failed sweep must fail the fixture, not merely be printed"
      return 1
    fi
    # W-2 (CRITIC-TOOLS-GATE5 warn 2): the number is what this sweep actually removed, measured from the
    # parent afterwards, never a pre-removal listing that counts the links removed above as swept entries.
    left="$(find "$SCRATCH_PARENT" -mindepth 1 -maxdepth 1 -print 2>/dev/null | grep -c . || true)"
    swept=$((listed - left))
    if [ "$left" -ne 0 ]; then
      echo "  FAIL the sweep left $left entr(y|ies) under $SCRATCH_PARENT it had just claimed to remove - an uncleared parent means the refusal cannot roll back"
      return 1
    fi
    echo "  swept $swept stale entr(y|ies) under $SCRATCH_PARENT (listed $listed, removed $swept, left $left)"
  fi
  if [ "$links_found" -eq 1 ]; then
    echo "  FAIL $name: a symlinked child of its scratch parent is a refused condition, so this fixture did not run"
    scratch_make_rollback
    return 1
  fi
  TMP="$(mktemp -d "$SCRATCH_PARENT/XXXXXX")"
  if [ -z "$TMP" ] || [ ! -d "$TMP" ]; then
    echo "  FAIL cannot create a temp dir under $SCRATCH_PARENT"
    return 1
  fi
  export SCRATCH_PARENT TMP
  return 0
}

scratch_remove() {  # remove this fixture's dir, then the parent it created, then the root when empty
  if [ -n "${TMP:-}" ]; then rm -rf "$TMP"; fi
  if [ -n "${SCRATCH_PARENT:-}" ] && [ -d "$SCRATCH_PARENT" ]; then
    if ! rmdir "$SCRATCH_PARENT" 2>/dev/null; then
      echo "  NOTE scratch parent not empty, left visible for diagnosis: $SCRATCH_PARENT"
    fi
  fi
  rmdir "$SCRATCH_ROOT" 2>/dev/null
  return 0
}

# Shim table location (F1, CRITIC-SHIM-RESIDUALS). Since SHIM-RESIDUALS F-E the shim's runtime table lives in a
# durable var directory that pg-local.sh reads out of shim_layout.h, so a fixture ASKS for it instead of assuming
# it - but asking is not checking. pg-local.sh's fail() prints "PG FAILED: ..." to STDOUT and exits 1, so
# `rm -f "$(bash pg-local.sh shim-dir)"/*` made that message the glob's stem: it cleared nothing, said
# nothing, and looked like a cleared table. These helpers live in the shared library rather than inside the one
# fixture that uses them so the guard itself is callable - and testable - without adding a fixture file.
resolve_shim_var_dir() {  # two args: pg-local.sh path, the directory its answer must be inside.
  local pgl="$1" want="$2" out rc lines
  out="$(bash "$pgl" shim-dir 2>/dev/null)"; rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "  NOTE shim-dir-refused: $pgl exited $rc without naming the shim table dir - the stale-segment sweep is SKIPPED and nothing was cleared"
    return 1
  fi
  if [ -z "$out" ]; then
    echo "  NOTE shim-dir-empty: $pgl named no directory - the stale-segment sweep is SKIPPED and nothing was cleared"
    return 1
  fi
  lines="$(printf '%s\n' "$out" | grep -c . || true)"
  if [ "$lines" -ne 1 ]; then
    echo "  NOTE shim-dir-multiline: $pgl answered with $lines lines, not one path - the stale-segment sweep is SKIPPED and nothing was cleared"
    return 1
  fi
  case "$out" in
    *[[:space:]]*)
      echo "  NOTE shim-dir-malformed: $pgl answered '$out' - a string with whitespace inside it is a message, not a path, and is never handed to a removal - the sweep is SKIPPED and nothing was cleared"
      return 1 ;;
    "$want"|"$want"/*) : ;;
    *)
      echo "  NOTE shim-dir-outside-expected: $pgl answered '$out', which is not inside the expected shim table dir $want - the sweep is SKIPPED and nothing was cleared"
      return 1 ;;
  esac
  if [ ! -d "$out" ]; then
    echo "  NOTE shim-dir-not-a-directory: $out is not an existing directory - the sweep is SKIPPED and nothing was cleared"
    return 1
  fi
  # Canonical containment (FIXTURES-RESIDUALS F-1 and F-2, closing both containment edges). The arm above is a
  # test on the ANSWER STRING, so an answer that merely looks like it sits in the allowlist passes it while
  # living somewhere else: '/…/var/../decoy' (F-1, the clear would delete out-of-tree files) and a SYMLINK named
  # inside the allowlist that resolves outside it (F-2). So the answer and the expected dir are both asked where
  # they physically ARE - the same pwd -P idiom scratch_declared_location uses - and containment is re-checked on
  # those two resolved paths. An answer that canonicalisation moves outside the canonical expected dir is a NAMED
  # refusal that returns 1 and prints no path, so it can never become a removal operand. The valid case is
  # untouched: pg-local.sh's answer is a compile-time constant that canonicalises to itself, and what this now
  # returns is that canonical directory.
  local want_phys out_phys
  want_phys="$(cd "$want" 2>/dev/null && pwd -P)"
  out_phys="$(cd "$out" 2>/dev/null && pwd -P)"
  if [ -z "$want_phys" ] || [ -z "$out_phys" ]; then
    echo "  NOTE shim-dir-escapes-expected: neither $want nor the answer $out can be resolved to a physical directory, so containment of the answer cannot be proven - the sweep is SKIPPED and nothing was cleared"
    return 1
  fi
  case "$out_phys" in
    "$want_phys"|"$want_phys"/*) : ;;
    *)
      echo "  NOTE shim-dir-escapes-expected: $pgl answered '$out', which resolves to $out_phys - outside the canonical shim table dir $want_phys - the sweep is SKIPPED and nothing was cleared"
      return 1 ;;
  esac
  printf '%s\n' "$out_phys"
  return 0
}

clear_shim_table_segments() {  # one arg: a directory already proved to be the shim's runtime table dir.
  local dir="$1" listed count
  listed="$(find "$dir" -mindepth 1 -maxdepth 1 ! -name '.meta' -print 2>/dev/null)"
  if [ -z "$listed" ]; then
    echo "  shim table $dir held no stale segment to clear"
    return 0
  fi
  if ! find "$dir" -mindepth 1 -maxdepth 1 ! -name '.meta' -exec rm -f -- {} +; then
    echo "  FAIL could not clear stale shim segments under $dir"
    return 1
  fi
  count="$(printf '%s\n' "$listed" | grep -c . || true)"
  echo "  cleared $count stale shim-table entr(y|ies) under $dir (the .meta table header is kept: this clears segments, not the shim's own table)"
  return 0
}

