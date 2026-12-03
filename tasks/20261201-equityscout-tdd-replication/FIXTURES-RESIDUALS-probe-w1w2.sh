#!/usr/bin/env bash
# W-1 / W-2 evidence probe (FIXTURES-RESIDUALS): same plant, old library (HEAD d73135f) vs new library.
set -uo pipefail
REPO=/workspace/multiagent
OLDLIB=/tmp/residual_probe/old_fixture_lib.sh
export BOOT_TDD_SCRATCH_ROOT=/workspace/_scratch_boot_resprobe
PROBE_PARENT=""

plant() {  # one arg: parent dir to fill with 3 genuine entries + 1 link
  local p="$1" target="$2"
  rm -rf "$p"
  mkdir -p "$p/.hidden_stale/inner" "$p/genuine_dir"
  printf 'stale\n' > "$p/.hidden_stale/inner/deep.txt"
  printf 'stale\n' > "$p/.hidden_marker"
  ln -s "$target" "$p/redirect"
  echo "  planted 4 entries in $p: $(find "$p" -mindepth 1 -maxdepth 1 | sort | tr '\n' ' ')"
}

mkdir -p /tmp/residual_probe /tmp/residual_probe/target
printf 'must survive\n' > /tmp/residual_probe/target/important.txt
mkdir -p "$BOOT_TDD_SCRATCH_ROOT"
git -C "$REPO" show HEAD:tools/fixtures/fixture_lib.sh > "$OLDLIB"

echo "== A/B OLD (HEAD d73135f sweep: find lists, glob removes) =="
plant "$BOOT_TDD_SCRATCH_ROOT/w1_probe" /tmp/residual_probe/target
BOOT_TDD_SCRATCH_ROOT="$BOOT_TDD_SCRATCH_ROOT" bash -c '
  source /tmp/residual_probe/old_fixture_lib.sh
  scratch_make w1_probe
  echo "  old rc=$?"
' 2>&1 | sed 's/^/  old| /'
echo "  old survivors in $BOOT_TDD_SCRATCH_ROOT/w1_probe: $(find "$BOOT_TDD_SCRATCH_ROOT/w1_probe" -mindepth 1 -maxdepth 1 2>/dev/null | sort | tr '\n' ' ')"
echo "  old link target intact: $([ -e /tmp/residual_probe/target/important.txt ] && echo yes || echo NO)"
echo "  old no_scratch_leftovers would name: $(find /workspace -maxdepth 1 -name '_scratch_boot*' -print | tr '\n' ' ')"
rm -rf "$BOOT_TDD_SCRATCH_ROOT"

echo "== A/B NEW (this unit's sweep: find lists AND removes) =="
plant "$BOOT_TDD_SCRATCH_ROOT/w1_probe" /tmp/residual_probe/target
BOOT_TDD_SCRATCH_ROOT="$BOOT_TDD_SCRATCH_ROOT" bash -c '
  source /workspace/multiagent/tools/fixtures/fixture_lib.sh
  scratch_make w1_probe
  echo "  new rc=$?"
' 2>&1 | sed 's/^/  new| /'
echo "  new survivors in $BOOT_TDD_SCRATCH_ROOT/w1_probe: $(find "$BOOT_TDD_SCRATCH_ROOT/w1_probe" -mindepth 1 -maxdepth 1 2>/dev/null | sort | tr '\n' ' ')"
echo "  new parent still exists: $([ -e "$BOOT_TDD_SCRATCH_ROOT/w1_probe" ] && echo YES || echo 'NO (rollback rmdir succeeded)')"
echo "  new link target intact: $([ -e /tmp/residual_probe/target/important.txt ] && echo yes || echo NO)"
rm -rf "$BOOT_TDD_SCRATCH_ROOT"

echo "== W-2 count honesty (2 genuine + 1 link, new code) =="
rm -rf "$BOOT_TDD_SCRATCH_ROOT"; mkdir -p "$BOOT_TDD_SCRATCH_ROOT"
plant2() { local p="$1"; rm -rf "$p"; mkdir -p "$p/stale_dir"; printf 'x\n' > "$p/stale_file"; ln -s /tmp/residual_probe/target "$p/redirect"; }
plant2 "$BOOT_TDD_SCRATCH_ROOT/w2_probe"
BOOT_TDD_SCRATCH_ROOT="$BOOT_TDD_SCRATCH_ROOT" bash -c '
  source /workspace/multiagent/tools/fixtures/fixture_lib.sh
  scratch_make w2_probe
  echo "  w2 rc=$?"
' 2>&1 | grep -E "REFUSED|swept|FAIL" | sed 's/^/  w2| /'
echo "  planted 3 entries; the printed count excludes the link removed by name"
echo "  leftovers after the new run: $(find /workspace -maxdepth 1 -name '_scratch_boot*' -print | tr '\n' ' ')"
rm -rf "$BOOT_TDD_SCRATCH_ROOT"
echo "  scratch root removed for the probe: $([ -e "$BOOT_TDD_SCRATCH_ROOT" ] && echo LEFTOVER || echo clean)"
