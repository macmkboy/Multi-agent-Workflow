#!/usr/bin/env bash
# Fixture 6 - auto-wiring (W2-BOOTSTRAP-AUTOWIRE): the generated gate carries the target repo's REAL
# test/type commands where a signal exists, and prints a named "not wired - <reason>" where it does not.
# Nothing is installed or fetched: the mypy stage is exercised through a PATH stand-in, exactly as the ts
# fixture exercises a repo-local compiler. Every throwaway lives in this fixture's own scratch dir and is
# removed on exit.
set -uo pipefail
TOOLS="$(cd "$(dirname "$0")/.." && pwd)"
source "$TOOLS/fixtures/fixture_lib.sh"
BOOT="$TOOLS/bootstrap-tdd.sh"
scratch_make autowire || exit 1  # this fixture owns this directory and removes all of it on exit
trap scratch_remove EXIT
poison_env

# The fail-closed wordings the generator must emit (one definition, reused by every scenario here).
PYTEST_GAP="pytest: not wired - no test layout detected"
DEVDEP_GAP="test deps: not wired - no [dependency-groups] dev, no dev extra and no requirements-dev.txt"
MYPY_GAP="not wired - no mypy config"

mypy_stub() {  # no args. A fixture-local bin dir holding a mypy stand-in that only records its arguments.
  mkdir -p "$TMP/bin"
  cat > "$TMP/bin/mypy" <<'STUB'
#!/usr/bin/env bash
# Fixture stand-in for an installed mypy: records its arguments, exits 0. Nothing is installed or fetched.
printf '%s\n' "$@" > "${MYPY_STUB_LOG:?fixture must set MYPY_STUB_LOG}"
exit 0
STUB
  chmod +x "$TMP/bin/mypy"
}

show_gate() {  # one arg: captured gate output file. Prints it indented so a run is readable.
  sed 's/^/    /' "$1"
}

run_gate() {  # one arg: repo dir. Runs its generated gate with the fixture bin dir first on PATH.
  ( cd "$1" && PATH="$TMP/bin:$PATH" MYPY_STUB_LOG="$TMP/mypy-args.txt" bash scripts/check.sh )
}

mypy_stub

# ---- scenario A: every Python signal present -> pytest, dev-deps and mypy all wired ------------------
A="$TMP/py_wired"
mkdir -p "$A/tests"
cat > "$A/pyproject.toml" <<'MANIFEST'
[project]
name = "autowire-demo"
version = "0.1.0"
requires-python = ">=3.12"
dependencies = []

[dependency-groups]
dev = ["pytest>=8", "ruff>=0.6", "mypy>=1.11"]

[tool.pytest.ini_options]
testpaths = ["tests"]

[tool.mypy]
strict = true
MANIFEST
cat > "$A/tests/test_units.py" <<'PYTEST'
"""The wired pytest stage must collect and run a real test."""


def double(value: int) -> int:
    return value * 2


def test_double() -> None:
    assert double(2) == 4
PYTEST
bash "$BOOT" "$A" > "$TMP/a.scaffold" 2>&1; rc=$?
expect_rc "A scaffold of the fully-signalled python repo succeeds" 0 "$rc"
expect_line "A the scaffold report wires pytest from the tests directory" "pytest stage: wired" "$TMP/a.scaffold"
expect_line "A the scaffold report names the pytest config signal" "pyproject.toml [tool.pytest.ini_options]" "$TMP/a.scaffold"
expect_line "A the scaffold report wires the uv dev dependency group" "[dependency-groups] dev" "$TMP/a.scaffold"
expect_line "A the generated gate carries the uv dev-group flags" 'UV_RUN_FLAGS="--group dev"' "$A/scripts/check.sh"
expect_line "A the generated gate names the wired command" "uv run --group dev pytest" "$A/scripts/check.sh"
expect_line "A a repo whose pytest config sets testpaths runs bare pytest" 'PYTEST_TARGET=""' "$A/scripts/check.sh"
run_gate "$A" > "$TMP/a.out" 2>&1; rc=$?
show_gate "$TMP/a.out"
expect_rc "A the wired repo gate exits 0" 0 "$rc"
expect_line "A the mypy stage is ON because [tool.mypy] is configured" "mypy (./.): 0" "$TMP/a.out"
expect_line "A the mypy stage was called on the package directory" "." "$TMP/mypy-args.txt"
expect_line "A the pytest stage ran and passed" "pytest (.): 0" "$TMP/a.out"
reject_line "A a configured mypy is never reported as a gap" "$MYPY_GAP" "$TMP/a.out"
expect_line "A it prints the DONE verdict" "DONE: check.sh exit 0" "$TMP/a.out"

# ---- scenario A2: tests/ directory without a pytest config -> pytest pointed at that directory ---------
A2="$TMP/py_tests_dir"
mkdir -p "$A2/tests"
cat > "$A2/pyproject.toml" <<'MANIFEST'
[project]
name = "autowire-tests-dir"
version = "0.1.0"
requires-python = ">=3.12"
dependencies = []
MANIFEST
cat > "$A2/tests/test_units.py" <<'PYTEST'
"""A tests/ directory is a layout signal even with no pytest config."""


def quadruple(value: int) -> int:
    return value * 4


def test_quadruple() -> None:
    assert quadruple(2) == 8
PYTEST
bash "$BOOT" "$A2" > "$TMP/a2.scaffold" 2>&1; rc=$?
expect_rc "A2 scaffold of the tests-directory repo succeeds" 0 "$rc"
expect_line "A2 the scaffold report names the tests directory signal" "tests/ directory holding test_units.py" "$TMP/a2.scaffold"
expect_line "A2 the generated gate points pytest at that directory" 'PYTEST_TARGET="tests"' "$A2/scripts/check.sh"
run_gate "$A2" > "$TMP/a2.out" 2>&1; rc=$?
show_gate "$TMP/a2.out"
expect_rc "A2 the tests-directory gate exits 0" 0 "$rc"
expect_line "A2 the pytest stage ran and passed" "pytest (.): 0" "$TMP/a2.out"

# ---- scenario B: root test files, no mypy config -> tests wired, mypy a named gap, gate still green ---
B="$TMP/py_root_tests"
mkdir -p "$B"
cat > "$B/pyproject.toml" <<'MANIFEST'
[project]
name = "autowire-root-tests"
version = "0.1.0"
requires-python = ">=3.12"
dependencies = []
MANIFEST
cat > "$B/test_units.py" <<'PYTEST'
"""A test file in the project root is a test layout signal on its own."""


def triple(value: int) -> int:
    return value * 3


def test_triple() -> None:
    assert triple(2) == 6
PYTEST
bash "$BOOT" "$B" > "$TMP/b.scaffold" 2>&1; rc=$?
expect_rc "B scaffold of the root-test-file repo succeeds" 0 "$rc"
expect_line "B the scaffold report wires pytest from a root test file" "root test_*.py" "$TMP/b.scaffold"
expect_line "B the scaffold report says no pytest config was found" "no pytest config" "$TMP/b.scaffold"
run_gate "$B" > "$TMP/b.out" 2>&1; rc=$?
show_gate "$TMP/b.out"
expect_rc "B a not-wired mypy stage does not make the gate red" 0 "$rc"
expect_line "B mypy names its gap" "mypy (.): $MYPY_GAP" "$TMP/b.out"
expect_line "B the pytest stage still ran and passed" "pytest (.): 0" "$TMP/b.out"
expect_line "B it prints the DONE verdict" "DONE: check.sh exit 0" "$TMP/b.out"

# ---- scenario C: manifest only, no test layout, no dev-deps -> honest gaps, never a fake pass ---------
C="$TMP/py_bare"
mkdir -p "$C"
cat > "$C/pyproject.toml" <<'MANIFEST'
[project]
name = "autowire-bare"
version = "0.1.0"
requires-python = ">=3.12"
dependencies = []
MANIFEST
bash "$BOOT" "$C" > "$TMP/c.scaffold" 2>&1; rc=$?
expect_rc "C scaffold of the manifest-only repo succeeds" 0 "$rc"
expect_line "C the scaffold report names the pytest gap" "pytest stage: not wired - no test layout detected" "$TMP/c.scaffold"
expect_line "C the scaffold report names the dev-deps gap" "test deps: not wired" "$TMP/c.scaffold"
expect_line "C the generated gate keeps the gap as a printed reason" 'PYTEST_WIRED="not-wired"' "$C/scripts/check.sh"
run_gate "$C" > "$TMP/c.out" 2>&1; rc=$?
show_gate "$TMP/c.out"
expect_line "C the gate prints the pytest gap line" "$PYTEST_GAP" "$TMP/c.out"
expect_line "C the gate prints the dev-deps gap line" "$DEVDEP_GAP" "$TMP/c.out"
expect_line "C the pytest gap says what to do about it" "re-run bootstrap-tdd.sh" "$TMP/c.out"
expect_rc "C an unwired test stage stays a named red, never a silent skip" 1 "$rc"
expect_line "C it prints the NOT DONE verdict" "NOT DONE: check.sh exit 1" "$TMP/c.out"
reject_line "C an unwired test stage is never dressed up as done" "DONE: check.sh exit 0" "$TMP/c.out"

# ---- scenario D: the dev-dependency ladder, proven from the generated gate text ----------------------
D1="$TMP/py_extra"
mkdir -p "$D1/tests"
cat > "$D1/pyproject.toml" <<'MANIFEST'
[project]
name = "autowire-extra"
version = "0.1.0"
requires-python = ">=3.12"
dependencies = []

[project.optional-dependencies]
dev = ["pytest>=8", "ruff>=0.6"]
MANIFEST
cat > "$D1/tests/test_units.py" <<'PYTEST'
"""The dev extra is this project's dependency source."""


def test_extra() -> None:
    assert True
PYTEST
bash "$BOOT" "$D1" > "$TMP/d1.scaffold" 2>&1; rc=$?
expect_rc "D1 scaffold of the dev-extra repo succeeds" 0 "$rc"
expect_line "D1 the generated gate selects the named uv extra" 'UV_RUN_FLAGS="--extra dev"' "$D1/scripts/check.sh"
expect_line "D1 the scaffold report names the extra as the source" "optional-dependencies dev extra" "$TMP/d1.scaffold"

D2="$TMP/py_requirements"
mkdir -p "$D2/tests"
cat > "$D2/requirements.txt" <<'REQ'
requests
REQ
cat > "$D2/requirements-dev.txt" <<'REQ'
pytest
ruff
REQ
cat > "$D2/tests/test_units.py" <<'PYTEST'
"""A requirements-dev.txt file is a dev-dependency signal."""


def test_requirements() -> None:
    assert True
PYTEST
bash "$BOOT" "$D2" > "$TMP/d2.scaffold" 2>&1; rc=$?
expect_rc "D2 scaffold of the requirements-dev repo succeeds" 0 "$rc"
expect_line "D2 the scaffold report names requirements-dev.txt" "requirements-dev.txt" "$TMP/d2.scaffold"
expect_line "D2 the generated gate names the operator install step" "pip install -r requirements-dev.txt" "$D2/scripts/check.sh"
expect_line "D2 no uv group flag is invented for a non-uv project" 'UV_RUN_FLAGS=""' "$D2/scripts/check.sh"

D3="$TMP/py_uvtool"
mkdir -p "$D3/tests"
cat > "$D3/pyproject.toml" <<'MANIFEST'
[project]
name = "autowire-uvtool"
version = "0.1.0"
requires-python = ">=3.12"
dependencies = []

[tool.uv]
dev-dependencies = ["pytest>=8"]
MANIFEST
cat > "$D3/tests/test_units.py" <<'PYTEST'
"""[tool.uv] dev-dependencies is the legacy uv signal."""


def test_uvtool() -> None:
    assert True
PYTEST
bash "$BOOT" "$D3" > "$TMP/d3.scaffold" 2>&1; rc=$?
expect_rc "D3 scaffold of the [tool.uv] dev-dependencies repo succeeds" 0 "$rc"
expect_line "D3 the scaffold report names the uv dev-dependencies signal" "[tool.uv] dev-dependencies" "$TMP/d3.scaffold"
expect_line "D3 uv reaches them by default, so no flag is invented" 'UV_RUN_FLAGS=""' "$D3/scripts/check.sh"

# ---- scenario E: conftest.py only -> the bare-pytest signal -------------------------------------------
E="$TMP/py_conftest"
mkdir -p "$E"
cat > "$E/pyproject.toml" <<'MANIFEST'
[project]
name = "autowire-conftest"
version = "0.1.0"
requires-python = ">=3.12"
dependencies = []
MANIFEST
cat > "$E/conftest.py" <<'CONF'
"""A conftest.py at the project root means pytest is the intended runner."""
CONF
bash "$BOOT" "$E" > "$TMP/e.scaffold" 2>&1; rc=$?
expect_rc "E scaffold of the conftest-only repo succeeds" 0 "$rc"
expect_line "E the scaffold report wires pytest from conftest.py" "conftest.py" "$TMP/e.scaffold"
expect_line "E the generated gate runs bare pytest in the project root" 'PYTEST_WIRED="wired"' "$E/scripts/check.sh"
expect_line "E no test path is invented for it" 'PYTEST_TARGET=""' "$E/scripts/check.sh"

fixture_report "autowire"
