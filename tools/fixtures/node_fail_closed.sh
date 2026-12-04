#!/usr/bin/env bash
# Fixture 3 - a detected node package that runs no tests cannot certify itself as done, and the
# same package wired to `node --test` passes. Two throwaways under one temp dir, removed on exit.
set -uo pipefail
TOOLS="$(cd "$(dirname "$0")/.." && pwd)"
source "$TOOLS/fixtures/fixture_lib.sh"
BOOT="$TOOLS/bootstrap-tdd.sh"
scratch_make node_fail_closed || exit 1  # this fixture owns this directory and removes all of it on exit
trap scratch_remove EXIT
poison_env

A="$TMP/no_test_pkg"
mkdir -p "$A"
cat > "$A/package.json" <<'PKG'
{
  "name": "no_test_pkg",
  "version": "1.0.0"
}
PKG
bash "$BOOT" "$A" > "$TMP/a.scaffold" 2>&1; rc=$?
expect_rc "scaffold of the test-less package succeeds" 0 "$rc"
( cd "$A" && bash scripts/check.sh ) > "$TMP/a.out" 2>&1; rc=$?
expect_rc "node package with no test script exits 1" 1 "$rc"
expect_line "it names the reason" "no test script wired in" "$TMP/a.out"
expect_line "it prints the NOT DONE verdict" "NOT DONE: check.sh exit 1" "$TMP/a.out"
reject_line "it is not dressed up as done" "DONE: check.sh exit 0" "$TMP/a.out"

B="$TMP/node_test_pkg"
mkdir -p "$B"
cat > "$B/package.json" <<'PKG'
{
  "name": "node_test_pkg",
  "version": "1.0.0",
  "scripts": { "test": "node --test" }
}
PKG
cat > "$B/wiring.test.js" <<'JS'
import test from 'node:test';
import assert from 'node:assert/strict';

test('generated gate exercises a real test runner', () => {
  assert.equal(2 + 2, 4);
});
JS
bash "$BOOT" "$B" > "$TMP/b.scaffold" 2>&1; rc=$?
expect_rc "scaffold of the wired package succeeds" 0 "$rc"
( cd "$B" && bash scripts/check.sh ) > "$TMP/b.out" 2>&1; rc=$?
expect_rc "node package wired to node --test exits 0" 0 "$rc"
expect_line "the test stage ran and passed" "node tests" "$TMP/b.out"
expect_line "it prints the DONE verdict" "DONE: check.sh exit 0" "$TMP/b.out"

# C - a vitest config is a test signal even without a test script: the gate wires the repo-local
# runner, and a not-wired typecheck stage beside it stays a printed gap, not a red one.
C="$TMP/vitest_config"
mkdir -p "$C/node_modules/.bin"
cat > "$C/package.json" <<'PKG'
{
  "name": "vitest_config",
  "version": "1.0.0"
}
PKG
cat > "$C/vitest.config.ts" <<'CFG'
import { defineConfig } from 'vitest/config';

export default defineConfig({ test: { include: ['*.test.ts'] } });
CFG
cat > "$C/node_modules/.bin/vitest" <<'STUB'
#!/usr/bin/env bash
# Fixture stand-in for an installed repo-local vitest: records its arguments, exits 0. Nothing is fetched.
printf '%s\n' "$@" > "${VITEST_STUB_LOG:?fixture must set VITEST_STUB_LOG}"
exit 0
STUB
chmod +x "$C/node_modules/.bin/vitest"
bash "$BOOT" "$C" > "$TMP/c.scaffold" 2>&1; rc=$?
expect_rc "scaffold of the vitest-config package succeeds" 0 "$rc"
( cd "$C" && VITEST_STUB_LOG="$TMP/vitest-args.txt" bash scripts/check.sh ) > "$TMP/c.out" 2>&1; rc=$?
expect_rc "vitest config with a repo-local runner exits 0" 0 "$rc"
expect_line "the gate wired the repo-local vitest runner" "vitest run (.): 0" "$TMP/c.out"
expect_line "the runner was called with run" "run" "$TMP/vitest-args.txt"
expect_line "the unwired typecheck stage is named as a gap" "not wired - no typecheck script and no tsconfig.json" "$TMP/c.out"
reject_line "a gap in a tooling stage does not make the gate red" "NOT DONE: check.sh exit 1" "$TMP/c.out"
expect_line "it prints the DONE verdict" "DONE: check.sh exit 0" "$TMP/c.out"

# D - a jest config with no repo-local runner is a named red, and still no npx fetch is attempted.
D="$TMP/jest_no_runner"
mkdir -p "$D"
cat > "$D/package.json" <<'PKG'
{
  "name": "jest_no_runner",
  "version": "1.0.0"
}
PKG
cat > "$D/jest.config.js" <<'CFG'
module.exports = { testMatch: ['**/*.test.js'] };
CFG
bash "$BOOT" "$D" > "$TMP/d.scaffold" 2>&1; rc=$?
expect_rc "scaffold of the runner-less jest package succeeds" 0 "$rc"
( cd "$D" && bash scripts/check.sh ) > "$TMP/d.out" 2>&1; rc=$?
expect_rc "jest config with no repo-local runner exits 1" 1 "$rc"
expect_line "it names the missing runner" "no repo-local jest runner" "$TMP/d.out"
expect_line "it says it will not fetch one" "will not fetch a runner through npx" "$TMP/d.out"
reject_line "no registry error means no fetch was attempted" "npm error" "$TMP/d.out"

fixture_report "node_fail_closed"
