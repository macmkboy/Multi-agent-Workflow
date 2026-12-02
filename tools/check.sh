#!/usr/bin/env bash
# tools/check.sh - the done-gate for multiagent/tools (bootstrap-tdd.sh, its README and the
# fixtures). Invariants: no Docker, no network, no git writes. Every stage prints its own exit
# code; the last line is DONE: or NOT DONE:. Re-run it after ANY change under tools/.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
# The scratch root and the fixture list are read from the fixtures' own library, so this gate and the
# fixtures can never disagree about where fixture scratch lives (gate 5: one definition, no second copy).
source fixtures/fixture_lib.sh || exit 1
status=0

run_stage() {  # label, then the command that constitutes the stage
  local label="$1"
  shift
  echo "== $label =="
  "$@"
  local rc=$?
  echo "$label: $rc"
  if [ "$rc" -ne 0 ]; then status=1; fi
  return 0
}

syntax_all() {  # bash -n on every shell file under tools/ and tools/fixtures/
  local f rc=0
  for f in *.sh fixtures/*.sh; do
    [ -f "$f" ] || continue
    if bash -n "$f"; then echo "  bash -n $f: 0"; else echo "  bash -n $f: 1"; rc=1; fi
  done
  return $rc
}

FOREIGN_NAMES='clinic|easeapply|koya|equityscout'  # the four project names nothing shipped here may bake in

strip_own_run_paths() {  # blank out ONLY the provenance path shape tasks/<run-id>/, never a whole line
  sed -E 's|tasks/[0-9]{8}-[a-z0-9-]+|tasks/<own-run-id>|g'
}

no_foreign_names() {  # nothing this tool ships may bake in another project's database or repo name
  local f rc=0 candidates line remainder flagged
  for f in bootstrap-tdd.sh bootstrap-tdd-README.md fixtures/*.sh; do
    [ -f "$f" ] || continue
    candidates="$(grep -nEi "$FOREIGN_NAMES" "$f")"
    flagged=0
    while IFS= read -r line; do
      [ -z "$line" ] && continue
      remainder="$(printf '%s\n' "$line" | strip_own_run_paths)"
      if printf '%s' "$remainder" | grep -qiE "$FOREIGN_NAMES"; then
        echo "  FOREIGN NAME in $f:"
        printf '    %s\n' "$line"
        flagged=1
      fi
    done <<< "$candidates"
    if [ "$flagged" -eq 0 ]; then echo "  clean $f"; fi
    if [ "$flagged" -eq 1 ]; then rc=1; fi
  done
  echo "  exclusions, declared rather than hidden:"
  echo "  - only the path shape tasks/<run-id>/ (this repo's own provenance links, e.g."
  echo "    tasks/20261201-equityscout-tdd-replication/...): the shape is blanked out first and the REST"
  echo "    of the line is still scanned, so a line carrying the run id together with a genuine foreign"
  echo "    reference is still caught (CRITIC-BOOTSTRAP-R4 finding 5);"
  echo "  - check.sh itself, which has to name the four strings in order to search for them;"
  echo "  - pg-local.sh, this harness's scratch-cluster control script: never shipped into a"
  echo "    generated repo, and its scratch identity predates this tool (knowledge/local-postgres.md)."
  return $rc
}

refuse_fixture() {  # one arg: fixture path already named by fixture_shape_ok. A refused fixture fails its stage.
  echo "  REFUSED: $1 is not executed (see the shape refusal above) - a fixture the gate cannot run is a failed stage, never a silent green one"
  return 1
}

no_scratch_leftovers() {  # fixtures own their scratch trees and must remove them, parents included.
  # Two scans, both derived from the ONE declared root (TOOLS-GATE3 finding 1): the contents of the
  # declared scratch root, and every ${SCRATCH_NAMESPACE} sibling in the scratch parent. Because
  # scratch_root_ok no longer allows a fixture to re-root elsewhere, and scratch_symlink_free refuses a
  # symlinked scratch path before anything is created (TOOLS-GATE5), debris can neither be re-rooted away
  # nor parked behind a link. What is new here is that this stage refuses to scan *through* one either: a
  # scratch root that is a link is named as a link, so the gate never reports the contents of a directory
  # that is not actually inside $SCRATCH_PARENT_DIR.
  local inside siblings entry
  if [ -L "$SCRATCH_ROOT" ]; then
    echo "  LEFTOVER scratch trees (a fixture failed to remove its own directory):"
    echo "    $SCRATCH_ROOT is a SYMLINK to $(readlink "$SCRATCH_ROOT" 2>/dev/null) - a scratch root must be a real directory directly inside $SCRATCH_PARENT_DIR, and this stage does not list through a link"
    return 1
  fi
  inside="$(ls -A "$SCRATCH_ROOT" 2>/dev/null)"
  siblings="$(ls -d "$SCRATCH_PARENT_DIR"/${SCRATCH_NAMESPACE} 2>/dev/null)"
  if [ -n "$inside" ] || [ -n "$siblings" ]; then
    echo "  LEFTOVER scratch trees (a fixture failed to remove its own directory):"
    if [ -n "$inside" ]; then printf '    inside %s: %s\n' "$SCRATCH_ROOT" "$inside"; fi
    if [ -n "$siblings" ]; then
      while IFS= read -r entry; do
        [ -n "$entry" ] || continue
        if [ -L "$entry" ]; then
          printf '    %s is a SYMLINK to %s\n' "$entry" "$(readlink "$entry" 2>/dev/null)"
        else
          printf '    %s\n' "$entry"
        fi
      done <<< "$siblings"
    fi
    return 1
  fi
  echo "  clean: nothing left inside $SCRATCH_ROOT and no ${SCRATCH_NAMESPACE} tree in $SCRATCH_PARENT_DIR"
  echo "    (expected root $SCRATCH_ROOT plus one parent per fixture: $FIXTURE_NAMES)"
  return 0
}

run_fixtures() {  # run every fixture, driven by the ONE inventory in fixtures/fixture_lib.sh, which is
  # derived from the fixtures directory itself (CRITIC-BOOTSTRAP-R5 finding 1: the four run_stage lines
  # that used to live here were a second copy, and a fixture added to the directory would be listed by
  # the leftover stage yet never executed). Adding a fixture file now registers it automatically.
  local name executed=0 expected
  for name in $FIXTURE_NAMES; do
    # Shape before execution (TOOLS-GATE3 findings 4-5): an empty, non-regular, non-executable or
    # symlinked fixture is a NAMED failure and its code is never executed.
    if fixture_shape_ok "fixtures/$name.sh"; then
      run_stage "fixture $name" bash "fixtures/$name.sh"
    else
      run_stage "fixture $name" refuse_fixture "fixtures/$name.sh"
    fi
    executed=$((executed + 1))
  done
  expected="$(printf '%s\n' $FIXTURE_NAMES | grep -c .)"
  if [ "$executed" -ne "$expected" ]; then
    echo "  FAIL fixture coverage: the declared inventory has $expected entries but $executed were reached"
    status=1
  fi
  if [ "$executed" -eq 0 ]; then
    echo "  FAIL no fixtures found in fixtures/ - the derived inventory is empty"
    status=1
  fi
  return 0
}

inventory_covers_fixtures() {  # nothing under fixtures/ may sit unrecognised (TOOLS-GATE2 finding 1):
  # every file there is either a fixture that runs, the library, or named here as deliberately not run.
  local bad rc=0
  echo "  the ONE declaration, read by both this coverage stage and the fixture runner:"
  echo "    FIXTURE_HELPERS (sourced, never run) = $FIXTURE_HELPERS"
  echo "    derived inventory (executed)         = $FIXTURE_NAMES"
  bad="$(unrecognised_files)" || rc=1
  if [ -n "$bad" ]; then
    echo "  FAIL unrecognised files under fixtures/ - named here, deliberately NOT run:"
    while IFS= read -r line; do [ -n "$line" ] && echo "    $line"; done <<< "$bad"
    rc=1
  else
    echo "  every file under fixtures/ is a declared helper or a top-level *.sh fixture, and every fixture was reached"
  fi
  return $rc
}

run_stage "bash -n (tools + fixtures)" syntax_all
run_stage "fixture inventory covers every file in fixtures/" inventory_covers_fixtures
# Bounded warm retry, kept as defense-in-depth (TOOLS-GATE3 finding 2, CRITIC-TOOLS-GATE2 row 15).
# The root cause is now fixed in pg-local.sh, in two steps (TOOLS-GATE4 fixed the waiting, TOOLS-GATE4R
# fixed the readiness SEMANTICS - CRITIC-TOOLS-GATE4 finding 1): `ensure` polls port_alive every
# PG_READY_POLL_S=0.5 s and then, before touching SQL, polls pg_isready for "accepting connections", because
# a port that merely LISTENS opens before recovery finishes and every statement issued in that gap is
# rejected with FATAL 57P03 "the database system is starting up". ensure_db's exit status is acted on, so a
# failed provisioning is a named "PG FAILED ... provisioning FAILED", never "PG UP". Both polls share ONE
# budget (PG_READY_TIMEOUT_S=60 s, clamped to GATE_WARM_TIMEOUT_S-HEADROOM) whose every sleep is clamped to
# the time left, so ensure always reaches its own named failure before this stage's 90 s `timeout` can kill
# it. The retry below still stands: a cluster that cannot come up within its own bound is retried a FIXED
# number of times and then confirmed with `status` - which is now the same pg_isready predicate, not a raw
# connect - rather than trusting ensure's message. Nothing here is unbounded, and a cluster that still
# cannot come up stays a NAMED failure of this stage.
WARM_MAX_ATTEMPTS=4
WARM_TIMEOUT_S=90
WARM_RETRY_SLEEP_S=10

warm_scratch_attempt() {  # one arg: attempt number. ensure, then confirm readiness with pg-local status.
  local attempt="$1" out rc status_out
  echo "  attempt $attempt/$WARM_MAX_ATTEMPTS: timeout ${WARM_TIMEOUT_S}s bash pg-local.sh ensure"
  out="$(timeout "$WARM_TIMEOUT_S" bash pg-local.sh ensure 2>&1)"; rc=$?
  printf '%s\n' "$out" | sed 's/^/    /'
  if [ "$rc" -ne 0 ]; then echo "    ensure rc=$rc"; return 1; fi
  status_out="$(timeout "$WARM_TIMEOUT_S" bash pg-local.sh status 2>&1)"; rc=$?
  printf '%s\n' "$status_out" | sed 's/^/    /'
  case "$status_out" in
    *"PG UP"*) echo "    confirmed UP via pg-local.sh status"; return 0 ;;
    *) echo "    readiness NOT confirmed (status rc=$rc)"; return 1 ;;
  esac
}

warm_scratch_cluster() {  # bounded retry: fixed attempts, stated timeouts, fixed sleep - never an unbounded wait
  local attempt
  for attempt in $(seq 1 "$WARM_MAX_ATTEMPTS"); do
    if warm_scratch_attempt "$attempt"; then return 0; fi
    if [ "$attempt" -lt "$WARM_MAX_ATTEMPTS" ]; then
      echo "  retry in ${WARM_RETRY_SLEEP_S}s (cold-start readiness race)"
      sleep "$WARM_RETRY_SLEEP_S"
    fi
  done
  echo "  FAIL scratch cluster could not be started after $WARM_MAX_ATTEMPTS bounded attempts of ${WARM_TIMEOUT_S}s each"
  echo "  FAIL this stage stays red: a scratch cluster that cannot come up must be a named failure, never a silent skip"
  return 1
}

run_stage "no foreign project names" no_foreign_names
run_stage "fixture scratch cluster (pg-local ensure)" warm_scratch_cluster
run_fixtures
run_stage "no fixture scratch left behind" no_scratch_leftovers

if [ "$status" -eq 0 ]; then
  echo "DONE: tools/check.sh exit 0"
else
  echo "NOT DONE: tools/check.sh exit 1 - see the failing stages above"
fi
exit "$status"
