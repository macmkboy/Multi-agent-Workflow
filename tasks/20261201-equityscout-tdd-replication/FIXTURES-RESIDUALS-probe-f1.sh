#!/usr/bin/env bash
# F1 evidence probe (FIXTURES-RESIDUALS): resolve_shim_var_dir + clear_shim_table_segments exactly as
# db_existence.sh calls them, against a scratch stand-in table dir so the live cluster's segments are untouched.
set -uo pipefail
REPO=/workspace/multiagent
P=/tmp/f1_probe
STANDIN="$P/var"
source "$REPO/tools/fixtures/fixture_lib.sh"

plant_standin() {  # no args. Rebuild the stand-in table: .meta header + a stale segment + a semaphore.
  rm -rf "$STANDIN"; mkdir -p "$STANDIN"
  printf 'meta\n' > "$STANDIN/.meta"
  printf 'seg\n' > "$STANDIN/seg.7"
  printf 'sem\n' > "$STANDIN/sem.7"
}
contents() {  # one arg: dir -> sorted single-line contents
  find "$1" -mindepth 1 -maxdepth 1 -printf '%f ' 2>/dev/null | sort
}
make_stub() {  # three args: stub path, exit code the stub returns, body it prints as `shim-dir`
  cat > "$1" <<STUB
#!/usr/bin/env bash
if [ "\${1:-}" = "shim-dir" ]; then
  $3
fi
exit $2
STUB
}

mkdir -p "$P"
MSG='PG FAILED: layout header declares SHIM_DIR /tmp/sysvshm but this script runtime table dir is /workspace/.tools/sysvshm/var - fix the header and the script together, never one alone'
make_stub "$P/stub_fail.sh"   1 "echo \"$MSG\""
make_stub "$P/stub_empty.sh"  0 "true"
make_stub "$P/stub_multi.sh"  0 "echo \"$STANDIN\"; echo \"$STANDIN/extra\""
make_stub "$P/stub_outside.sh" 0 "echo /tmp/sysvshm"
make_stub "$P/stub_nodir.sh"  0 "echo \"$STANDIN/nope\""
make_stub "$P/stub_msg_rc0.sh" 0 "echo \"$MSG\""
make_stub "$P/stub_good.sh"   0 "echo \"$STANDIN\""

call_site() {  # two args: pg-local.sh path, expected dir. Exactly db_existence.sh's clear_stale_shim_table.
  local dir rc
  dir="$(resolve_shim_var_dir "$1" "$2")"; rc=$?
  if [ "$rc" -ne 0 ]; then
    printf '%s\n' "$dir"
    return 1
  fi
  clear_shim_table_segments "$dir"
}

echo "== what the OLD db_existence line handed to rm as its operand (shown, never executed) =="
oldmsg="$(bash "$P/stub_fail.sh" shim-dir 2>/dev/null)"; oldrc=$?
printf '  shim-dir stdout (rc=%s): %s\n' "$oldrc" "$oldmsg"
printf '  old operand rm -f received: %s\n' "$oldmsg"/*
printf '  (the glob matched nothing, so the old line cleared nothing and printed nothing)\n'

for stub in stub_fail stub_empty stub_multi stub_outside stub_nodir stub_msg_rc0; do
  plant_standin
  before="$(contents "$STANDIN")"
  out="$(call_site "$P/$stub.sh" "$STANDIN")"; rc=$?
  after="$(contents "$STANDIN")"
  note="$(printf '%s\n' "$out" | grep -o 'shim-dir-[a-z]*' | head -n 1)"
  if [ "$before" = "$after" ]; then untouched=yes; else untouched=NO; fi
  echo "  $stub: rc=$rc note=${note:-none} before=[$before] after=[$after] nothing-cleared=$untouched"
done

plant_standin
out="$(call_site "$P/stub_good.sh" "$STANDIN")"; rc=$?
echo "  stub_good (valid dir): rc=$rc :: $(printf '%s\n' "$out" | tail -n 1)"
echo "  stub_good after=[$(contents "$STANDIN")] - segments gone, .meta header kept"

echo "== resolver asked of the REAL pg-local.sh (read-only; the live table is never swept here) =="
echo "  pg-local.sh shim-dir -> $(bash "$REPO/tools/pg-local.sh" shim-dir)"
echo "  resolve_shim_var_dir -> $(resolve_shim_var_dir "$REPO/tools/pg-local.sh" /workspace/.tools/sysvshm/var)"
rm -rf "$P"
