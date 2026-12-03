#!/usr/bin/env bash
# FIXTURES-CONTAINMENT probe (closes CRITIC-FIXTURES-RESIDUALS F-1 and F-2): drives
# resolve_shim_var_dir directly against fake pg-local.sh stubs and reports, for each edge, the
# resolver's rc, its named condition, whether a path was handed to the caller, and whether the
# out-of-tree artifact survived. No cluster and no real shim table are touched.
set -uo pipefail
TOOLS=/workspace/multiagent/tools
source "$TOOLS/fixtures/fixture_lib.sh"

mkdir -p /workspace/.tmp-containment-probe
BASE="$(mktemp -d /workspace/.tmp-containment-probe/XXXXXX)"
trap 'rm -rf "$BASE"' EXIT

caller_path() {  # the db_existence.sh caller shape: resolve, and clear ONLY on rc 0
  local pgl="$1" want="$2" dir rc
  dir="$(resolve_shim_var_dir "$pgl" "$want")"; rc=$?
  if [ "$rc" -ne 0 ]; then printf '%s\n' "$dir" > "$BASE/handed.txt"; return 1; fi
  printf '%s\n' "$dir" > "$BASE/handed.txt"
  clear_shim_table_segments "$dir" > /dev/null
  return 0
}

echo "== F-1: a ..-bearing answer inside the allowlist text =="
EXPECT1="$BASE/var1"; DECOY1="$BASE/decoy_probe"; mkdir -p "$EXPECT1" "$DECOY1/inner"
printf 'must survive\n' > "$DECOY1/payload.txt"; printf 'deep\n' > "$DECOY1/inner/deep.txt"; printf 'seg\n' > "$EXPECT1/seg.9"
printf '#!/usr/bin/env bash\nprintf %%s\\\\n "%s/../decoy_probe"\n' "$EXPECT1" > "$BASE/pg_dotdot.sh"
out1="$(caller_path "$BASE/pg_dotdot.sh" "$EXPECT1")"; rc1=$?
echo "  rc=$rc1  named=$(printf '%s' "$out1" | grep -o 'shim-dir-[a-z-]*' | head -1)"
echo "  handed to caller: $(head -c 200 "$BASE/handed.txt" | tr '\n' ' ')"
echo "  decoy payload after clear attempt: $([ -f "$DECOY1/payload.txt" ] && echo INTACT || echo DELETED)"
echo "  decoy nested file after clear attempt: $([ -f "$DECOY1/inner/deep.txt" ] && echo INTACT || echo DELETED)"
echo "  decoy dir after clear attempt:     $([ -d "$DECOY1" ] && echo INTACT || echo DELETED)"
echo "  expected dir segment kept:         $([ -f "$EXPECT1/seg.9" ] && echo INTACT || echo DELETED)"

echo "== F-2: a symlink inside the expected dir pointing outside =="
EXPECT2="$BASE/var2"; OUTSIDE2="$BASE/outside_target"; mkdir -p "$EXPECT2" "$OUTSIDE2/inner"
printf 'must survive\n' > "$OUTSIDE2/inner/payload.txt"; ln -s "$OUTSIDE2" "$EXPECT2/inner_link"
printf '#!/usr/bin/env bash\nprintf %%s\\\\n "%s/inner_link"\n' "$EXPECT2" > "$BASE/pg_link.sh"
out2="$(caller_path "$BASE/pg_link.sh" "$EXPECT2")"; rc2=$?
echo "  rc=$rc2  named=$(printf '%s' "$out2" | grep -o 'shim-dir-[a-z-]*' | head -1)"
echo "  handed to caller: $(head -c 200 "$BASE/handed.txt" | tr '\n' ' ')"
echo "  link still a link:   $([ -L "$EXPECT2/inner_link" ] && echo INTACT || echo REMOVED)"
echo "  outside target:      $([ -f "$OUTSIDE2/inner/payload.txt" ] && echo INTACT || echo DELETED)"

echo "== valid: the real pg-local.sh shim-dir answer, expected dir as db_existence declares it =="
out3="$(resolve_shim_var_dir "$TOOLS/pg-local.sh" "/workspace/.tools/sysvshm/var")"; rc3=$?
echo "  rc=$rc3  resolver returned: $out3"
echo "  canonical expected dir:      $(cd /workspace/.tools/sysvshm/var && pwd -P)"
echo "  real shim table left as found: $(ls -A /workspace/.tools/sysvshm/var | tr '\n' ' ')"
exit 0
