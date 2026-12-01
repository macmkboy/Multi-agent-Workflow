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

no_scratch_leftovers() {  # fixtures own their scratch trees and must remove them, parents included
  local leftovers
  leftovers="$(ls -d "$(dirname "$SCRATCH_ROOT")"/${SCRATCH_NAMESPACE} 2>/dev/null)"
  if [ -n "$leftovers" ]; then
    echo "  LEFTOVER scratch trees (a fixture failed to remove its own directory):"
    printf '    %s\n' $leftovers
    return 1
  fi
  echo "  clean: no scratch tree left under $(dirname "$SCRATCH_ROOT")/${SCRATCH_NAMESPACE}"
  echo "    (expected root $SCRATCH_ROOT plus one parent per fixture: $FIXTURE_NAMES)"
  return 0
}

run_fixtures() {  # run every fixture, driven by the ONE inventory in fixtures/fixture_lib.sh, which is
  # derived from the fixtures directory itself (CRITIC-BOOTSTRAP-R5 finding 1: the four run_stage lines
  # that used to live here were a second copy, and a fixture added to the directory would be listed by
  # the leftover stage yet never executed). Adding a fixture file now registers it automatically.
  local name executed=0
  for name in $FIXTURE_NAMES; do
    run_stage "fixture $name" bash "fixtures/$name.sh"
    executed=$((executed + 1))
  done
  if [ "$executed" -eq 0 ]; then
    echo "  FAIL no fixtures found in fixtures/ - the derived inventory is empty"
    status=1
  fi
  return 0
}

inventory_covers_fixtures() {  # nothing under fixtures/ may sit unrecognised (TOOLS-GATE2 finding 1):
  # every file there is either a fixture that runs, the library, or named here as deliberately not run.
  local bad rc=0
  bad="$(unrecognised_files)" || rc=1
  if [ -n "$bad" ]; then
    echo "  FAIL unrecognised files under fixtures/ - named here, deliberately NOT run:"
    while IFS= read -r line; do [ -n "$line" ] && echo "    $line"; done <<< "$bad"
    rc=1
  else
    echo "  every file under fixtures/ is the library or a top-level *.sh fixture"
  fi
  return $rc
}

run_stage "bash -n (tools + fixtures)" syntax_all
run_stage "fixture inventory covers every file in fixtures/" inventory_covers_fixtures
warm_scratch_cluster() {  # one warm-up of the shared scratch cluster before any fixture scaffolds (TOOLS-GATE2 flake capture)
  local out rc
  out="$(bash pg-local.sh ensure 2>&1)"; rc=$?
  printf '%s\n' "$out" | sed 's/^/  /'
  if [ "$rc" -ne 0 ]; then echo "  FAIL scratch cluster could not be started"; fi
  return "$rc"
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
