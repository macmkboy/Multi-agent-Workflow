# CRITIC — U1 (TDD tooling + constitution + done-gate), run 20261130-tdd-adoption

Project: /workspace/clinic-booking-py
Commit under review: efbfb96 `chore(tdd): U1 done-gate tooling, constitution, smoke test [run 20261130-tdd-adoption]`
Spec: PLAN.md U1, CONSTITUTION.md §1/§6, knowledge/code-quality.md (gates 1-15), knowledge/dependency-policy.md
Reviewer posture: adversarial; every claim re-derived from the repo, not from U1-STATUS.md (flagged below as claims, not evidence).

## VERDICT: PASS-with-notes

Core U1 done-criteria all reproduce: `bash scripts/check.sh` exits 0 on all four steps with the SQLite fallback path, mypy baseline is gate-8 audited and its one override is factually verified, the api/server.py and test/e2e.py diffs are behaviour-preserving (proved by AST comparison, not by eyeballing), no secret material enters the diff, no Docker, and versions in pyproject/uv.lock are real and installed. Nine findings follow; none block the fast gate, but F1 and F2 are config debt created by this exact commit and must be closed before U2's tests are trusted by the same tooling.

Findings: 9 (0 blocker, 4 warn, 1 minor, 4 note).

## Evidence (commands run by the critic, verbatim results)

| # | Command | Result |
|---|---|---|
| E1 | `cd /workspace/clinic-booking-py && bash scripts/check.sh; echo EXIT=$?` | 1/4 `All checks passed!` (ruff check: 0); 2/4 `114 files already formatted` (0); 3/4 `Success: no issues found in 2 source files` (mypy: 0); 4/4 `test DB: SQLite fallback (no reachable Postgres in this environment)` `.  [100%] 1 passed in 1.69s` (pytest: 0); `DONE: check.sh exit 0`; `EXIT=0` |
| E2 | `git show --stat efbfb96` | 8 files: .gitignore +5, CONSTITUTION.md +195, api/server.py +64, pyproject.toml +55, scripts/check.sh +53, test/e2e.py +286, tests/test_smoke.py +18, uv.lock +359. No Dockerfile, no web/ change, no requirements.txt change |
| E3 | AST diff of `efbfb96^:test/e2e.py` vs `efbfb96:test/e2e.py` (`ast.dump`, indent=1, unified) | 81 diff lines, and only: `import time` removed, `from datetime import datetime, timedelta, timezone` → `UTC, datetime, timedelta`, `timezone.utc` → `UTC`, `u = urlparse(BASE)` statement removed, `body = r.read()` → `r.read()`. No statement, control-flow, assertion or request change anywhere else in 286 changed source lines |
| E4 | AST diff of `efbfb96^:api/server.py` vs `efbfb96:api/server.py` | Differences limited to: `import re` hoisted to stdlib block, `from db import ...` reordered into third-party block, `datetime.now(timezone.utc)` → `datetime.now(UTC)`, three `raise ApiError(...)` gaining `from err` + handler renamed `err`, one long `return {...}` reflowed in `index()`. No route, handler, middleware, status code, header or payload change |
| E5 | `git show efbfb96 -- api/server.py \| grep -c "from err"` | `3` — matches the claim (3 B904 chains) |
| E6 | `uv run python -c "import sys; sys.path.insert(0,'api'); from server import app; ..."` | paths = `['/', '/bookings', '/bookings/{booking_id}', '/docs', '/docs/oauth2-redirect', '/openapi.json', '/redoc', '/reset', '/slots']`; `health present: False`; `DELETE on /bookings/{booking_id}: True` — so DOCUMENTED_PATHS ⊂ real routes and DELETE shares the `{booking_id}` path key |
| E7 | `uv run python -c "import asyncpg, os ...; print(os.path.exists(d+'/py.typed'))"` | `asyncpg 0.32.0`, `py.typed: False` — the mypy override's stated premise is true, not invented |
| E8 | `uv run ruff --version; uv run mypy --version; uv run pytest --version; asyncpg/pytest-asyncio versions` | `ruff 0.17.6`, `mypy 2.4.1 (compiled: yes)`, `pytest 9.2.0`, `pytest_asyncio 1.5.0` — all four dev-deps real and installed, matching uv.lock |
| E9 | `grep -rn "TEST_DB_BACKEND" --include='*.py' --include='*.sh' --include='*.toml' .` | only `./scripts/check.sh:41` — nothing consumes the variable |
| E10 | `git show efbfb96 \| grep -inE "secret\|api[_-]?key\|password\|token\|AKIA\|sk-\|postgres(ql)?://\|Bearer"` | no added secret; the sole `API_KEY` hit is a **context** line (` API_KEY = os.environ.get("API_KEY", "clinic-dev-key")`), pre-existing and unchanged |
| E11 | `git ls-files \| grep -i "\.env"` | only `.env.example` tracked; real `.env` untracked, gitignored |
| E12 | `grep -n "E501" knowledge/code-quality.md`; `grep -n -i "ruff" knowledge/code-quality.md` | table line 85 assigns line length to `ruff format ... (E501 ignored)`; line 87 assigns `S` flake8-bandit (S101 ignored in tests) to backend; directive line 155 "ruff: add `DTZ` to select" |
| E13 | `git show efbfb96 -- pyproject.toml` | only `[dependency-groups]` and `[tool.ruff*]`/`[tool.mypy]`/`[tool.pytest.ini_options]` added; runtime `dependencies` untouched |
| E14 | `git show efbfb96 -- .gitignore` | adds `.pytest_cache/ .mypy_cache/ .ruff_cache/ .uv-cache/ .corrupt-venv-20261130/`; **no `.mutmut/`** |
| E15 | `git ls-files -s scripts/check.sh` | mode `100755` (executable committed) |
| E16 | `uv run ruff check --show-files` | 5 files (api×2, tests, test, pyproject) — the 114-file count in E1 is ruff also visiting tracked markdown docs, not vendored code; `.corrupt-venv-20261130` is honoured as gitignored |

## Findings

### F1 — warn — gate 5/7 (+ machine-config directives): ruff rule set omits `S` and `DTZ` while the config claims machine-table alignment
pyproject.toml says `# Backend rule set from the gates machine table.` and then `select = ["E", "F", "I", "B", "UP"]`. The machine table (knowledge/code-quality.md:87) assigns backend security smells to `S` flake8-bandit with `S101` ignored in tests, and the same document's machine-config directives (line 155, "apply on next config touch") mandate `DTZ` in `select`. This commit **is** the config touch. Gate 5 also names "`ruff S` ruleset + grep" as the mechanism that catches hard-coded URLs/paths/keys, so the fast gate currently has no automated half of gate 5 — and later units inherit that hole.
Evidence: E12; pyproject diff in E13.
Required change (U1 follow-up or U2's first commit): `select = ["E","F","I","B","UP","S","DTZ"]` with `[tool.ruff.lint.per-file-ignores] "tests/**" = ["S101"]`, then re-run check.sh and audit any new finding under gate 8 rather than adding ignores.

### F2 — warn — gate 14: new dev-dependencies are floating ranges, not exact pins
`mypy>=2.4.1`, `pytest>=9.2.0`, `pytest-asyncio>=1.5.0`, `ruff>=0.17.6`. Gate 14 requires "exact pins, no floating ranges". uv.lock does pin the resolved set (E8/E13), so reproducibility holds today, but `uv sync --upgrade` or a lock refresh silently moves the done-gate's own tools. Classify explicitly: either pin (`==2.4.1`, `==9.2.0`, `==1.5.0`, `==0.17.6`) or record the range choice as gate-14 debt with the reason (dev tools, lock-governed) in CONSTITUTION.md.
Note: pre-existing runtime `fastapi>=0.163 / uvicorn>=0.40 / asyncpg>=0.32 / httpx>=0.29` have the same shape and are out of U1 scope.

### F3 — warn — gate 4 (I/O boundary) / plan wording: the DB-selection probe never tests `DATABASE_URL`
`scripts/check.sh` guards the Postgres branch with `[ -n "${DATABASE_URL:-}" ] && command -v pg_isready && pg_isready -q 2>/dev/null`. `pg_isready` with no `-h/-p/-d` probes the default local socket/port, not the URL. So for a remote Neon branch the branch is dead (always falls back), and with an unrelated local Postgres it can take the "Postgres/Neon (DATABASE_URL reachable)" path while asyncpg would target an unreachable Neon DSN — the message asserts reachability that was never checked, and `2>/dev/null` discards the reason. PLAN U1 says "Postgres if reachable (pg_isready)", so this is plan-literal but semantically wrong.
Required change: probe the configured endpoint, e.g. derive host/port from `DATABASE_URL` and pass `-h/-p/-d/-U`, or gate on `uv run python -c "import asyncpg,asyncio; ..."`; drop `2>/dev/null` or echo the diagnosis.

### F4 — warn — plan conformance: `.mutmut/` missing from .gitignore, run-scratch dir committed instead
PLAN U1 files-touched: "`.gitignore`: add `.mutmut/`, `.pytest_cache/`". The commit adds `.pytest_cache/` plus three caches and `.corrupt-venv-20261130/`, and omits `.mutmut/` — the one entry the release pass (§5 mutation testing) will produce. `.corrupt-venv-20261130/` is a one-off artefact of this run's environment repair and belongs in a global ignore or the run directory, not in the product repo's tracked .gitignore.
Evidence: E14.

### F5 — minor — plan conformance: `addopts = ["-q","-x"]` absent from `[tool.pytest.ini_options]`
PLAN U1 lists `addopts -q -x` for the pytest config. It is not present; the semantics survive only because check.sh passes `-q -x` explicitly, so a bare `pytest` in this repo is not fail-fast. Either add it (harmless duplication) or note the deliberate deviation in the unit record.
Evidence: pyproject diff (E13) shows only `testpaths`, `pythonpath`, `asyncio_default_fixture_loop_scope`.

### F6 — note — gate 1 / plan scope: tests/test_smoke.py is outside the declared U1 file list and contradicts "Gates: 1 N/A"
PLAN U1 declares "Gates: 1 N/A (no test authorship yet)" and does not list `tests/`; the commit adds `tests/test_smoke.py` (+18). Audited content: one test, one responsibility (app constructs and its OpenAPI schema builds), no DB, no env, asserts only on the public schema (`schema["openapi"].startswith("3.")` and `DOCUMENTED_PATHS.issubset(set(schema["paths"]))`), imports the module-level `app` object only — no private symbols, no internals, no placeholder, no loosening, no skip/xfail. The route set is faithful (E6): DOCUMENTED_PATHS ⊆ real paths, `/health` genuinely absent, and DELETE rides the `{booking_id}` key so no path is missed. Two weaknesses are cosmetic: the `startswith("3.")` assertion restates FastAPI's own constant, and the test cannot have had a RED phase (it characterises existing code), so §1's "tests first" evidence does not apply to it — the plan's TDD note should say so rather than leaving "gate 1 N/A" beside a committed test.

### F7 — note — CONSTITUTION §6 integration: `TEST_DB_BACKEND=sqlite` is currently inert
check.sh exports the variable but nothing reads it (E9); no conftest.py and no DB fixture exist, and the smoke test touches no database. The constitution's integration note requires the fallback to be "wired in the test fixtures (conftest) so the suite genuinely runs on either backend — not silently skipped". This is delegated to U2 (PLAN U2: `tests/conftest.py` with backend selection, `db.py` gaining dialect selection), so it is acceptable now — but recorded here so U2 cannot close with a green check.sh that never opens a connection.

### F8 — note — gate 10 provenance: marker correct, author identity broken
Message carries `[run 20261130-tdd-adoption]` as required, and the email matches the configured identity (`o.amagwula@stu.unizik.edu.ng`), but the author name is the literal string `user.email` — a broken `git config user.name`. Provenance is weakened for every commit until the clone's `user.name` is fixed (`Miracle Anyanwu`).

### F9 — note — positive gate-8 audit: the mypy baseline and the asyncpg override are acceptable as config-only debt
`disallow_untyped_defs = false` is not a blind switch: it sits under `# Gate 8 audited baseline ... NOT a blind suppression` with a `TODO(U3 typing)` naming the follow-up unit and the real cause (pre-existing unannotated code, Any-typed `asyncpg.Record` rows), while `check_untyped_defs = true`, `no_implicit_optional`, `warn_unreachable`, `warn_unused_ignores`, `warn_redundant_casts` keep bodies under analysis. The `[[tool.mypy.overrides]] module = ["asyncpg.*"]` is scoped to one third-party package, justified in-line, and its premise is factually verified: asyncpg 0.32.0 ships no `py.typed` (E7). The single ruff ignore `E501` is exactly what the machine table assigns to the formatter (E12) and is enforced in fact by `ruff format --check`, which the same script runs. Nothing here suppresses a rule that could hide a defect in `api/`.

## Per-gate verdict (1-15)

| Gate | Verdict | Note |
|---|---|---|
| 1 SINGLE RESPONSIBILITY | PASS | smoke test has one responsibility; check.sh steps are decomposed; F6 is a scope note only |
| 2 FLAT LOGIC | PASS | no control-flow change in api/server.py (E4); check.sh guard-clause style |
| 3 ARITY | PASS | no signature changes; ≤4 everywhere |
| 4 ERROR HANDLING | PASS-with-note | B904 chaining correctly added at 3 sites (E5) with no envelope change; F3 flags the check.sh probe's unverified "reachable" claim |
| 5 NO HARD-CODED CONFIG / NO DUPLICATION | WARN (F1) | gate 5's automated half (`S` ruleset) not selected; no new hard-coded values introduced |
| 6 TESTABILITY & LAYERING | PASS | pytest `pythonpath` config makes `from db import ...` importable without code change; layering untouched (U3 owns it) |
| 7 STYLE AUTHORITY | PASS-with-note | ruff format is authoritative, line-length 100, E501 owned by formatter (E12); F1 for the missing rule families |
| 8 SECURITY-AUDIT BEFORE SUPPRESS | PASS | F9 — every suppression (E501, mypy baseline, asyncpg override) carries an audit comment and was independently re-verified; no `# noqa`, no per-file-ignore added, no `type: ignore` |
| 9 SEC (security review) | PASS-with-note | substantive surface is formatting-only (E3/E4); api-security/auth-security items N/A — no auth, middleware order, CORS or ownership logic touched; no secret in diff (E10), `.env` untracked (E11); pre-existing `API_KEY` dev default left as-is and unflagged as it is context, not added code |
| 10 GIT-COMMIT PROVENANCE | PASS-with-note | marker present, single writer, orchestrator committed; F8 for `user.name` |
| 11 CACHE CORRECTNESS | N/A | no cache introduced (only ruff/mypy/pytest cache dirs in .gitignore) |
| 12 IDEMPOTENCY | N/A | no mutation path touched; `/reset` semantics unchanged |
| 13 UNICODE/STRING CONTRACT | N/A | no user-facing string comparison added or altered (email/unicode handling untouched) |
| 14 VERSION/CONTRACT DISCIPLINE | WARN (F2) | dev-deps recorded in `[dependency-groups]` and resolved in uv.lock (E8/E13); ranges floating rather than pinned |
| 15 TYPESCRIPT COMPILER CHECKS | N/A | no TypeScript in this unit's diff |

## Deviations from the unit's own record
U1-STATUS.md is the builder's checkpoint, not evidence: it records `BLOCKED` on the dev-dependency install (`uv add` failing in the proot FS without hardlink/symlink support), `pyproject.toml` with no dev group and no tool config, and `chmod +x` pending. The commit as reviewed differs: config applied, dep group present, script committed 100755 (E15), gate green (E1). The delta is the orchestrator's manual inline completion. That is permitted by the blocker, but it means the diff was not authored against the builder's own gate self-certification paragraph, and the file list grew beyond PLAN U1 (tests/test_smoke.py, F6). Amend U1-STATUS.md to the delivered state before U2 baselines on it.

## Conditions for trusting U2 against this harness
1. F1 closed first — otherwise U2's new tests are judged by a rule set without `S`/`DTZ`, and every subsequent "ruff clean" claim is narrower than the gates.
2. F7 tracked — U2 must land `tests/conftest.py` with real backend selection; a green check.sh with an unused `TEST_DB_BACKEND` is not the constitution's fallback.
3. F4 closed before the release pass writes `.mutmut/` into a repo that does not ignore it.