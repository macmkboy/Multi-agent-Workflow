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
SCRATCH_ROOT="${BOOT_TDD_SCRATCH_ROOT:-/workspace/_scratch_boot_tdd}"

# Declared scratch namespace (TOOLS-GATE2, CRITIC-TOOLS-GATE1 findings 2-3): every scratch parent a
# fixture may create - and therefore every directory the sweep in scratch_make may touch - must live
# under a directory named _scratch_boot*. A root outside it is refused before anything is created, so
# a fixture that overrides its own root can neither hide debris from the leftover stage nor expose
# foreign directories to the sweep.
SCRATCH_NAMESPACE='_scratch_boot*'

fixture_name_ok() {  # one arg: candidate fixture name. Refuses empty names and anything outside [A-Za-z0-9_-].
  case "$1" in
    ''|*[!A-Za-z0-9_-]*) return 1 ;;
    *) return 0 ;;
  esac
}

scratch_root_ok() {  # one arg: scratch root. Refuses roots outside the declared namespace.
  case "$(basename "$1")" in
    ${SCRATCH_NAMESPACE}) return 0 ;;  # unquoted on purpose: the namespace value is a glob pattern
    *) return 1 ;;
  esac
}

# The fixture inventory is DERIVED from the fixtures directory itself (CRITIC-BOOTSTRAP-R5 finding 1):
# every *.sh here except this library is a fixture, and tools/check.sh runs exactly this list. There is
# no hand-maintained second copy, so a new fixture file registers itself the moment it lands here and
# can never be scanned-but-never-executed.
fixtures_dir() {  # no args. Absolute directory holding this library.
  cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd
}

fixture_names() {  # no args. Fixture names = fixtures/*.sh minus this library, sorted.
  local d f
  d="$(fixtures_dir)" || { echo "  FAIL cannot locate the fixtures directory" >&2; return 1; }
  for f in "$d"/*.sh; do
    [ -f "$f" ] || continue
    [ "$(basename "$f")" = "fixture_lib.sh" ] && continue
    basename "$f" .sh
  done
}

FIXTURE_NAMES="$(fixture_names)"

unrecognised_files() {  # no args. Files under fixtures/ the derived *.sh inventory cannot run (finding 1):
  # a fixture-shaped file must either be in the inventory or be named by the caller as deliberately not run.
  local d f rel
  d="$(fixtures_dir)" || { echo "cannot locate the fixtures directory" >&2; return 1; }
  while IFS= read -r f; do
    rel="${f#"$d"/}"
    case "$rel" in
      fixture_lib.sh) continue ;;
      */*) echo "fixture in a subdirectory (the *.sh inventory is not recursive) - found, NOT run: $rel" ;;
      *.sh) continue ;;
      *) echo "fixture-shaped file with the wrong extension - found, NOT run: $rel" ;;
    esac
  done < <(find "$d" -mindepth 1 ! -type d | sort)
}

scratch_make() {  # one arg: fixture name. Exports TMP (this fixture's dir) and SCRATCH_PARENT (its parent).
  local name="$1" stale
  # Degenerate inputs are refused before anything is created or swept (TOOLS-GATE2 findings 2-3): an
  # empty or malformed name would make SCRATCH_PARENT the shared root itself, whose sweep wipes every
  # sibling; a root outside the declared namespace would put the sweep inside foreign content.
  if ! fixture_name_ok "$name"; then
    echo "  FAIL refusing scratch_make with empty or malformed fixture name: '$name' (its parent would not be a fixture scratch parent)"
    return 1
  fi
  if ! scratch_root_ok "$SCRATCH_ROOT"; then
    echo "  FAIL $name: scratch root outside the declared ${SCRATCH_NAMESPACE} namespace: $SCRATCH_ROOT"
    return 1
  fi
  SCRATCH_PARENT="$SCRATCH_ROOT/$name"
  if ! mkdir -p "$SCRATCH_PARENT"; then
    echo "  FAIL cannot create scratch parent $SCRATCH_PARENT"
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
  stale="$(find "$SCRATCH_PARENT" -mindepth 1 -maxdepth 1 -print 2>/dev/null)"
  if [ -n "$stale" ]; then
    if ! rm -rf -- "$SCRATCH_PARENT"/*; then
      echo "  FAIL could not sweep stale entries under $SCRATCH_PARENT - a failed sweep must fail the fixture, not merely be printed"
      return 1
    fi
    echo "  swept $(printf '%s\n' "$stale" | grep -c .) stale entr(y|ies) under $SCRATCH_PARENT"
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
