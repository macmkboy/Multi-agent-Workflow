#!/usr/bin/env bash
# Fixture 2 - the gate proves database EXISTENCE (not server liveness) with no network and no dependency
# install: absent object -> NOT FOUND + exit 1, then provisioned -> EXISTS + exit 0. Repo, database and
# role are throwaways created and dropped here; the scratch cluster is stopped again if this fixture
# started it.
set -uo pipefail
TOOLS="$(cd "$(dirname "$0")/.." && pwd)"
source "$TOOLS/fixtures/fixture_lib.sh"
BOOT="$TOOLS/bootstrap-tdd.sh"
PGL="$TOOLS/pg-local.sh"
ADMIN_ROLE="${BOOTSTRAP_PG_ADMIN_ROLE:-pgtest}"
# The shim's runtime table directory, exactly as pg-local.sh declares it ($ROOT/var, and shim_layout.h's SHIM_DIR
# is checked against that same value). It appears here only as the ALLOWLIST the resolver checks an answer
# against - the path actually used always comes from `pg-local.sh shim-dir`, never from this line.
# BOOT_TDD_SHIM_TABLE_DIR overrides it so the guard is testable against a scratch stand-in.
SHIM_TABLE_DIR="${BOOT_TDD_SHIM_TABLE_DIR:-/workspace/.tools/sysvshm/var}"
REPO_NAME="dbgate_fix3"
DB="${REPO_NAME}_test"
ROLE="$REPO_NAME"
HOST=""
PORT=""
STOP_CLUSTER=0

scratch_make db_existence || exit 1  # this fixture owns this directory and removes all of it on exit

pg_ready() {
  pg_isready -q -h "${HOST:-127.0.0.1}" -p "${PORT:-5433}" -U "$ADMIN_ROLE" -d postgres >/dev/null 2>&1
}

admin_sql() {  # one arg: exactly ONE statement, in its own psql invocation. Two statements in a single
              # -c form one implicit transaction, where a failing DROP DATABASE aborts the DROP ROLE with
              # it (gate 11), so no statement list is ever issued here and a failure is reported rather
              # than discarded.
  local sql="$1" out rc
  out="$(psql -h "${HOST:-127.0.0.1}" -p "${PORT:-5433}" -U "$ADMIN_ROLE" -d postgres -q -c "$sql" 2>&1)"
  rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "  psql statement failed (rc=$rc): $sql"
    printf '%s\n' "$out" | sed 's/^/      psql| /'
  fi
  return "$rc"
}

provision_scratch() {  # CREATE DATABASE cannot run inside a multi-statement transaction: two -c flags
  psql -h "${HOST:-127.0.0.1}" -p "${PORT:-5433}" -U "$ADMIN_ROLE" -d postgres -q \
    -c "CREATE ROLE $ROLE LOGIN;" -c "CREATE DATABASE $DB OWNER $ROLE;"
}

show_gate() {  # one arg: captured gate output; echoes the lines that carry the verdict
  grep -E 'test DB:|DSN resolved|pytest|ruff|tsc|DONE' "$1" | sed 's/^/    gate| /'
}

cleanup() {
  if pg_ready; then
    admin_sql "DROP DATABASE IF EXISTS $DB;"
    admin_sql "DROP ROLE IF EXISTS $ROLE;"
  fi
  if [ "$STOP_CLUSTER" -eq 1 ]; then bash "$PGL" stop > /dev/null 2>&1; fi
  scratch_remove
}
trap cleanup EXIT

read_scratch_endpoint() {  # host and port come from pg-local.sh, never hard-coded here
  local dsn endpoint rest
  dsn="$(bash "$PGL" dsn 2>/dev/null | head -n 1)"
  endpoint="${dsn#*://}"
  endpoint="${endpoint##*@}"
  HOST="${endpoint%%:*}"
  rest="${endpoint#*:}"
  PORT="${rest%%/*}"
  case "$HOST" in 127.0.0.1|localhost|::1) ;; *) echo "  FAIL pg-local.sh reported a non-loopback host ($HOST)"; return 1 ;; esac
  case "$PORT" in ''|*[!0-9]*) PORT="5433" ;; esac
  return 0
}

clear_stale_shim_table() {  # no args. Ask pg-local.sh where the shim table is, verify the answer, clear only a verified directory.
  local dir rc
  dir="$(resolve_shim_var_dir "$PGL" "$SHIM_TABLE_DIR")"; rc=$?
  if [ "$rc" -ne 0 ]; then
    printf '%s\n' "$dir"   # the resolver's named refusal is printed, never dropped into the assignment
    return 1
  fi
  clear_shim_table_segments "$dir"
}

start_cluster() {  # bring the scratch cluster up inside this invocation and wait for it
  bash "$PGL" ensure > "$TMP/pg-ensure.log" 2>&1
  local i
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do pg_ready && return 0; sleep 1; done
  # This harness SIGKILLs detached postmasters and leaves the file-backed SysV shim behind, so
  # pg-local.sh's background start can die mid-recovery. Recovery: clear stale segments, then hold the
  # postmaster as a child of this invocation, which lives exactly as long as the fixture does.
  pkill -9 -f "postgres -D /workspace/.local/pgdata" > /dev/null 2>&1
  sleep 2
  # Clear the shim's stale segments - but ASK where they are, and CHECK the answer. They used to be hard-coded as
  # /tmp/sysvshm; since SHIM-RESIDUALS F-E the table is durable, so wiping the old path would clear nothing and
  # leave the fixture fighting a table it never touched. F1 (CRITIC-SHIM-RESIDUALS) closed the other half of that
  # hole: pg-local.sh's fail() prints "PG FAILED: ..." on STDOUT and exits 1, so the previous
  # `rm -f "$(bash "$PGL" shim-dir 2>/dev/null)"/*` turned that message into the glob - 2>/dev/null could not
  # suppress it, nothing was cleared, and nothing was said. The resolver now rejects any answer that is not a
  # single path inside the declared table dir, printing which shim-dir-* condition fired, and this fixture then
  # clears nothing at all.
  if ! clear_stale_shim_table; then
    echo "  NOTE proceeding to the held-postmaster start with the shim table left as found"
  fi
  bash "$PGL" run > "$TMP/pg-run.log" 2>&1 &
  STOP_CLUSTER=1
  for i in $(seq 1 45); do pg_ready && return 0; sleep 1; done
  return 1
}

read_scratch_endpoint || exit 1
if ! start_cluster; then
  echo "db_existence: NOT RUN - the scratch cluster could not be started (see pg-ensure.log / pg-run.log)"
  exit 1
fi

REPO="$TMP/$REPO_NAME"
mkdir -p "$REPO/tests"
cat > "$REPO/pyproject.toml" <<'MANIFEST'
[project]
name = "dbgate-fix3"
version = "0.1.0"
requires-python = ">=3.12"
dependencies = ["psycopg[binary]"]
MANIFEST
cat > "$REPO/tests/test_scratch_backend.py" <<'PYTEST'
"""The gate must name a loopback scratch backend for the suite to run against."""

from dsn_env import resolve_test_dsn


def test_scratch_backend_is_loopback() -> None:
    dsn, _note = resolve_test_dsn()
    assert "127.0.0.1" in dsn
PYTEST

# pre-clean of debris from a killed earlier run: two invocations, both errors reported (gate 11)
admin_sql "DROP DATABASE IF EXISTS $DB;"
admin_sql "DROP ROLE IF EXISTS $ROLE;"
bash "$BOOT" "$REPO" > "$TMP/scaffold.log" 2>&1; rc=$?
expect_rc "scaffold succeeds" 0 "$rc"

poison_env
( cd "$REPO" && bash scripts/check.sh ) > "$TMP/run1.out" 2>&1; rc1=$?
echo "  -- run 1: resolved database does not exist, network poisoned --"
show_gate "$TMP/run1.out"
expect_rc "absent database exits 1" 1 "$rc1"
expect_line "DSN resolved with no driver install" "DSN resolved by" "$TMP/run1.out"
expect_line "probe names the database and endpoint" "test DB: $DB NOT FOUND on $HOST:$PORT" "$TMP/run1.out"
expect_line "provisioning command is printed" "CREATE DATABASE $DB OWNER $ROLE" "$TMP/run1.out"
expect_line "admin role described as a role name, not a credential" "role name, never a credential" "$TMP/run1.out"
expect_line "pytest is skipped rather than run blind" "pytest: SKIPPED" "$TMP/run1.out"
reject_line "an absent database is never DONE" "DONE: check.sh exit 0" "$TMP/run1.out"

provision_scratch > "$TMP/create.log" 2>&1; rc=$?
expect_rc "provisioning the throwaway role and database succeeds" 0 "$rc"
( cd "$REPO" && bash scripts/check.sh ) > "$TMP/run2.out" 2>&1; rc2=$?
echo "  -- run 2: same poisoned network, database now exists --"
show_gate "$TMP/run2.out"
expect_line "probe reports the database EXISTS" "test DB: $DB EXISTS on $HOST:$PORT" "$TMP/run2.out"
expect_line "the suite ran" "pytest" "$TMP/run2.out"
expect_rc "existing database exits 0" 0 "$rc2"
expect_line "the gate prints the DONE verdict" "DONE: check.sh exit 0" "$TMP/run2.out"

# Named-DB provisioning stays guidance, never an action of the scaffolder or of the generated gate (W2):
# the gate prints the one provisioning command for the operator, and never runs a cluster-admin tool itself.
only_executed_pgtool() {  # one arg: generated gate. pg-local.sh lines that would really run it.
  grep -v '^[[:space:]]*#' "$1" | grep -v '^[[:space:]]*echo' | grep -E 'pg-local\.sh|initdb|createdb'
}

expect_line "the generated gate prints the named provisioning command for the operator" \
  'CREATE DATABASE $db OWNER $user' "$REPO/scripts/check.sh"
pgtool_lines="$(only_executed_pgtool "$REPO/scripts/check.sh")"
if [ -n "$pgtool_lines" ]; then
  echo "  FAIL the generated gate runs a cluster-admin tool itself:"
  printf '%s\n' "$pgtool_lines" | sed 's/^/    /'
  FAILS=$((FAILS + 1))
else
  echo "  ok   the generated gate provisions nothing: pg-local.sh appears only as a printed label"
fi

fixture_report "db_existence"
