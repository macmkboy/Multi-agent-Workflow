#!/usr/bin/env bash
# FIXTURES-CONTAINMENT regression probe: all eight resolver conditions, in order, against the FIXED
# resolve_shim_var_dir. The six pre-existing named refusals (SHIM-F1 / CRITIC-SHIM-RESIDUALS) must keep their
# names and codes; the two containment edges (RESIDUALS F-1, F-2) now answer with shim-dir-escapes-expected;
# the valid answer must still return 0 with the canonical expected dir. Every stub is written with its own
# heredoc so the path it prints is literal, not a variable that vanishes in the stub's own shell.
set -uo pipefail
source /workspace/multiagent/tools/fixtures/fixture_lib.sh
mkdir -p /workspace/.tmp-containment-probe
B="$(mktemp -d /workspace/.tmp-containment-probe/XXXXXX)"; trap 'rm -rf "$B"' EXIT
W="$B/var"; mkdir -p "$W"
run() {  # label, stub path: print the resolver's rc and the condition it named (empty when it accepted)
  local label="$1" stub="$2" d rc
  d="$(resolve_shim_var_dir "$stub" "$W")"; rc=$?
  printf '  %-24s rc=%d named=%s\n' "$label" "$rc" "$(printf '%s\n' "$d" | grep -o 'shim-dir-[a-z-]*' | head -1)"
}
cat > "$B/pg_rc.sh" <<'S'
#!/usr/bin/env bash
exit 1
S
cat > "$B/pg_empty.sh" <<'S'
#!/usr/bin/env bash
printf '\n'
S
cat > "$B/pg_multi.sh" <<'S'
#!/usr/bin/env bash
printf 'a\nb\n'
S
cat > "$B/pg_ws.sh" <<'S'
#!/usr/bin/env bash
printf 'a b\n'
S
cat > "$B/pg_outside.sh" <<S
#!/usr/bin/env bash
printf '%s\n' "$B/not_the_table_dir"
S
cat > "$B/pg_nodir.sh" <<S
#!/usr/bin/env bash
printf '%s\n' "$W/never_created"
S
cat > "$B/pg_dotdot.sh" <<S
#!/usr/bin/env bash
printf '%s\n' "$W/../evil_probe"
S
mkdir -p "$B/evil_probe" && printf 'must survive\n' > "$B/evil_probe/payload.txt"
cat > "$B/pg_link.sh" <<S
#!/usr/bin/env bash
ln -s "$B/outside_target" "$W/inner_link"
printf '%s\n' "$W/inner_link"
S
mkdir -p "$B/outside_target" && printf 'must survive\n' > "$B/outside_target/payload.txt"
cat > "$B/pg_valid.sh" <<S
#!/usr/bin/env bash
printf '%s\n' "$W"
S
run "1 zero exit"            "$B/pg_rc.sh"
run "2 empty answer"         "$B/pg_empty.sh"
run "3 multiline answer"     "$B/pg_multi.sh"
run "4 whitespace answer"    "$B/pg_ws.sh"
run "5 outside allowlist"    "$B/pg_outside.sh"
run "6 not a directory"      "$B/pg_nodir.sh"
run "7 F-1 ..-bearing"       "$B/pg_dotdot.sh"
run "8 F-2 symlink escape"   "$B/pg_link.sh"
run "9 valid answer"         "$B/pg_valid.sh"
[ -f "$B/evil_probe/payload.txt" ] && echo "  F-1 out-of-tree payload: INTACT" || echo "  F-1 out-of-tree payload: DELETED"
[ -f "$B/outside_target/payload.txt" ] && echo "  F-2 out-of-tree target:  INTACT" || echo "  F-2 out-of-tree target:  DELETED"
[ -e "$W/inner_link" ] && echo "  F-2 planted link untouched: INTACT" || echo "  F-2 planted link untouched: REMOVED"
exit 0
