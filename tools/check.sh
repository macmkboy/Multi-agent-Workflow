#!/usr/bin/env bash
# tools/check.sh - the done-gate for multiagent/tools (bootstrap-tdd.sh, its README and the
# fixtures). Invariants: no Docker, no network, no git writes. Every stage prints its own exit
# code; the last line is DONE: or NOT DONE:. Re-run it after ANY change under tools/.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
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

no_foreign_names() {  # nothing this tool ships may bake in another project's database or repo name
  local f rc=0 hit
  for f in bootstrap-tdd.sh bootstrap-tdd-README.md fixtures/*.sh; do
    [ -f "$f" ] || continue
    hit="$(grep -nEi 'clinic|easeapply|koya|equityscout' "$f" | grep -vE '[0-9]{8}-equityscout-tdd-replication')"
    if [ -n "$hit" ]; then
      echo "  FOREIGN NAME in $f:"
      printf '%s\n' "$hit" | sed 's/^/    /'
      rc=1
    else
      echo "  clean $f"
    fi
  done
  echo "  exclusions, declared rather than hidden:"
  echo "  - references to this unit's own run id (20261201-equityscout-tdd-replication) in README"
  echo "    provenance links: they point inside this repo's tasks/ dir and are never copied into a"
  echo "    generated repo;"
  echo "  - check.sh itself, which has to name the four strings in order to search for them;"
  echo "  - pg-local.sh, this harness's scratch-cluster control script: never shipped into a"
  echo "    generated repo, and its scratch identity predates this tool (knowledge/local-postgres.md)."
  return $rc
}

run_stage "bash -n (tools + fixtures)" syntax_all
run_stage "no foreign project names" no_foreign_names
run_stage "fixture precedence" bash fixtures/precedence.sh
run_stage "fixture node_fail_closed" bash fixtures/node_fail_closed.sh
run_stage "fixture ts_local_compiler" bash fixtures/ts_local_compiler.sh
run_stage "fixture db_existence" bash fixtures/db_existence.sh

if [ "$status" -eq 0 ]; then
  echo "DONE: tools/check.sh exit 0"
else
  echo "NOT DONE: tools/check.sh exit 1 - see the failing stages above"
fi
exit "$status"
