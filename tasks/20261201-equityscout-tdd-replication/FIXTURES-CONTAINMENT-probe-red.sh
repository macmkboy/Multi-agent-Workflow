#!/usr/bin/env bash
# RED evidence for FIXTURES-CONTAINMENT: the same two stub answers (RESIDUALS F-1 and F-2), driven against
# resolve_shim_var_dir AS IT WAS at HEAD 5294f78 (the pre-fix library, read out of git without touching the
# working tree). It shows the new fixture assertions failing against unfixed code: both answers ACCEPTED, rc 0,
# and the out-of-tree decoy destroyed by the clear the caller then ran.
set -uo pipefail
cd /workspace/multiagent || exit 1
mkdir -p /workspace/.tmp-containment-probe
git show HEAD:tools/fixtures/fixture_lib.sh > /workspace/.tmp-containment-probe/lib_head.sh || exit 1
source /workspace/.tmp-containment-probe/lib_head.sh
BASE="$(mktemp -d /workspace/.tmp-containment-probe/XXXXXX)"
trap 'rm -rf "$BASE"' EXIT

for edge in dotdot link; do
  if [ "$edge" = dotdot ]; then
    WANT="$BASE/var_$edge"; mkdir -p "$BASE/decoy_probe_$edge/inner" "$WANT"
    printf 'must survive\n' > "$BASE/decoy_probe_$edge/payload.txt"
    printf 'deep\n' > "$BASE/decoy_probe_$edge/inner/deep.txt"
    printf '%s\n' '#!/usr/bin/env bash' "printf '%s\n' \"$WANT/../decoy_probe_$edge\"" > "$BASE/pg_$edge.sh"
  else
    WANT="$BASE/var_$edge"; mkdir -p "$WANT" "$BASE/outside_$edge/inner"
    printf 'must survive\n' > "$BASE/outside_$edge/inner/payload.txt"
    ln -s "$BASE/outside_$edge" "$WANT/inner_link"
    printf '%s\n' '#!/usr/bin/env bash' "printf '%s\n' \"$WANT/inner_link\"" > "$BASE/pg_$edge.sh"
  fi
  dir="$(resolve_shim_var_dir "$BASE/pg_$edge.sh" "$WANT")"; rc=$?
  echo "  F-($edge) pre-fix at HEAD: rc=$rc answer='$dir'"
  if [ "$rc" -eq 0 ]; then
    clear_shim_table_segments "$dir" > /dev/null
    kept=""
    [ -f "$BASE/decoy_probe_$edge/payload.txt" ] && kept="decoy payload INTACT"
    [ -f "$BASE/outside_$edge/inner/payload.txt" ] && kept="$kept outside target INTACT"
    [ -z "$kept" ] && kept="out-of-tree payload DELETED"
    echo "  F-($edge) pre-fix out-of-tree artifact after the clear: $kept"
  fi
done
echo "  (expected RED: both accepted, decoy/target destroyed -> the new cases 6 and 7 would have failed)"
exit 0
