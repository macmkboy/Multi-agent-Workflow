#!/usr/bin/env bash
# =====================================================================================
# bootstrap-tdd.sh - scaffold the harness TDD done-gate onto a repo
# (harness policy: multiagent/AGENTS.md "Definition of done"; body text:
# knowledge/tdd-constitution.md; quality floor: knowledge/code-quality.md gates 1-15).
#
# USAGE
#   bash bootstrap-tdd.sh <repo-path> [--dry-run] [--force]
#                         [--test-db NAME] [--test-user NAME] [-h|--help]
#     <repo-path>   absolute path of the repo to adopt the gate (depth-2 scan)
#     --dry-run     detect + plan + report; write nothing
#     --force       replace existing CONSTITUTION.md / scripts/check.sh / tests/dsn_env.py
#     --test-db     scratch database the generated DSN rule points at. Default: derived
#                   from THIS repo's name (my-repo -> my_repo_test). Flags accept either
#                   "--test-db NAME" or "--test-db=NAME".
#     --test-user   Postgres role for that database. Default: derived repo name.
#     Precedence for both: flag > BOOTSTRAP_TEST_DB / BOOTSTRAP_TEST_USER env > derivation.
#     The generated tests/dsn_env.py keeps its own runtime override (TEST_DSN_DEFAULT),
#     so a repo can retarget its scratch DSN without re-running the scaffolder.
#
# WHAT IT DOES
#   Detects the stack (python/uv, node/ts, mixed; Postgres usage from manifests) and
#   scaffolds, for that stack: CONSTITUTION.md, scripts/check.sh, and - for
#   Python+Postgres repos - tests/dsn_env.py (the proven single-DSN test rule, whose
#   scratch database name belongs to the repo being scaffolded, never to another project).
#   Every phase echoes what it did. Idempotent: a re-run reports "exists, skipping".
#
# WHAT IT DELIBERATELY DOES NOT DO
#   - Never overwrites an existing target without --force (it detects and reports).
#   - Never reads or writes .env or any secret file; never prints credentials.
#   - Runs no git commands of any kind (all git is orchestrator-only).
#   - Installs no dependencies, invents no test command beyond detected scripts.
#   - Never touches files other than the targets above.
#
# Exit codes: 0 success (including all-skips), 1 write/IO failure, 2 usage/detection error.
# =====================================================================================
set -uo pipefail

USAGE="usage: bash bootstrap-tdd.sh <absolute-repo-path> [--dry-run] [--force] [--test-db NAME | --test-db=NAME] [--test-user NAME | --test-user=NAME] [-h|--help]"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage_die() { printf 'ERROR: %s\n%s\n' "$*" "$USAGE" >&2; exit 2; }
log() { printf '%s\n' "$*"; }

# ---- args ---------------------------------------------------------------------------
REPO=""
DRY_RUN=0
FORCE=0
TEST_DB_ARG=""
TEST_USER_ARG=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) log "$USAGE"; exit 0 ;;
    --dry-run) DRY_RUN=1 ;;
    --force) FORCE=1 ;;
    --test-db) [ $# -ge 2 ] || usage_die "--test-db needs a value"; TEST_DB_ARG="$2"; shift ;;
    --test-db=*) TEST_DB_ARG="${1#--test-db=}" ;;
    --test-user) [ $# -ge 2 ] || usage_die "--test-user needs a value"; TEST_USER_ARG="$2"; shift ;;
    --test-user=*) TEST_USER_ARG="${1#--test-user=}" ;;
    -*) usage_die "unknown option: $1" ;;
    *)
      [ -z "$REPO" ] || usage_die "expected exactly one repo path (got: $1)"
      REPO="$1"
      ;;
  esac
  shift
done
[ -n "$REPO" ] || usage_die "missing repo path"
case "$REPO" in /*) ;; *) usage_die "repo path must be absolute: $REPO" ;; esac
case "$REPO" in *[[:space:]]*) die "repo paths containing whitespace are not supported by the generated check.sh layout vars: $REPO" ;; esac
[ -d "$REPO" ] || die "repo path is not a directory: $REPO"

REPO_NAME="$(basename "$REPO")"
TOOLS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CANON="$TOOLS_DIR/../knowledge/tdd-constitution.md"
[ -r "$CANON" ] || die "reusable constitution not readable: $CANON (bootstrap generates CONSTITUTION.md from it; refusing to invent one)"
PGTOOL="$TOOLS_DIR/pg-local.sh"
# A generated repo must not depend on a path that lives outside it (CRITIC-BOOTSTRAP-R4 finding 2,
# gate 7). pg-local.sh belongs to the machine that ran this scaffold, so what lands in a generated
# repo is a labelled hint resolved from that script's own location - the tools/ directory name and the
# script name - never an absolute path. It is printed only: no generated stage reads it, so a repo on a
# host where no such script exists runs the gate exactly the same way.
PGTOOL_REL="$(basename "$TOOLS_DIR")/$(basename "$PGTOOL")"
PGTOOL_HINT="<this-harness>/$PGTOOL_REL"
PGTOOL_HINT_NOTE="label: the scratch-cluster control script of the harness that ran this scaffold. It sits beside bootstrap-tdd.sh on that machine, it is not part of this repo, and this gate never runs it; on another host point this line at that host's own control script, or start Postgres any other way."
DATE="$(date -u +%Y-%m-%d)"

# Scratch test-database identity for the scaffolded DSN rule. The database and role
# belong to THIS repo (derived from its name - a generic tool must not bake in another
# project's database names); a flag beats an environment override, which beats derivation.
# Host and port come from pg-local.sh when present (credential-free loopback endpoint);
# nothing here ever reads a .env.
normalise_ident() { # lowercase, non-alphanumerics collapsed to _, trimmed at both ends
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -e 's/[^a-z0-9]/_/g' -e 's/_\{2,\}/_/g' -e 's/^_//' -e 's/_$//'
}
is_pg_ident() { # Postgres identifier: [a-z_][a-z0-9_]* and at most 63 characters
  case "$1" in [a-z_][a-z0-9_]*) [ "${#1}" -le 63 ] && return 0 ;; esac
  return 1
}
REPO_IDENT="$(normalise_ident "$REPO_NAME")"
TEST_DB="${REPO_IDENT}_test"; TEST_DB_SOURCE="derived from repo name"
TEST_USER="$REPO_IDENT"; TEST_USER_SOURCE="derived from repo name"
if [ -n "${BOOTSTRAP_TEST_DB:-}" ]; then TEST_DB="$BOOTSTRAP_TEST_DB"; TEST_DB_SOURCE="env BOOTSTRAP_TEST_DB"; fi
if [ -n "${BOOTSTRAP_TEST_USER:-}" ]; then TEST_USER="$BOOTSTRAP_TEST_USER"; TEST_USER_SOURCE="env BOOTSTRAP_TEST_USER"; fi
if [ -n "$TEST_DB_ARG" ]; then TEST_DB="$TEST_DB_ARG"; TEST_DB_SOURCE="--test-db flag"; fi
if [ -n "$TEST_USER_ARG" ]; then TEST_USER="$TEST_USER_ARG"; TEST_USER_SOURCE="--test-user flag"; fi
is_pg_ident "$TEST_DB" || usage_die "test database name is not a valid Postgres identifier ($TEST_DB_SOURCE): $TEST_DB - use --test-db with [a-z_][a-z0-9_]*, max 63 chars"
is_pg_ident "$TEST_USER" || usage_die "test role name is not a valid Postgres identifier ($TEST_USER_SOURCE): $TEST_USER - use --test-user with [a-z_][a-z0-9_]*, max 63 chars"

SCRATCH_HOST="127.0.0.1"
SCRATCH_PORT="5433"
if [ -x "$PGTOOL" ]; then
  probed_dsn="$(bash "$PGTOOL" dsn 2>/dev/null | head -n1)"
  if [ -n "$probed_dsn" ]; then
    endpoint="${probed_dsn#*://}"; endpoint="${endpoint##*@}"
    host_part="${endpoint%%:*}"; port_part="${endpoint#*:}"; port_part="${port_part%%/*}"
    [ -n "$host_part" ] && SCRATCH_HOST="$host_part"
    case "$port_part" in ''|*[!0-9]*) ;; *) SCRATCH_PORT="$port_part" ;; esac
  fi
fi
case "$SCRATCH_HOST" in 127.0.0.1|localhost|::1) ;; *) die "pg-local.sh reported a non-loopback scratch host ($SCRATCH_HOST); refusing to bake a remote endpoint into a test gate" ;; esac
SCRATCH_DSN="postgres://${TEST_USER}@${SCRATCH_HOST}:${SCRATCH_PORT}/${TEST_DB}"
SCRATCH_DB="$TEST_DB"

log "bootstrap-tdd: repo=$REPO dry_run=$DRY_RUN force=$FORCE date=$DATE"
log "  scratch identity: database $TEST_DB as role $TEST_USER on $SCRATCH_HOST:$SCRATCH_PORT (db source: $TEST_DB_SOURCE; role source: $TEST_USER_SOURCE)"
log "  note: pg_isready proves only that the server listens - the generated gate probes the database itself and will print test DB: $TEST_DB NOT FOUND on $SCRATCH_HOST:$SCRATCH_PORT plus the provisioning command until $TEST_DB exists (bootstrap-tdd-README.md follow-up 4)"

# ---- phase 1: stack detection ---------------------------------------------------------
log "phase 1: stack detection"
MANIFESTS="$(find "$REPO" -maxdepth 2 \
  \( -name node_modules -o -name .git -o -name .venv -o -name dist -o -name build -o -name __pycache__ \) -prune -o \
  \( -name pyproject.toml -o -name requirements.txt -o -name setup.py -o -name uv.lock \
     -o -name package.json -o -name package-lock.json \) -print 2>/dev/null)"

HAS_PY=0; HAS_JS=0; HAS_UV=0; HAS_PG=0
PY_ROOT=""; PY_PKG="."; PY_DIRS=""
JS_ROOTS=""; PG_EVIDENCE=""; MANIFEST_COUNT=0

PY_RE="psycopg|asyncpg|pg8000|pglite|postgres|node_modules/pg\"|\"pg\":"

if [ -n "$MANIFESTS" ]; then
  while IFS= read -r m; do
    [ -n "$m" ] || continue
    rel="${m#"$REPO"/}"; [ "$rel" = "$m" ] && rel="."
    MANIFEST_COUNT=$((MANIFEST_COUNT + 1))
    base="$(basename "$m")"
    if [ ! -r "$m" ]; then log "  unreadable manifest skipped: $rel"; continue; fi
    case "$base" in
      pyproject.toml|requirements.txt|setup.py)
        HAS_PY=1
        py_dir="$(dirname "$rel")"
        case " $PY_DIRS " in *" $py_dir "*) ;; *) PY_DIRS="$PY_DIRS $py_dir" ;; esac
        ;;
      uv.lock) HAS_UV=1 ;;
      package.json)
        HAS_JS=1
        pkg_dir="$(dirname "$rel")"
        case " $JS_ROOTS " in *" $pkg_dir "*) ;; *) JS_ROOTS="$JS_ROOTS $pkg_dir" ;; esac
        ;;
    esac
    if grep -qE "$PY_RE" "$m" 2>/dev/null; then
      case "$base" in pyproject.toml|requirements.txt|setup.py|uv.lock|package.json|package-lock.json)
        [ -z "$PG_EVIDENCE" ] && PG_EVIDENCE="$rel" || PG_EVIDENCE="$PG_EVIDENCE, $rel"
        HAS_PG=1 ;;
      esac
    fi
  done <<< "$MANIFESTS"
fi
# Pick the Python project root among manifest dirs: the one that is actually a
# test-ready project wins (pytest configured > has requirements.txt > has tests/),
# shallower beats deeper on ties. Deterministic, no guessing.
if [ "$HAS_PY" -eq 1 ]; then
  best_score=-1; best_depth=99
  for d in $PY_DIRS; do
    s=0
    if [ -r "$REPO/$d/pyproject.toml" ] && grep -qF "[tool.pytest.ini_options]" "$REPO/$d/pyproject.toml"; then
      s=$((s + 4))
    fi
    [ -r "$REPO/$d/requirements.txt" ] && s=$((s + 1))
    [ -d "$REPO/$d/tests" ] && s=$((s + 2))
    depth="$(printf '%s' "$d" | tr -cd '/' | wc -c)"
    if [ "$best_score" -lt 0 ] || [ "$s" -gt "$best_score" ] \
       || { [ "$s" -eq "$best_score" ] && [ "$depth" -lt "$best_depth" ]; }; then
      best_score=$s; best_depth=$depth; PY_ROOT="$d"
    fi
  done
fi
PY_ROOT="${PY_ROOT:-}"

if [ "$HAS_PY" -eq 0 ] && [ "$HAS_JS" -eq 0 ]; then
  die "no Python manifest (pyproject.toml/requirements.txt/setup.py) and no package.json within depth 2 of $REPO; refusing to scaffold an unknown stack"
fi

if [ "$HAS_PY" -eq 1 ] && [ "$HAS_JS" -eq 1 ]; then STACK="mixed (python + node/ts)"
elif [ "$HAS_PY" -eq 1 ]; then STACK="python"
else STACK="node/ts"; fi

# Typecheck target inside PY_ROOT: first of src/ app/ api/, else the root itself.
if [ -n "$PY_ROOT" ]; then
  for cand in src app api; do
    if [ -d "$REPO/$PY_ROOT/$cand" ]; then PY_PKG="$cand"; break; fi
  done
fi

HAS_UV_TEXT="no"; [ "$HAS_UV" -eq 1 ] && HAS_UV_TEXT="yes"
TEST_DB_MODE="none"; [ "$HAS_PY" -eq 1 ] && [ "$HAS_PG" -eq 1 ] && TEST_DB_MODE="postgres"
JS_ROOTS_OUT="$(printf '%s' "$JS_ROOTS" | sed 's/^ //')"

log "  manifests found ($MANIFEST_COUNT):"
if [ -n "$MANIFESTS" ]; then
  while IFS= read -r m; do
    [ -n "$m" ] || continue
    rel="${m#"$REPO"/}"; [ "$rel" = "$m" ] && rel="."
    log "    $rel"
  done <<< "$MANIFESTS"
fi
if [ "$HAS_PY" -eq 1 ]; then log "  python: yes (project root: $PY_ROOT; uv-managed: $HAS_UV_TEXT)"; else log "  python: no"; fi
if [ "$HAS_JS" -eq 1 ]; then log "  node/ts: yes (packages: $JS_ROOTS_OUT)"; else log "  node/ts: no"; fi
if [ "$HAS_PG" -eq 1 ]; then log "  postgres: yes (evidence: $PG_EVIDENCE)"; else log "  postgres: no"; fi
log "  stack: $STACK"
log "  .env and secret files are never read or written by this tool"

# ---- phase 1b: command detection (what the generated gate will actually run) --------------
# One detector per question. Each names the signal it used, or states in one reason why nothing was
# found. Nothing here runs a command, installs a dependency or reads a secret: a stage with no signal
# stays a named gap in the generated gate instead of getting an invented command (gate 5).
PY_ROOT_ABS="$REPO"
if [ -n "$PY_ROOT" ] && [ "$PY_ROOT" != "." ]; then PY_ROOT_ABS="$REPO/$PY_ROOT"; fi
PYTEST_WIRED="not-wired"; PYTEST_TARGET=""; PYTEST_REASON=""
DEV_DEPS_STATE="not-wired"; DEV_DEPS_SIGNAL=""; DEV_DEPS_HINT=""; UV_RUN_FLAGS=""
DEV_DEPS_REASON="no [dependency-groups] dev, no dev extra and no requirements-dev.txt"
MYPY_CONFIG=""

pyproject_entry_present() {  # $1=file $2=exact section header $3=key assigned under that section
  local file="$1" section="$2" key="$3"
  [ -r "$file" ] || return 1
  awk -v section="$section" -v key="$key" '
    { line = $0; sub(/^[[:space:]]+/, "", line) }
    line == section { in_section = 1; next }
    line ~ /^\[/ { in_section = 0 }
    in_section {
      name = line; sub(/[[:space:]]*=.*$/, "", name); gsub(/"/, "", name)
      if (name == key) found = 1
    }
    END { exit found ? 0 : 1 }
  ' "$file"
}

pytest_config_of() {  # one arg: python project root. Echoes the config file that configures pytest, else empty.
  local root="$1"
  if [ -r "$root/pyproject.toml" ] && grep -qF "[tool.pytest.ini_options]" "$root/pyproject.toml"; then
    printf 'pyproject.toml [tool.pytest.ini_options]'; return 0
  fi
  if [ -r "$root/setup.cfg" ] && grep -qE '^\[tool:pytest\]' "$root/setup.cfg"; then
    printf 'setup.cfg [tool:pytest]'; return 0
  fi
  if [ -f "$root/pytest.ini" ]; then printf 'pytest.ini'; return 0; fi
  if [ -r "$root/tox.ini" ] && grep -qE '^\[pytest\]' "$root/tox.ini"; then printf 'tox.ini [pytest]'; return 0; fi
  printf ''
}

first_test_file() {  # $1=dir $2=maxdepth. Echoes the first Python test file under dir, empty when there is none.
  [ -d "$1" ] || return 0
  find "$1" -maxdepth "$2" -type f \( -name 'test_*.py' -o -name '*_test.py' \) -print -quit 2>/dev/null
}

detect_pytest() {  # no args, reads PY_ROOT_ABS: sets PYTEST_WIRED, PYTEST_TARGET, PYTEST_REASON
  local cfg testfile
  cfg="$(pytest_config_of "$PY_ROOT_ABS")"
  if [ -n "$cfg" ]; then
    PYTEST_WIRED="wired"; PYTEST_TARGET=""; PYTEST_REASON="pytest config: $cfg"
    return 0
  fi
  if [ -d "$PY_ROOT_ABS/tests" ]; then
    testfile="$(first_test_file "$PY_ROOT_ABS/tests" 3)"
    if [ -n "$testfile" ]; then
      PYTEST_WIRED="wired"; PYTEST_TARGET="tests"
      PYTEST_REASON="tests/ directory holding $(basename "$testfile") (no pytest config)"
      return 0
    fi
  fi
  testfile="$(first_test_file "$PY_ROOT_ABS" 1)"
  if [ -n "$testfile" ]; then
    PYTEST_WIRED="wired"; PYTEST_TARGET=""
    PYTEST_REASON="root test_*.py file: $(basename "$testfile") (no pytest config, no tests/ directory)"
    return 0
  fi
  if [ -f "$PY_ROOT_ABS/conftest.py" ]; then
    PYTEST_WIRED="wired"; PYTEST_TARGET=""
    PYTEST_REASON="conftest.py at the project root (no pytest config, no test file found)"
    return 0
  fi
  PYTEST_REASON="no test layout detected (no pytest config, no tests/ directory with test files, no root test_*.py and no conftest.py in $PY_ROOT)"
}

detect_dev_deps() {  # no args, reads PY_ROOT_ABS: sets DEV_DEPS_STATE, DEV_DEPS_SIGNAL, DEV_DEPS_HINT, UV_RUN_FLAGS
  local py="$PY_ROOT_ABS/pyproject.toml"
  if pyproject_entry_present "$py" "[dependency-groups]" "dev"; then
    DEV_DEPS_STATE="wired"; DEV_DEPS_SIGNAL="[dependency-groups] dev"; DEV_DEPS_HINT="uv run --group dev"
    UV_RUN_FLAGS="--group dev"
    return 0
  fi
  if pyproject_entry_present "$py" "[project.optional-dependencies]" "dev"; then
    DEV_DEPS_STATE="wired"; DEV_DEPS_SIGNAL="project.optional-dependencies dev extra"; DEV_DEPS_HINT="uv run --extra dev"
    UV_RUN_FLAGS="--extra dev"
    return 0
  fi
  if pyproject_entry_present "$py" "[tool.uv]" "dev-dependencies"; then
    DEV_DEPS_STATE="wired"; DEV_DEPS_SIGNAL="[tool.uv] dev-dependencies"
    DEV_DEPS_HINT="uv run reaches the uv dev dependencies by default (no flag needed)"
    return 0
  fi
  if [ -f "$PY_ROOT_ABS/requirements-dev.txt" ]; then
    DEV_DEPS_STATE="hint"; DEV_DEPS_SIGNAL="requirements-dev.txt"
    DEV_DEPS_HINT="pip install -r requirements-dev.txt is the operator step; no uv group exists here"
    return 0
  fi
  if [ -f "$PY_ROOT_ABS/setup.py" ] && grep -qE 'extras_require' "$PY_ROOT_ABS/setup.py" \
     && grep -qE '"dev"' "$PY_ROOT_ABS/setup.py"; then
    DEV_DEPS_STATE="hint"; DEV_DEPS_SIGNAL="setup.py extras_require dev"
    DEV_DEPS_HINT="pip install -e .[dev] is the operator step; no uv group exists here"
    return 0
  fi
}

detect_mypy() {  # no arg: python project root. Echoes the config that turns mypy on, empty when there is none.
  local root="$1"
  if [ -r "$root/pyproject.toml" ] && grep -qF "[tool.mypy]" "$root/pyproject.toml"; then
    printf 'pyproject.toml [tool.mypy]'; return 0
  fi
  if [ -f "$root/mypy.ini" ]; then printf 'mypy.ini'; return 0; fi
  if [ -f "$root/.mypy.ini" ]; then printf '.mypy.ini'; return 0; fi
  if [ -r "$root/setup.cfg" ] && grep -qE '^\[mypy' "$root/setup.cfg"; then printf 'setup.cfg [mypy]'; return 0; fi
  printf ''
}

log "phase 1b: command detection (what the generated gate will run)"
if [ "$HAS_PY" -eq 1 ]; then
  detect_pytest
  detect_dev_deps
  MYPY_CONFIG="$(detect_mypy "$PY_ROOT_ABS")"
  if [ "$PYTEST_WIRED" = "wired" ]; then
    log "  pytest stage: wired - $PYTEST_REASON"
  else
    log "  pytest stage: not wired - $PYTEST_REASON"
  fi
  if [ "$DEV_DEPS_STATE" = "wired" ]; then
    log "  test deps: wired - $DEV_DEPS_SIGNAL ($DEV_DEPS_HINT)"
  elif [ "$DEV_DEPS_STATE" = "hint" ]; then
    log "  test deps: detected by hint - $DEV_DEPS_SIGNAL ($DEV_DEPS_HINT)"
  else
    log "  test deps: not wired - $DEV_DEPS_REASON"
  fi
  if [ -n "$MYPY_CONFIG" ]; then
    log "  mypy stage: wired - $MYPY_CONFIG"
  else
    log "  mypy stage: not wired - no mypy config (no [tool.mypy], mypy.ini, .mypy.ini or setup.cfg [mypy])"
  fi
fi
log "  node test/typecheck stages are decided per package inside the generated gate (package.json scripts,"
log "  jest/vitest config with a repo-local runner, node test files, tsconfig); the rules are in bootstrap-tdd-README.md"
log "  no stage is invented: a missing signal is printed as 'not wired - <reason>' and re-running this"
log "  tool with --force re-detects it"
PYTEST_EFFECTIVE="N/A (no Python project detected in this repo)"
if [ "$HAS_PY" -eq 1 ]; then
  if [ "$PYTEST_WIRED" = "wired" ]; then
    PYTEST_EFFECTIVE="uv run pytest -q -x"
    [ -n "$UV_RUN_FLAGS" ] && PYTEST_EFFECTIVE="uv run $UV_RUN_FLAGS pytest -q -x"
    [ -n "$PYTEST_TARGET" ] && PYTEST_EFFECTIVE="$PYTEST_EFFECTIVE $PYTEST_TARGET"
  else
    PYTEST_EFFECTIVE="not wired - $PYTEST_REASON"
  fi
else
  PYTEST_REASON="no Python project in this repo (python stages are N/A)"
  DEV_DEPS_REASON="no Python project in this repo (python stages are N/A)"
fi

# ---- phase 2: target plan --------------------------------------------------------------
log "phase 2: target plan"
T_CONST="$REPO/CONSTITUTION.md"
T_CHECK="$REPO/scripts/check.sh"
T_DSN=""
if [ "$TEST_DB_MODE" = "postgres" ]; then
  if [ "$PY_ROOT" = "." ]; then T_DSN="$REPO/tests/dsn_env.py"; else T_DSN="$REPO/$PY_ROOT/tests/dsn_env.py"; fi
fi

WRITE_CONST=0; WRITE_CHECK=0; WRITE_DSN=0
plan_target() { # $1=path $2=decision-var-name
  local path="$1"
  if [ -e "$path" ]; then
    if [ "$FORCE" -eq 1 ]; then
      log "  $path: exists --force will replace"
      eval "$2=1"
    else
      log "  $path: exists, skipping (use --force to replace)"
      eval "$2=0"
    fi
  else
    if [ "$DRY_RUN" -eq 1 ]; then log "  $path: absent, dry-run would write"; else log "  $path: absent, will write"; fi
    eval "$2=1"
  fi
}
plan_target "$T_CONST" WRITE_CONST
plan_target "$T_CHECK" WRITE_CHECK
if [ -n "$T_DSN" ]; then plan_target "$T_DSN" WRITE_DSN; else log "  tests/dsn_env.py: N/A (no Python+Postgres stack detected)"; fi

if [ -d "$REPO/scripts" ]; then
  existing_scripts="$(ls "$REPO/scripts" 2>/dev/null | tr '\n' ' ')"
  log "  existing repo scripts left untouched: ${existing_scripts:-none}"
fi
log "  no git commands will be run; orchestrator handles all commits/pushes"

# ---- generators ------------------------------------------------------------------------
fill_common() { # $1=file : substitute detection results into the generated templates
  sed -i \
    -e "s|@DATE@|$DATE|g" \
    -e "s|@STACK@|$STACK|g" \
    -e "s|@PY_ROOT@|$PY_ROOT|g" \
    -e "s|@PY_PKG@|$PY_PKG|g" \
    -e "s|@JS_ROOTS@|$JS_ROOTS_OUT|g" \
    -e "s|@TEST_DB_MODE@|$TEST_DB_MODE|g" \
    -e "s|@PGTOOL@|$PGTOOL_HINT|g" \
    -e "s|@PGTOOLNOTE@|$PGTOOL_HINT_NOTE|g" \
    -e "s|@REPO@|$REPO|g" \
    -e "s|@PYTEST_WIRED@|$PYTEST_WIRED|g" \
    -e "s|@PYTEST_TARGET@|$PYTEST_TARGET|g" \
    -e "s|@PYTEST_REASON@|$PYTEST_REASON|g" \
    -e "s|@PYTEST_EFFECTIVE@|$PYTEST_EFFECTIVE|g" \
    -e "s|@DEV_DEPS_STATE@|$DEV_DEPS_STATE|g" \
    -e "s|@DEV_DEPS_SIGNAL@|$DEV_DEPS_SIGNAL|g" \
    -e "s|@DEV_DEPS_REASON@|$DEV_DEPS_REASON|g" \
    -e "s|@DEV_DEPS_HINT@|$DEV_DEPS_HINT|g" \
    -e "s|@UV_RUN_FLAGS@|$UV_RUN_FLAGS|g" \
    -e "s|@MYPY_CONFIG@|$MYPY_CONFIG|g" \
    "$1"
}

write_constitution() {
  {
    printf '# Project Constitution - TDD Engineering Discipline - %s\n\n' "$REPO_NAME"
    printf '> Adopted %s into %s by multiagent/tools/bootstrap-tdd.sh (detected stack: %s).\n' "$DATE" "$REPO" "$STACK"
    printf '> The body below is copied verbatim from the reusable constitution\n'
    printf '> (multiagent/knowledge/tdd-constitution.md); this header is the per-repo adaptation.\n\n'
    printf '> Authority: Code-Quality Gates 1-15 (multiagent/knowledge/code-quality.md) remain\n'
    printf '> authoritative and non-negotiable for this repo. Where this repo already carries\n'
    printf '> rules of its own (its AGENTS.md, CONTRIBUTING.md, formatter/linter config), those\n'
    printf '> win on style and layout - gate 7 makes the repo'\''s own machine config the style\n'
    printf '> authority. This constitution adds the TDD loop and the single definition of done\n'
    printf '> on top of both; it never overrides the gates.\n\n'
    printf '> Detected stack adaptation:\n'
    if [ "$HAS_PY" -eq 1 ]; then
      printf '> - Python project root: %s (uv-managed: %s; typecheck target: %s)\n' "$PY_ROOT" "$HAS_UV_TEXT" "$PY_PKG"
    else
      printf '> - Python: none detected\n'
    fi
    if [ "$HAS_JS" -eq 1 ]; then
      printf '> - Node/TS packages: %s (gate 15: the generated check.sh runs tsc for these)\n' "$JS_ROOTS_OUT"
    else
      printf '> - Node/TS: none detected\n'
    fi
    if [ "$TEST_DB_MODE" = "postgres" ]; then
      printf '> - Postgres test backend: yes; the single DSN rule lives in %s/tests/dsn_env.py;\n' "$PY_ROOT"
      printf '>   this repo'\''s scratch database: %s as role %s on %s:%s (credential-free; provision it\n' "$TEST_DB" "$TEST_USER" "$SCRATCH_HOST" "$SCRATCH_PORT"
      printf ">   once with the scratch-cluster control script of the harness that ran this scaffold,\n"
      printf ">   %s. That label sits beside bootstrap-tdd.sh on the machine that ran the scaffold; it is\n" "$PGTOOL_HINT"
      printf ">   not part of this repo and this repo has no dependency on it. Another host points that\n"
      printf ">   line at its own control script, or starts Postgres any other way.)\n"
    else
      printf '> - Postgres test backend: no (no Postgres dependency found in the manifests)\n'
    fi
    printf '> Done gate: bash scripts/check.sh (skeleton generated for this stack; wire it to\n'
    printf '> the repo'\''s real test command - see multiagent/tools/bootstrap-tdd-README.md.\n'
    printf '> Weakening the gate to manufacture green is a critic blocker, not a fix.\n\n---\n\n'
    tail -n +2 "$CANON"
  } > "$T_CONST" || die "failed writing $T_CONST"
  log "  wrote: $T_CONST (generated header + reusable constitution body)"
}

write_check_sh() {
  mkdir -p "$REPO/scripts" || die "cannot create $REPO/scripts"
  cat > "$T_CHECK" <<'GENERATED_CHECK'
#!/usr/bin/env bash
# scripts/check.sh - the single machine definition of DONE for this repo.
# Generated @DATE@ by multiagent/tools/bootstrap-tdd.sh (stack: @STACK@).
# Invariants (CONSTITUTION.md; knowledge/tdd-constitution.md):
#   exit 0 = done. NO Docker, no compose, no image build, NO network fetches.
#   When tests need a database, this script names the backend it actually probed.
#   Every stage echoes "<stage>: <exit code>"; status aggregates; nothing is skipped
#   silently (skips print SKIPPED/N/A with a reason). Adjust stages to the repo's
#   real commands - never weaken or delete a stage to force green.
set -uo pipefail   # deliberately NOT -e: run every stage, report all of them

cd "$(dirname "$0")/.."

status=0

# Layout detected at bootstrap time. If the repo moves projects around, update
# these values; do not delete the stages. Paths must contain no whitespace.
PY_ROOT="@PY_ROOT@"          # repo-relative Python project root (empty: no Python project)
PY_PKG="@PY_PKG@"            # mypy/typecheck target inside PY_ROOT
JS_ROOTS="@JS_ROOTS@"        # space-separated repo-relative dirs holding package.json
TEST_DB_MODE="@TEST_DB_MODE@"  # postgres | none
# Commands detected from this repo's own layout (phase 1b of bootstrap-tdd.sh). If the repo moves
# projects around or wires its own runners, edit these values - the stages below read them.
PYTEST_WIRED="@PYTEST_WIRED@"      # wired | not-wired: a not-wired test stage prints its reason and stays red
PYTEST_TARGET="@PYTEST_TARGET@"    # test path inside PY_ROOT (empty: bare pytest in the project root)
PYTEST_REASON="@PYTEST_REASON@"    # the signal that wired the test stage, or why nothing wired it
DEV_DEPS_STATE="@DEV_DEPS_STATE@"  # wired | hint | not-wired
DEV_DEPS_SIGNAL="@DEV_DEPS_SIGNAL@"  # detected dev-dependency source, or the reason none was found
DEV_DEPS_REASON="@DEV_DEPS_REASON@"  # why no dev-dependency source was found (used when state is not-wired)
UV_RUN_FLAGS="@UV_RUN_FLAGS@"      # flags uv run needs to reach this repo's dev dependencies (empty: none)
DEV_DEPS_HINT="@DEV_DEPS_HINT@"    # how the gate reaches them (uv flags, or the operator's install step)
MYPY_CONFIG="@MYPY_CONFIG@"        # config that turns mypy on (empty: no mypy config was found)
# Detected test command: @PYTEST_EFFECTIVE@ - this is what the pytest stage below runs, or why it
# prints a named gap instead of a command. An adapter may replace it with the repo's real command.

stage() {  # run exactly one stage, echo its exit code, aggregate failure into status
  local label="$1"; shift
  echo "== $label =="
  "$@"
  local rc=$?
  echo "$label: $rc"
  if [ "$rc" -ne 0 ]; then status=1; fi
}

try_uv() {  # prefer an installed binary, else run through the repo's uv environment (with its dev-dep flags)
  local bin="$1"; shift
  if command -v "$bin" >/dev/null 2>&1; then
    "$bin" "$@"
  elif [ -n "${UV_RUN_FLAGS:-}" ]; then
    uv run $UV_RUN_FLAGS "$bin" "$@"   # flags come from the detected dev-dependency source, never invented
  else
    uv run "$bin" "$@"
  fi
}

field_status_of() {  # one arg: interpreter output; echoes the status field of its LAST line, empty if there is none
  local status_field rest
  IFS=$'\x1f' read -r status_field rest <<< "$(printf '%s\n' "$1" | tail -n 1)"
  printf '%s' "${status_field:-}"
}

py_test_stage() {  # run the pytest command detected from this repo's layout, or name the detection gap
  if [ "${PYTEST_WIRED:-not-wired}" != "wired" ]; then
    status=1
    echo "pytest: not wired - $PYTEST_REASON"
    echo "pytest: add a tests/ directory (or a pytest config) or wire this stage to the repo's real test command,"
    echo "pytest: then re-run bootstrap-tdd.sh --force to re-detect it. Deleting or emptying this stage is not a fix."
    return 0
  fi
  stage "pytest (${PY_ROOT:-.})" try_uv pytest -q -x ${PYTEST_TARGET}
}

python_db_stages() {  # name the DB backend the tests actually use, then run pytest
  if [ "${TEST_DB_MODE:-none}" != "postgres" ]; then
    echo "test DB: none (no Postgres dependency detected in this repo's manifests)"
    py_test_stage
    return 0
  fi
  if [ ! -f tests/dsn_env.py ]; then
    status=1
    echo "test DB: tests/dsn_env.py missing - re-run bootstrap-tdd.sh or wire an equivalent single DSN rule"
    echo "pytest: SKIPPED (refusing to run DB tests against an unnamed backend)"
    return 0
  fi
  # The one DSN rule (TEST_DATABASE_URL -> ambient DATABASE_URL only if loopback *_test
  # -> scratch default) lives in tests/dsn_env.py and is shared with conftest. This
  # probe asks the module; it never re-parses a URL itself (drift is critic finding F-1).
  export PYTHONPATH="$PWD/tests${PYTHONPATH:+:$PYTHONPATH}"
  # Resolution must not depend on installing anything (CRITIC-BOOTSTRAP-R3 finding 1).
  # Plain `uv run` syncs the project's dependencies first: with an unfetchable wheel the
  # step dies at "Failed to install: psycopg" before the module ever runs, so the
  # advertised NOT FOUND / EXISTS existence probe becomes unreachable exactly when the
  # network is down. uv is therefore asked to run WITHOUT a sync (uv run --no-sync: the
  # project environment as it already is). If uv is absent, or that attempt fails, the
  # same stdlib-only module runs under plain python3 - no driver, no install, no network
  # - and the reason for the fallback is printed. Fail-closed is unchanged: if neither
  # interpreter can name the backend the stage still reports UNRESOLVED with status 1,
  # a refusal is still reported as a refusal, and no path reaches DONE with the database
  # absent, unreachable, or unnamed.
  local dsn_line="" dsn_rc=1 dsn_via="" dsn_fallback="" dsn_skip="no fallback was needed (one interpreter ran the rule)"
  if command -v uv >/dev/null 2>&1; then
    dsn_line=$(uv run --no-sync python -m dsn_env 2>&1)
    dsn_rc=$?
    if [ "$dsn_rc" -eq 0 ] && [ -n "$dsn_line" ]; then
      dsn_via="uv run --no-sync python -m dsn_env"
    elif [ "$(field_status_of "$dsn_line")" = "refused" ]; then
      # The rule RAN under uv and refused its target: tests/dsn_env.py prints a refused field line and
      # exits 2. That verdict is terminal, so the stdlib fallback is skipped on purpose - running the
      # same rule a second time printed the refusal reason twice (CRITIC-BOOTSTRAP-R4 finding 3). uv's
      # exit code and field line are kept untouched, so the refusal below is still reported as a refusal
      # with exit 2 semantics and status=1: fail-closed behaviour is unchanged, only the echo is deduplicated.
      dsn_via="uv run --no-sync python -m dsn_env"
      dsn_skip="stdlib fallback skipped: the rule already ran under uv and its refusal (tests/dsn_env.py exit 2) is terminal, so re-running it would print the same reason twice"
    else
      dsn_fallback="uv run --no-sync exit $dsn_rc: $(printf '%s\n' "$dsn_line" | head -n 1)"
      dsn_line=""
      dsn_rc=1
    fi
  fi
  if [ -z "$dsn_line" ]; then
    if command -v python3 >/dev/null 2>&1; then
      dsn_line=$(python3 tests/dsn_env.py 2>&1)
      dsn_rc=$?
      dsn_via="python3 tests/dsn_env.py (stdlib only: no driver, no install, no network)"
    else
      status=1
      echo "test DB: UNRESOLVED (uv could not resolve it${dsn_fallback:+: $dsn_fallback} and python3 is not installed): the DSN rule never ran"
      echo "pytest: SKIPPED (the test backend could not be named)"
      return 0
    fi
  fi
  # The module prints exactly one field line; uv progress noise would precede it, so the
  # fields are parsed from the last line, never from the first. Parsing happens before the verdict
  # is echoed, so that a refusal is stated exactly once (CRITIC-BOOTSTRAP-R4 finding 3).
  dsn_line=$(printf '%s\n' "$dsn_line" | tail -n 1)
  # Fields use the 0x1f unit separator, not whitespace: bash collapses whitespace IFS
  # runs, so an empty socket-dir or note field would shift every column that follows
  # (the 0x1f lesson). Keep IFS=$'\x1f' here.
  local dsn_status host port db user socket_dir note
  IFS=$'\x1f' read -r dsn_status host port db user socket_dir note <<< "$dsn_line"
  if [ "${dsn_status:-}" = "refused" ]; then  # the module's own verdict field, printed exactly once
    status=1
    echo "test DB: DSN RULE REFUSED (tests/dsn_env.py exit $dsn_rc via $dsn_via): ${note:-$dsn_line}"
    echo "test DB: $dsn_skip"
    echo "pytest: SKIPPED (the DSN rule refused before any test could run)"
    return 0
  fi
  if [ -n "$dsn_fallback" ]; then
    echo "test DB: DSN resolved by $dsn_via | fallback because $dsn_fallback"
  else
    echo "test DB: DSN resolved by $dsn_via"
  fi
  if [ "$dsn_rc" -ne 0 ] || [ "${dsn_status:-}" != "ok" ]; then
    status=1  # a broken toolchain is reported as unresolved, never dressed up as a refusal
    echo "test DB: UNRESOLVED (tests/dsn_env.py exit $dsn_rc printed no field line): $dsn_line"
    echo "pytest: SKIPPED (the test backend could not be named)"
    return 0
  fi
  if [ -n "${note:-}" ]; then echo "test DB: $note"; fi
  local endpoint="${socket_dir:-${host:-unknown}}"
  local probe_args=()
  [ -n "${socket_dir:-}" ] && probe_args+=(-h "$socket_dir")
  [ -n "${host:-}" ] && probe_args+=(-h "$host")
  [ -n "${port:-}" ] && probe_args+=(-p "$port")
  [ -n "${db:-}" ] && probe_args+=(-d "$db")
  [ -n "${user:-}" ] && probe_args+=(-U "$user")
  # Step 1 - liveness: pg_isready only answers "is the server accepting connections".
  if ! command -v pg_isready >/dev/null 2>&1; then
    status=1
    echo "test DB: pg_isready not installed (expected /usr/bin/pg_isready); cannot probe $endpoint:${port:-5433}"
  else
    local probe_out probe_rc reason
    probe_out="$(pg_isready "${probe_args[@]}" -t 10 2>&1)"; probe_rc=$?
    if [ "$probe_rc" -eq 2 ]; then  # one retry: a freshly (re)started cluster can still be forking its first backend
      sleep 2
      probe_out="$(pg_isready "${probe_args[@]}" -t 10 2>&1)"; probe_rc=$?
    fi
    case "$probe_rc" in
      0) reason="accepting connections" ;;
      1) reason="rejecting connections" ;;
      2) reason="no response" ;;
      *) reason="unknown status" ;;
    esac
    echo "test DB: server $endpoint:${port:-5433} $reason (pg_isready rc=$probe_rc; listening is not the same as existing)"
    if [ "$probe_rc" -ne 0 ]; then
      status=1
      echo "test DB: Postgres UNREACHABLE $endpoint:${port:-5433} database ${db:-?} ($probe_out)"
      echo "start a scratch cluster as a persistent background task, then re-run this gate:"
      echo "  bash @PGTOOL@ run   # @PGTOOLNOTE@"
      echo "pytest: SKIPPED (no server is answering on $endpoint:${port:-5433})"
      return 0
    fi
  fi
  # Step 2 - existence: a listening server is not a database. pg_isready reports
  # "accepting connections" even when the database named by -d does not exist, so the
  # gate now probes the resolved database itself (CRITIC-BOOTSTRAP-R2 finding 1).
  if [ -z "${db:-}" ] || [ -z "${user:-}" ]; then
    status=1
    echo "test DB: NOT DONE: the resolved DSN names no database or role to probe ($endpoint:${port:-5433})"
    echo "pytest: SKIPPED (the test backend could not be named)"
    return 0
  fi
  if ! command -v psql >/dev/null 2>&1; then
    status=1
    echo "test DB: NOT DONE: no psql client on PATH, so the gate cannot prove database $db exists; install postgresql-client or wire the stage to your own existence probe (a hermetic gate will not fetch one)"
    echo "pytest: SKIPPED (database existence unproven)"
    return 0
  fi
  local exists_out exists_rc
  exists_out="$(psql "${probe_args[@]}" -qAt -c 'select 1' 2>&1)"; exists_rc=$?
  if [ "$exists_rc" -eq 0 ]; then
    echo "test DB: $db EXISTS on $endpoint:${port:-5433} as role $user (psql select 1 -> $exists_out)"
    py_test_stage
    return 0
  fi
  status=1
  if printf '%s' "$exists_out" | grep -qi 'does not exist'; then
    if printf '%s' "$exists_out" | grep -qi 'role'; then
      echo "test DB: $db NOT FOUND on $endpoint:${port:-5433} (role $user does not exist on the scratch cluster)"
    else
      echo "test DB: $db NOT FOUND on $endpoint:${port:-5433}"
    fi
  else
    echo "test DB: $db NOT REACHABLE on $endpoint:${port:-5433} (psql rc=$exists_rc)"
  fi
  printf '%s\n' "$exists_out" | head -n 3 | sed 's/^/  psql: /'
  local admin_conn="-h ${host:-127.0.0.1} -p ${port:-5433}"
  [ -n "${socket_dir:-}" ] && admin_conn="-h ${socket_dir}"
  echo "  provision it once, on the scratch cluster only (never a production one):"
  echo "    psql ${admin_conn} -U ${BOOTSTRAP_PG_ADMIN_ROLE:-pgtest} -d postgres -c 'CREATE ROLE $user LOGIN;' -c 'CREATE DATABASE $db OWNER $user;'"
  echo "  (${BOOTSTRAP_PG_ADMIN_ROLE:-pgtest} is the NAME of this cluster's local admin role: a role name, never a credential - the command above carries no password and no DSN. If this cluster's local admin role has a different name, set BOOTSTRAP_PG_ADMIN_ROLE=<that role name> and re-run; the gate neither stores nor asks for a secret.)"
  echo "pytest: SKIPPED (its scratch database $db does not exist; provisioning it is the fix, weakening this stage is not)"
}

dev_deps_report() {  # name where this repo's gate tools are declared; the gate never installs them itself
  case "${DEV_DEPS_STATE:-not-wired}" in
    wired) echo "test deps: $DEV_DEPS_SIGNAL ($DEV_DEPS_HINT)" ;;
    hint) echo "test deps: $DEV_DEPS_SIGNAL - $DEV_DEPS_HINT; this gate runs what is installed and fetches nothing" ;;
    *) echo "test deps: not wired - $DEV_DEPS_REASON" ;;
  esac
}

python_stages() {  # lint + format-check + typecheck (where configured) + tests
  if [ -z "${PY_ROOT:-}" ]; then
    echo "python stages: N/A (no pyproject.toml / requirements.txt detected)"
    return 0
  fi
  local prev="$PWD"
  if ! cd "$PY_ROOT"; then
    status=1
    echo "python stages: FAILED to enter $PY_ROOT"
    return 0
  fi
  dev_deps_report
  stage "ruff check ($PY_ROOT)" try_uv ruff check .
  stage "ruff format --check ($PY_ROOT)" try_uv ruff format --check .
  if [ -n "${MYPY_CONFIG:-}" ] || [ -f mypy.ini ] || [ -f .mypy.ini ] \
     || grep -qF "[tool.mypy]" pyproject.toml 2>/dev/null || grep -qE '^\[mypy' setup.cfg 2>/dev/null; then
    stage "mypy ($PY_ROOT/${PY_PKG:-.})" try_uv mypy "${PY_PKG:-.}"
  else
    echo "mypy ($PY_ROOT): not wired - no mypy config (no [tool.mypy], mypy.ini, .mypy.ini or setup.cfg [mypy]; configure one and this stage turns on)"
  fi
  python_db_stages
  cd "$prev"
}

node_stages() {  # lint + format-check + tsc (gate 15) + node tests, per detected package
  if [ -z "${JS_ROOTS:-}" ]; then
    echo "node stages: N/A (no package.json detected)"
    return 0
  fi
  local root prev="$PWD"
  for root in $JS_ROOTS; do  # bootstrap refuses repo paths containing whitespace, so word splitting here is safe by construction
    if ! cd "$root"; then
      status=1
      echo "node package $root: FAILED to enter directory"
      continue
    fi
    if [ ! -f package.json ]; then
      status=1
      echo "node package $root: package.json missing at scaffold time; stage failed"
      cd "$prev"
      continue
    fi
    echo "-- node package: $root --"
    if grep -q '"lint":' package.json; then
      stage "eslint ($root)" npm run lint
    else
      echo "eslint ($root): SKIPPED (no lint script in package.json)"
    fi
    if grep -q '"format:check":' package.json; then
      stage "prettier --check ($root)" npm run format:check
    else
      echo "prettier ($root): SKIPPED (no format:check script)"
    fi
    typecheck_script=""
    for candidate in typecheck type-check ts-check check:types; do
      if grep -q "\"$candidate\":" package.json; then typecheck_script="$candidate"; break; fi
    done
    if [ -n "$typecheck_script" ]; then
      stage "tsc typecheck ($root; gate 15; npm run $typecheck_script)" npm run "$typecheck_script"
    elif [ -f tsconfig.json ]; then
      # Gate 15 (compiler) x gate 6 (no network): use the repo-local compiler only.
      # `npx tsc` silently downloads typescript from the registry when it is not installed,
      # which turns a hermetic done-gate into a network-dependent one (CRITIC-BOOTSTRAP-R2).
      if [ -x node_modules/.bin/tsc ]; then
        if grep -q '"references":' tsconfig.json; then
          # Gate 15 with project references: every affected project is compiled, not just the root.
          stage "tsc -b ($root; gate 15, repo-local compiler)" node_modules/.bin/tsc -b --force
        else
          stage "tsc --noEmit ($root; gate 15, repo-local compiler)" node_modules/.bin/tsc --project tsconfig.json --noEmit --pretty false
        fi
      else
        status=1
        echo "tsc ($root): NOT DONE: no repo-local TypeScript compiler (node_modules/.bin/tsc missing) and no typecheck script wired - install typescript in this package; the gate will not fetch a compiler through npx"
      fi
    else
      echo "tsc ($root): not wired - no typecheck script and no tsconfig.json (no typecheck, type-check, ts-check or check:types script; nothing in this package is TypeScript, and the gate will not assume a global tsc)"
    fi
    if grep -q '"test":' package.json; then
      stage "node tests ($root)" npm run test
    elif [ -f vitest.config.ts ] || [ -f vitest.config.js ] || [ -f vitest.config.mjs ] || [ -f vitest.config.cjs ] || grep -q '"vitest":' package.json; then
      # A runner config or a declared runner is a test signal: use what the package installed, never a fetched one.
      if [ -x node_modules/.bin/vitest ]; then
        stage "vitest run ($root)" node_modules/.bin/vitest run
      else
        status=1
        echo "node tests ($root): NOT DONE: vitest is named by this package (vitest.config.* or a vitest dependency) but no repo-local vitest runner (node_modules/.bin/vitest) is installed - install vitest in this package; the gate will not fetch a runner through npx"
      fi
    elif [ -f jest.config.js ] || [ -f jest.config.ts ] || [ -f jest.config.mjs ] || [ -f jest.config.cjs ] || grep -q '"jest":' package.json; then
      if [ -x node_modules/.bin/jest ]; then
        stage "jest ($root)" node_modules/.bin/jest --ci
      else
        status=1
        echo "node tests ($root): NOT DONE: jest is named by this package (jest.config.* or a jest dependency) but no repo-local jest runner (node_modules/.bin/jest) is installed - install jest in this package; the gate will not fetch a runner through npx"
      fi
    elif [ -n "$(find . -maxdepth 2 -type f \( -name '*.test.js' -o -name '*.test.mjs' -o -name '*.test.ts' -o -name 'test_*.js' \) -print -quit 2>/dev/null)" ]; then
      # Test files exist but nothing names a runner: node's own test runner needs no install and no network.
      stage "node --test ($root)" node --test
    else
      # Fail closed, like the python path treats "no tests collected" as red: a detected
      # node/TS package that runs no tests cannot certify itself as done (CRITIC-BOOTSTRAP-R2).
      status=1
      echo "node test ($root): not wired - no test script or jest/vitest config found"
      echo "NOT DONE: no test script wired in $root/package.json and no test file to run - a detected node package must run its own tests (add a test script; the gate will not call an untested package done)"
    fi
    cd "$prev"
  done
}

python_stages
node_stages

if [ "$status" -eq 0 ]; then
  echo "DONE: check.sh exit 0"
else
  echo "NOT DONE: check.sh exit 1 - see failures above"
fi
exit "$status"
GENERATED_CHECK
  fill_common "$T_CHECK" || die "placeholder fill failed on $T_CHECK"
  chmod 0755 "$T_CHECK" || die "chmod failed on $T_CHECK"
  bash -n "$T_CHECK" || die "generated $T_CHECK is not parseable bash"
  log "  wrote: $T_CHECK (stages: ${TEST_DB_MODE} test-DB mode; python=$([ "$HAS_PY" -eq 1 ] && printf yes || printf no); node=${JS_ROOTS_OUT:-none})"
}

write_dsn_env() {
  mkdir -p "$(dirname "$T_DSN")" || die "cannot create $(dirname "$T_DSN")"
  cat > "$T_DSN" <<'GENERATED_DSN'
"""The one DSN rule for this repo's test gate (scaffolded by bootstrap-tdd.sh).

Shape copied from the proven rule established in the 20261130 TDD adoption pilot,
written after critic findings F-1 and F-2: the bash probe must NOT re-parse URLs on its own
(then suite and gate drift), and "production" is defined structurally as
"not loopback and not a unix socket", not as a vendor hostname match.

Precedence (highest first):
  1. TEST_DATABASE_URL  explicit scratch DSN. Refused outright unless the host is
                        loopback or a unix socket.
  2. DATABASE_URL       accepted only when it is already loopback AND names a
                        *_test database; anything else is ignored with a note. The
                        ambient environment may never retarget the test gate.
  3. TEST_DSN_DEFAULT   this repo's scratch DSN. The database name and role are
                        derived from the repo at scaffold time (overridden by
                        --test-db / --test-user or BOOTSTRAP_TEST_DB /
                        BOOTSTRAP_TEST_USER) and retargetable at run time through
                        the TEST_DSN_DEFAULT environment variable.

Wire tests/conftest.py to call resolve_test_dsn(); scripts/check.sh asks this
module for the probe target. One module, one precedence, both callers.

Run as a module to get the resolved probe target as one line of UNIT SEPARATOR
(0x1f) fields: status, host, port, database, user, socket directory, note.
That delimiter is not bash whitespace, so empty fields stay fields instead of
shifting the columns that follow. Credentials are never printed: refused targets
are rendered through PgTarget.redacted().
"""

from __future__ import annotations

import os
from collections.abc import Mapping
from dataclasses import dataclass
from urllib.parse import parse_qs, urlparse

TEST_DSN_DEFAULT = os.environ.get(
    "TEST_DSN_DEFAULT", "@SCRATCH_DSN@"
)
SCRATCH_PORT = @SCRATCH_PORT@  # the workspace scratch cluster, not the default 5432
SCRATCH_DATABASE = "@SCRATCH_DB@"
LOOPBACK_HOSTS = frozenset({"127.0.0.1", "localhost", "::1"})
TEST_DATABASE_SUFFIX = "_test"
FIELD_SEPARATOR = "\x1f"  # not bash IFS whitespace: empty fields are not collapsed
# A unix-socket DSN names its directory (postgres:///db?host=/var/run/postgresql);
# this fallback is the Debian/Postgres default, and nothing here ever creates a file.
DEFAULT_UNIX_SOCKET_DIRS = ("/var/run/postgresql",)


class ProductionDatabaseError(RuntimeError):
    """The configured DSN points at a database a test run is not allowed to touch."""


@dataclass(frozen=True)
class PgTarget:
    """Where a DSN asks Postgres to connect."""

    scheme: str
    host: str
    port: int
    database: str
    user: str
    socket_dir: str

    @property
    def is_unix_socket(self) -> bool:
        """True when the DSN names a socket directory or carries no host at all."""
        return bool(self.socket_dir) or not self.host

    @property
    def is_allowed_host(self) -> bool:
        """Loopback or unix socket: the only hosts this suite may connect to."""
        return self.is_unix_socket or self.host in LOOPBACK_HOSTS

    def describe(self) -> str:
        """Human form used in every failure message so the two callers match."""
        if self.is_unix_socket:
            directory = self.socket_dir or "default socket directory"
            return f"unix socket {directory} port {self.port}"
        return f"{self.host}:{self.port}"

    def redacted(self) -> str:
        """The DSN with any password removed - safe to print into a gate log."""
        userinfo = f"{self.user}@" if self.user else ""
        endpoint = self.socket_dir or self.host
        return f"{self.scheme}://{userinfo}{endpoint}:{self.port}/{self.database}"


def parse_pg_target(dsn: str) -> PgTarget:
    """Split a Postgres DSN into scheme, host, port, database, user, socket directory."""
    parsed = urlparse(dsn)
    socket_dir = (parse_qs(parsed.query).get("host") or [""])[0]
    return PgTarget(
        scheme=parsed.scheme or "postgres",
        host=parsed.hostname or "",
        port=parsed.port or SCRATCH_PORT,
        database=(parsed.path or "").lstrip("/") or SCRATCH_DATABASE,
        user=parsed.username or "",
        socket_dir=socket_dir,
    )


def _is_scratch_database(database: str) -> bool:
    """The *_test naming rule that applies to the ambient DATABASE_URL."""
    return database == SCRATCH_DATABASE or database.endswith(TEST_DATABASE_SUFFIX)


def _ambient_is_unusable(ambient: str) -> bool:
    """An ambient DATABASE_URL is usable only if it is already a loopback *_test DB."""
    if not ambient:
        return False
    target = parse_pg_target(ambient)
    return not (target.is_allowed_host and _is_scratch_database(target.database))


def _production_refusal(target: PgTarget) -> ProductionDatabaseError:
    """The one wording every caller shows when a DSN is refused as production.

    The target is printed redacted: a refused DSN may carry a live password and
    this message ends up in gate logs.
    """
    return ProductionDatabaseError(
        "refusing production database: TEST_DATABASE_URL points at "
        f"{target.describe()} ({target.redacted()}). Tests only ever run against "
        "loopback Postgres (127.0.0.1, localhost, ::1) or a unix socket. Point "
        "TEST_DATABASE_URL at this repo's own scratch database "
        f"{SCRATCH_DATABASE} via {TEST_DSN_DEFAULT} - never a database belonging to "
        "another project; see knowledge/local-postgres.md."
    )


def resolve_test_dsn(env: Mapping[str, str] | None = None) -> tuple[str, str]:
    """Return (dsn, note): the DSN the suite may use, and why another one was not.

    note is non-empty only when an ambient DATABASE_URL was rejected. Raises
    ProductionDatabaseError for an explicit non-loopback TEST_DATABASE_URL.
    """
    environ = os.environ if env is None else env
    explicit = environ.get("TEST_DATABASE_URL", "").strip()
    if explicit:
        target = parse_pg_target(explicit)
        if not target.is_allowed_host:
            raise _production_refusal(target)
        return explicit, ""

    ambient = environ.get("DATABASE_URL", "").strip()
    if ambient and not _ambient_is_unusable(ambient):
        return ambient, ""
    if ambient:
        note = (
            f"ambient DATABASE_URL rejected (host not loopback or database not "
            f"*{TEST_DATABASE_SUFFIX}); using the scratch default {TEST_DSN_DEFAULT}"
        )
        return TEST_DSN_DEFAULT, note
    return TEST_DSN_DEFAULT, ""


def probe_fields() -> list[str]:
    """Fields for scripts/check.sh: status, host, port, db, user, socket dir, note."""
    dsn, note = resolve_test_dsn()
    target = parse_pg_target(dsn)
    return [
        "ok",
        target.host,
        str(target.port),
        target.database,
        target.user,
        target.socket_dir,
        note,
    ]


if __name__ == "__main__":
    try:
        resolved = probe_fields()
    except ProductionDatabaseError as error:
        print(FIELD_SEPARATOR.join(["refused", "", "", "", "", "", str(error)]))
        raise SystemExit(2) from error
    print(FIELD_SEPARATOR.join(resolved))
GENERATED_DSN
  sed -i \
    -e "s|@SCRATCH_DSN@|$SCRATCH_DSN|g" \
    -e "s|@SCRATCH_PORT@|$SCRATCH_PORT|g" \
    -e "s|@SCRATCH_DB@|$SCRATCH_DB|g" \
    "$T_DSN" || die "placeholder fill failed on $T_DSN"
  python3 -c "import ast, sys; ast.parse(open(sys.argv[1]).read())" "$T_DSN" \
    || die "generated $T_DSN is not valid Python"
  log "  wrote: $T_DSN (single DSN precedence; loopback/unix-socket only; non-loopback refused as production; credentials redacted)"
}

# ---- phase 3: writes -------------------------------------------------------------------
log "phase 3: writes"
WRITTEN=0; SKIPPED=0
if [ "$DRY_RUN" -eq 1 ]; then
  log "  dry-run: nothing written"
else
  if [ "$WRITE_CONST" -eq 1 ]; then write_constitution; WRITTEN=$((WRITTEN + 1)); fi
  if [ "$WRITE_CHECK" -eq 1 ]; then write_check_sh; WRITTEN=$((WRITTEN + 1)); fi
  if [ -n "$T_DSN" ] && [ "$WRITE_DSN" -eq 1 ]; then write_dsn_env; WRITTEN=$((WRITTEN + 1)); fi
  if [ "$WRITTEN" -eq 0 ]; then log "  nothing to write (all targets already exist)"; fi
fi

if [ "$WRITE_CONST" -eq 0 ] && [ -e "$T_CONST" ]; then SKIPPED=$((SKIPPED + 1)); fi
if [ "$WRITE_CHECK" -eq 0 ] && [ -e "$T_CHECK" ]; then SKIPPED=$((SKIPPED + 1)); fi
if [ -n "$T_DSN" ] && [ "$WRITE_DSN" -eq 0 ] && [ -e "$T_DSN" ]; then SKIPPED=$((SKIPPED + 1)); fi

log "summary: stack=$STACK written=$WRITTEN skipped=$SKIPPED dry_run=$DRY_RUN"
exit 0
