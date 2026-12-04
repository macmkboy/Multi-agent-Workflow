#!/usr/bin/env bash
# Fixture 4 - gate 15 wiring under a poisoned http_proxy: a TS package with no repo-local compiler is a
# named red stage and no registry fetch is attempted; with a repo-local compiler present the gate calls
# node_modules/.bin/tsc with --project/--noEmit. The "present" half uses a stub that only records its
# arguments - the fixture never downloads a compiler, and the poisoned proxy proves nothing could be.
set -uo pipefail
TOOLS="$(cd "$(dirname "$0")/.." && pwd)"
source "$TOOLS/fixtures/fixture_lib.sh"
BOOT="$TOOLS/bootstrap-tdd.sh"
scratch_make ts_local_compiler || exit 1  # this fixture owns this directory and removes all of it on exit
trap scratch_remove EXIT
poison_env

make_ts_repo() {  # one arg: repo directory to create as a TS package with a wired test script
  mkdir -p "$1/src"
  cat > "$1/package.json" <<'PKG'
{
  "name": "ts_demo",
  "version": "1.0.0",
  "scripts": { "test": "node --test" }
}
PKG
  cat > "$1/tsconfig.json" <<'TSCONFIG'
{
  "compilerOptions": {
    "strict": true,
    "target": "ES2022",
    "module": "nodenext",
    "noEmit": true
  },
  "include": ["src"]
}
TSCONFIG
  cat > "$1/src/label.ts" <<'TSFILE'
export function label(n: number): string {
  return `n=${n}`;
}
TSFILE
  cat > "$1/wiring.test.js" <<'JS'
import test from 'node:test';
import assert from 'node:assert/strict';

test('node tests run alongside the typecheck stage', () => {
  assert.equal(2 + 2, 4);
});
JS
}

only_executed_npx() {  # one arg: generated gate; prints lines where npx is a command, not prose
  grep -v '^[[:space:]]*#' "$1" | grep -E '(^|[^a-zA-Z0-9_])npx[[:space:]]+[a-zA-Z]'
}

A="$TMP/ts_no_compiler"
make_ts_repo "$A"
bash "$BOOT" "$A" > "$TMP/a.scaffold" 2>&1; rc=$?
expect_rc "scaffold of the TS package succeeds" 0 "$rc"
( cd "$A" && bash scripts/check.sh ) > "$TMP/a.out" 2>&1; rc=$?
expect_rc "TS package with no repo-local compiler exits 1" 1 "$rc"
expect_line "the red stage is named" "no repo-local TypeScript compiler" "$TMP/a.out"
expect_line "the gate says it will not fetch a compiler" "will not fetch a compiler through npx" "$TMP/a.out"
reject_line "no registry error means no fetch was attempted" "npm error" "$TMP/a.out"
reject_line "no refused proxy connection was attempted" "ECONNREFUSED" "$TMP/a.out"
reject_line "no DNS failure was attempted" "ENOTFOUND" "$TMP/a.out"
npx_lines="$(only_executed_npx "$A/scripts/check.sh")"
if [ -n "$npx_lines" ]; then
  echo "  FAIL the generated gate executes npx:"
  printf '%s\n' "$npx_lines" | sed 's/^/    /'
  FAILS=$((FAILS + 1))
else
  echo "  ok   the generated gate contains no npx command (npx appears only inside prose)"
fi

B="$TMP/ts_with_local_compiler"
make_ts_repo "$B"
bash "$BOOT" "$B" > "$TMP/b.scaffold" 2>&1; rc=$?
expect_rc "scaffold of the second TS package succeeds" 0 "$rc"
mkdir -p "$B/node_modules/.bin"
cat > "$B/node_modules/.bin/tsc" <<'STUB'
#!/usr/bin/env bash
# Fixture stand-in for an installed repo-local compiler: records its arguments, exits 0.
# It proves the gate calls node_modules/.bin/tsc with the real flags; nothing is fetched.
printf '%s\n' "$@" > "${TSC_STUB_LOG:?fixture must set TSC_STUB_LOG}"
exit 0
STUB
chmod +x "$B/node_modules/.bin/tsc"
( cd "$B" && TSC_STUB_LOG="$TMP/tsc-args.txt" bash scripts/check.sh ) > "$TMP/b.out" 2>&1; rc=$?
expect_rc "TS package with a repo-local compiler exits 0" 0 "$rc"
expect_line "it prints the DONE verdict" "DONE: check.sh exit 0" "$TMP/b.out"
expect_line "the repo-local compiler received --project" "--project" "$TMP/tsc-args.txt"
expect_line "the repo-local compiler received --noEmit" "--noEmit" "$TMP/tsc-args.txt"
expect_line "the repo-local compiler received the tsconfig path" "tsconfig.json" "$TMP/tsc-args.txt"

# C - a typecheck script under any of the conventional names is wired by name (gate 15), and the repo
# own script is what runs; D - with no typecheck script and no tsconfig the stage names the gap and
# stays a printed gap, not a red one, because nothing in the package is TypeScript.
make_alias_repo() {  # one arg: repo directory: a JS package whose typecheck lives in a named script
  mkdir -p "$1/scripts"
  cat > "$1/package.json" <<'PKG'
{
  "name": "ts_alias",
  "version": "1.0.0",
  "scripts": { "test": "node --test", "check:types": "node scripts/typecheck_note.js" }
}
PKG
  cat > "$1/scripts/typecheck_note.js" <<'JS'
// Fixture stand-in for a repo's own typecheck entry point: it prints a marker the gate can show.
console.log('repo-local typecheck entry point ran');
JS
  cat > "$1/wiring.test.js" <<'JS'
import test from 'node:test';
import assert from 'node:assert/strict';

test('the alias typecheck script runs beside the tests', () => {
  assert.equal(3 + 3, 6);
});
JS
}

C="$TMP/ts_alias_script"
make_alias_repo "$C"
bash "$BOOT" "$C" > "$TMP/c.scaffold" 2>&1; rc=$?
expect_rc "scaffold of the alias-script package succeeds" 0 "$rc"
( cd "$C" && bash scripts/check.sh ) > "$TMP/c.out" 2>&1; rc=$?
expect_rc "a package with a check:types script exits 0" 0 "$rc"
expect_line "the gate wired the named script" "npm run check:types" "$TMP/c.out"
expect_line "the repo own entry point actually ran" "repo-local typecheck entry point ran" "$TMP/c.out"
reject_line "a wired typecheck is never reported as a gap" "not wired - no typecheck script and no tsconfig.json" "$TMP/c.out"
expect_line "it prints the DONE verdict" "DONE: check.sh exit 0" "$TMP/c.out"

D="$TMP/ts_no_config"
mkdir -p "$D"
cat > "$D/package.json" <<'PKG'
{
  "name": "ts_no_config",
  "version": "1.0.0",
  "scripts": { "test": "node --test" }
}
PKG
cat > "$D/wiring.test.js" <<'JS'
import test from 'node:test';
import assert from 'node:assert/strict';

test('tests run with no TypeScript config present', () => {
  assert.equal(4 + 4, 8);
});
JS
bash "$BOOT" "$D" > "$TMP/d.scaffold" 2>&1; rc=$?
expect_rc "scaffold of the no-tsconfig package succeeds" 0 "$rc"
( cd "$D" && bash scripts/check.sh ) > "$TMP/d.out" 2>&1; rc=$?
expect_rc "no tsconfig and no typecheck script exits 0" 0 "$rc"
expect_line "the gap is named" "not wired - no typecheck script and no tsconfig.json" "$TMP/d.out"
expect_line "the gap says the gate will not assume a global compiler" "will not assume a global tsc" "$TMP/d.out"
expect_line "the test stage still ran" "node tests (.): 0" "$TMP/d.out"
expect_line "it prints the DONE verdict" "DONE: check.sh exit 0" "$TMP/d.out"

fixture_report "ts_local_compiler"
