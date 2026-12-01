#!/usr/bin/env bash
# Fixture 1 - scratch identity precedence: flag > env > derivation, in all four combinations,
# plus proof that the winning identity is what actually lands in the generated repo.
# Everything it creates lives under one temp dir and is removed on exit; the dry-run cases
# write nothing at all.
set -uo pipefail
TOOLS="$(cd "$(dirname "$0")/.." && pwd)"
source "$TOOLS/fixtures/fixture_lib.sh"
BOOT="$TOOLS/bootstrap-tdd.sh"
mkdir -p /workspace/_scratch_boot_fix3
TMP="$(mktemp -d /workspace/_scratch_boot_fix3/precedence.XXXXXX)" || exit 1
trap 'rm -rf "$TMP"' EXIT

make_repo() {  # one arg: repo directory to create as a minimal Python+Postgres repo
  mkdir -p "$1"
  cat > "$1/pyproject.toml" <<'MANIFEST'
[project]
name = "prec_demo"
version = "0.1.0"
requires-python = ">=3.12"
dependencies = ["psycopg[binary]"]
MANIFEST
}

REPO="$TMP/prec_demo"
make_repo "$REPO"

bash "$BOOT" "$REPO" --dry-run > "$TMP/a.out" 2>&1; rc=$?
expect_rc "case A (no flag, no env) runs" 0 "$rc"
expect_line "case A derives database and role from the repo name" "database prec_demo_test as role prec_demo" "$TMP/a.out"
expect_line "case A cites derivation as the source" "(db source: derived from repo name; role source: derived from repo name)" "$TMP/a.out"

BOOTSTRAP_TEST_DB=envdb BOOTSTRAP_TEST_USER=envuser bash "$BOOT" "$REPO" --dry-run > "$TMP/b.out" 2>&1; rc=$?
expect_rc "case B (env only) runs" 0 "$rc"
expect_line "case B takes the env pair" "database envdb as role envuser" "$TMP/b.out"
expect_line "case B cites the env as the source" "(db source: env BOOTSTRAP_TEST_DB; role source: env BOOTSTRAP_TEST_USER)" "$TMP/b.out"

bash "$BOOT" "$REPO" --dry-run --test-db flagdb --test-user flaguser > "$TMP/c.out" 2>&1; rc=$?
expect_rc "case C (flag only) runs" 0 "$rc"
expect_line "case C takes the flag pair" "database flagdb as role flaguser" "$TMP/c.out"
expect_line "case C cites the flag as the source" "(db source: --test-db flag; role source: --test-user flag)" "$TMP/c.out"

BOOTSTRAP_TEST_DB=envdb BOOTSTRAP_TEST_USER=envuser bash "$BOOT" "$REPO" --dry-run --test-db flagdb --test-user flaguser > "$TMP/d.out" 2>&1; rc=$?
expect_rc "case D (flag AND env) runs" 0 "$rc"
expect_line "case D the flag pair wins" "database flagdb as role flaguser" "$TMP/d.out"
reject_line "case D the env pair does not win" "database envdb as role envuser" "$TMP/d.out"
reject_line "case D no env source is cited" "env BOOTSTRAP_TEST_DB" "$TMP/d.out"

WRITE_REPO="$TMP/prec_write"
make_repo "$WRITE_REPO"
BOOTSTRAP_TEST_DB=envdb BOOTSTRAP_TEST_USER=envuser bash "$BOOT" "$WRITE_REPO" --test-db flagdb --test-user flaguser > "$TMP/e.out" 2>&1; rc=$?
expect_rc "case E writes the repo" 0 "$rc"
expect_line "case E the written DSN rule carries the flag role" "flaguser@" "$WRITE_REPO/tests/dsn_env.py"
expect_line "case E the written DSN rule carries the flag database" "/flagdb" "$WRITE_REPO/tests/dsn_env.py"
reject_line "case E the written DSN rule ignores the env pair" "envdb" "$WRITE_REPO/tests/dsn_env.py"
if bash -n "$WRITE_REPO/scripts/check.sh"; then echo "  ok   case E the generated gate parses"; else echo "  FAIL case E generated gate does not parse"; FAILS=$((FAILS + 1)); fi

fixture_report "precedence"
