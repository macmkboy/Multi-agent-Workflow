# Result — bootstrap-tdd.sh adoption tooling (builder, 2026-11-30)

## Files delivered
- `/workspace/multiagent/tools/bootstrap-tdd.sh` (executable, bash -n clean)
- `/workspace/multiagent/tools/bootstrap-tdd-README.md`

## Evidence (outputs pasted in full in the builder's final report)
1. **Dry-run /workspace/equityscout**: mixed stack detected — python root `backend`
   (chosen by pytest-config score over core/ and data/), TS package `frontend`,
   Postgres evidence (psycopg in core/pyproject.toml + uv.lock/requirements).
   Would write CONSTITUTION.md, scripts/check.sh, backend/tests/dsn_env.py;
   existing scripts (local-ingest.sh, pre-push-gates.sh, secret-scan.sh,
   vercel-gate.mjs) listed as untouched. Nothing written.
2. **Dry-run /workspace/clinic-booking-py**: all three targets
   `exists, skipping (use --force to replace)` — no clobbering.
3. **Throwaway scaffold** `/workspace/_scratch_bootstrap` (trivial uv Python project,
   app.py + test_app.py, dev deps ruff+pytest): bootstrap wrote CONSTITUTION.md +
   scripts/check.sh (dsn_env N/A, no Postgres); generated gate run green:
   ruff 0, format 0, mypy SKIPPED with reason, `test DB: none`, pytest 2 passed,
   `DONE: check.sh exit 0`. Second bootstrap run: `exists, skipping` x2, nothing
   written (idempotency). Repo deleted afterwards (`_scratch_bootstrap` gone).
4. **Postgres variant** `_scratch_bootstrap/pgdemo` (psycopg declared): bootstrap
   wrote all three incl. tests/dsn_env.py. DSN rule proofs: default resolves to
   scratch cluster fields `ok|127.0.0.1|5433|clinic_test|clinic||`; explicit
   production TEST_DATABASE_URL -> exit 2 refusal with password redacted
   (leakage scan count 0); ambient non-loopback DATABASE_URL -> rejected with note,
   scratch default used. Gate refusal path: `DSN RULE REFUSED ... pytest: SKIPPED`
   -> NOT DONE exit 1. Against the live scratch cluster: `test DB: Postgres
   127.0.0.1:5433 database clinic_test (accepting connections)` -> DONE exit 0.
   `--force` regeneration demonstrated. Repo deleted with the scratch tree.
5. **Constitution verbatim**: generated CONSTITUTION.md body byte-identical to
   knowledge/tdd-constitution.md (from line 2); header carries the gates-1-15
   authority + defer-to-existing-rules statement and the detected-stack adaptation.

## Findings
- First self-test caught two scaffold defects, both fixed in the tool and re-verified:
  the substituted TEST_DSN_DEFAULT line exceeded the 100-col format budget (now wrapped),
  and the refusal path double-echoed the note (note now prints only on the ok path).
- Detection lesson: PY_ROOT must be the test-ready manifest dir (backend over core/data
  for equityscout), not the shallowest/first manifest.
- Environment note (not a tool defect): uv needs `UV_LINK_MODE=copy` in this container
  (cache and .venv on different filesystems); the pilot CHECKPOINTS already noted it.
- Gate self-certification: 1 PASS, 2 PASS, 3 PASS, 4 PASS, 5 PASS, 6 PASS, 7 PASS,
  8 PASS (no suppressions introduced; F-1/F-2 provenance preserved), 9 PASS
  (redaction + structural production test + .env never read), 10 PASS (zero git
  commands in the tool), 11 N/A (no caches), 12 PASS (tool idempotent by design,
  proven on re-run), 13 N/A (no user-facing string comparisons), 14 N/A (no pinned
  deps changed; tool installs nothing), 15 N/A (no TS sources; generated gate wires
  tsc per gate 15 for TS repos).

## Next step (orchestrator)
Run `bash /workspace/multiagent/tools/bootstrap-tdd.sh /workspace/equityscout --dry-run`
then dispatch U1 (equityscout adoption) per PLAN.md with the generated skeletons as
starting point; U1 builder must wire equityscout's real test commands per
bootstrap-tdd-README.md follow-ups. Commit of these two tool files is orchestrator-only.

## Proof outputs (builder final report, recorded by orchestrator 2026-11-30)

Dry-run /workspace/clinic-booking-py — no clobbering:
  CONSTITUTION.md: exists, skipping (use --force to replace)
  scripts/check.sh: exists, skipping (use --force to replace)
  tests/dsn_env.py: exists, skipping (use --force to replace)
  summary: stack=mixed (python + node/ts) written=0 skipped=3 dry_run=1

Throwaway scaffold, generated gate run:
  ruff check (.): 0 | ruff format --check (.): 0
  mypy: SKIPPED (no [tool.mypy] / mypy.ini in .; configure it and this stage turns on)
  test DB: none (no Postgres dependency detected in this repo's manifests)
  2 passed in 0.11s | pytest (.): 0
  DONE: check.sh exit 0

Postgres variant (psycopg declared, tests/dsn_env.py scaffolded):
  default:  ok | 127.0.0.1 | 5433 | clinic_test | clinic | <empty>   (0x1f fields intact)
  prod URL: refused (postgres://svc@db.example.com:5432/proddb) — password gone, leak scan 0
  ambient:  ambient DATABASE_URL rejected (host not loopback); scratch default used instead
  gate with prod env: test DB: DSN RULE REFUSED (exit 2); pytest: SKIPPED; NOT DONE exit 1
  gate vs scratch cluster: test DB: Postgres 127.0.0.1:5433 database clinic_test (accepting connections) -> DONE: check.sh exit 0
  --force regeneration also demonstrated

Self-test defects caught and fixed in the tool: TEST_DSN_DEFAULT exceeded the 100-col format
budget after substitution (wrapped); the refusal path double-echoed the note (now printed only on
the ok path). Project-root detection corrected to the pytest-configured manifest dir (`backend`
over `core`/`data` for EquityScout). Constitution body verified byte-identical to
knowledge/tdd-constitution.md from line 2. Scratch trees created and deleted. No git writes.
