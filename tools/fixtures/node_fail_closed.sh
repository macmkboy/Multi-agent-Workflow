#!/usr/bin/env bash
# Fixture 3 - a detected node package that runs no tests cannot certify itself as done, and the
# same package wired to `node --test` passes. Two throwaways under one temp dir, removed on exit.
set -uo pipefail
TOOLS="$(cd "$(dirname "$0")/.." && pwd)"
source "$TOOLS/fixtures/fixture_lib.sh"
BOOT="$TOOLS/bootstrap-tdd.sh"
mkdir -p /workspace/_scratch_boot_fix3
TMP="$(mktemp -d /workspace/_scratch_boot_fix3/node_fail_closed.XXXXXX)" || exit 1
trap 'rm -rf "$TMP"' EXIT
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

fixture_report "node_fail_closed"
