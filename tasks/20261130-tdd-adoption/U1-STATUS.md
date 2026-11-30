# U1 status — TDD tooling config (run 20261130-tdd-adoption)

State: **DELIVERED** (U1-FIX round, 2026-11-30). Closes critic findings F1-F5 from
CRITIC-U1.md (reviewed commit efbfb96, amended on disk as 8f42230). No git write
commands were run by the builder; the orchestrator's workflow committed the fix
mid-run as **013eb5d** `fix(tdd): close critic U1 findings F1-F5 (S+DTZ rules,
pinned dev-deps, DATABASE_URL probe, pytest addopts)` (5 files: pyproject.toml,
api/server.py, scripts/check.sh, .gitignore, uv.lock). One uncommitted 2-line
refinement of scripts/check.sh (user extracted without the password in the pg
probe, found by synthetic-URL testing) sits in the worktree for the orchestrator
to amend/commit.

## Delivered (on-disk state after U1-FIX)
- `pyproject.toml`
  - F1: `[tool.ruff.lint] select = ["E","F","I","B","UP","S","DTZ"]`; new
    `[tool.ruff.lint.per-file-ignores] "tests/**" = ["S101"]`.
  - F2: `[dependency-groups] dev` pinned exact to the uv.lock resolutions:
    `mypy==2.4.1`, `pytest==9.2.0`, `pytest-asyncio==1.5.0`, `ruff==0.17.6`
    (gate 14). Runtime deps untouched. `uv lock` refreshed (37 packages;
    specifier-only change, resolved versions identical).
  - F4: ruff `extend-exclude = [".venv", ".corrupt-venv*", ".uv-cache", "web"]`
    - the accepted uncommitted edit kept, switched to the wildcard.
  - F5: `[tool.pytest.ini_options] addopts = ["-q", "-x"]`.
- `api/server.py`: gate-8-audited single-line `# noqa: S608` plus justification
  comment on the bookings-list query. Comment/noqa only - zero behavior change.
- `scripts/check.sh`
  - F3: new `pg_probe()` parses `DATABASE_URL` with POSIX parameter expansion
    (scheme, userinfo -> user with password stripped, host, port default 5432,
    db with query-string strip) and probes that exact endpoint via
    `pg_isready -q -h/-p/-d/-U`; the plain localhost probe runs only when
    `DATABASE_URL` is unset; SQLite-fallback semantics otherwise identical; the
    URL value is never echoed. Parsing verified against synthetic URLs
    (user:pass@host:port/db?ssl=..., user@host, host-only+db, db-less host:port,
    unset) - all probe correctly.
  - F5: pytest invocation simplified to bare `pytest` / `uv run pytest` (flags
    now live in config), exit status still captured and aggregated.
- `.gitignore`: `.corrupt-venv-20261130/` generalized to `.corrupt-venv*/`;
  `.mutmut/` added (F4).
- `tests/test_smoke.py`: unchanged.

## Suppression register (gate 8 - every suppression, audited)
- `ignore = ["E501"]` (pre-existing): formatter-owned per the machine table;
  `ruff format --check` is the enforced line rule.
- `per-file-ignores "tests/**" = ["S101"]` (F1): asserts ARE the design of the
  pytest suite; machine-table carve-out; scoped to tests/ only - api/ keeps S101.
- `# noqa: S608` at api/server.py bookings-list fetch (F1): zero-day audit done -
  `where` is assembled only from constant fragments assigned in the function
  ("email = $1" + fixed cursor-comparison clause); the LIMIT placeholder number
  is `len(args)+1`, an integer; every value binds through asyncpg $N parameters.
  No user input in SQL text. Gate-8 exemplar false positive, single line.
- DTZ: zero violations in api/, tests/, test/ under the new select.

## Gates 1-15 self-certification (U1-FIX diff)
1. Scope conformance - only F1-F5 + this record; runtime deps and app logic untouched. F6 (smoke-test scope note) left as critic noted; F7 explicitly deferred to U2.
2. Blast radius - 5 files: pyproject.toml, api/server.py (comment+noqa), scripts/check.sh, .gitignore, uv.lock (specifier refresh). tests/ untouched.
3. Security - S rules now active; sole S hit audited (S608, false positive); check.sh never echoes DATABASE_URL; no secrets read (.env never opened).
4. Dead code - none introduced.
5. PEP8 + line 100 - ruff check: 0 with full machine rule set.
6. Type safety - mypy api: 0 issues (2 files); pre-existing asyncpg import-untyped override unchanged (audited in original U1).
7. Formatter authority - ruff format --check: 0 (114 files).
8. Suppression audit - register above; no blanket ignores; each entry justified.
9. Dependency policy - zero new third-party deps; stdlib-only shell parsing in check.sh.
10. DB via env - unchanged app behavior; gate now probes the configured endpoint (F3 improvement).
11. Error handling - check.sh aggregation semantics unchanged; probe failure falls back to SQLite.
12. Tests - smoke test green; `-x` fail-fast now config-resident for all future units.
13. Docs - CONSTITUTION.md untouched; this status file is the unit record.
14. Versioning - dev deps pinned `==` per uv.lock (gate 14).
15. No git writes - complied (the on-disk commit 013eb5d was created by the orchestrator's workflow, not the builder).

## Environment blocker history (kept as record)
Original U1 build blocked on uv installs in the proot FS (hardlink/symlink
defect): first attempts failed; `uv pip install --no-cache --link-mode=copy`
into `.uv-cache`, `uv sync --no-cache`, and a repaired-venv attempt all failed
with the librt/mypy native-loader crash and a half-mutated `.venv` (quarantined
as `.corrupt-venv-20261130/`, now ignored via `.corrupt-venv*`). The venv was
subsequently repaired (orchestrator side) before this U1-FIX round; all gates
run green with it.

## Result
DELIVERED. `bash scripts/check.sh` (worktree incl. the uncommitted 2-line probe
refinement) -> exit 0: ruff check 0, ruff format --check 0 (114 files), mypy 0
(2 files), pytest 1 passed (tests/test_smoke.py via config-resident `-q -x`).
check.sh exit 0; pytest pass count: 1.
