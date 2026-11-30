# Code-Quality Gates v4 — the quality floor for ALL agent code work
Adopted: 2026-09-14 (user-approved, unanimous decision). Scope: ENTIRE workspace
— every project, current and future (platform/EaseApply, ai-job-search, Compose
apps when active, any new repo). Source of authority for builder/critic/planner
prompts (roster v4) and wave gating (ORCHESTRATION §B2). Full proposal +
adoption rationale: /workspace/multiagent/proposals/20260914-code-quality-plan.md.

## The 15 gates (builder floor; critic tags issues by gate number)

1. **SINGLE RESPONSIBILITY** — every function does exactly one thing. 'and' test:
   can't describe it without "and" → split (calculateAndSaveInvoice →
   calculateInvoice + saveInvoice). Line counts are signals, never quotas:
   linter size warnings are to justify, not laws (Google C++ guide: "no hard
   limit" even at 40 lines).
2. **FLAT LOGIC** — guard clauses + early returns, nesting ≤3 levels. Exit on
   error states first; never wrap the happy path in deep indents (Fowler,
   Replace Nested Conditional with Guard Clauses).
3. **ARITY** — ≤3 parameters; more → group into a config object / data class /
   props object (Clean Code). (Python signatures: ≤4 — DI params get a slot;
   ruff PLR0913 enforces.)
4. **ERROR HANDLING** — explicit success/failure path at every I/O boundary
   (network, DB, file, subprocess). NO silent catch-all swallowing. It is the
   #2 documented AI-code smell (63 of 364; arXiv 2601.16839).
5. **NO HARD-CODED CONFIG, NO DUPLICATION** — URLs, paths, ports, keys,
   secrets, magic numbers used 2+ places → config/env/token layer (ruff `S`
   ruleset + grep catch these; security smell class in arXiv 2601.16839).
   Second occurrence of a ≥5-line block → shared helper (GitClear: duplication
   is the dominant AI churn smell).
6. **TESTABILITY & LAYERING** — inject external dependencies (DB client, HTTP
   handler, clock, logger); never construct them inside business logic. Keep
   business logic separate from storage / UI / network layers (SOLID-DIP).
7. **STYLE AUTHORITY** — follow the repo's formatter/linter config exactly.
   Where none exists: PEP 8 + ruff format (Python), Google TS/JS style
   (TypeScript/JS), official Kotlin style (Compose). Naming follows the file's
   existing convention (research: AI code drifts into non-standard naming).
   Prefer deleting/simplifying over adding when the spec allows — negative LOC
   is real productivity.
8. **SECURITY-AUDIT BEFORE SUPPRESS** (user-set 22 Sept 2026) — every linter
   error (ruff, eslint) is a potential zero-day until proven otherwise. BEFORE
   adding any `# noqa`, per-file-ignore, or `// eslint-disable`: audit the rule
   against the actual code. Is it a verified false positive (e.g. parameterized
   SQL flagged as S608 injection, list-form subprocess flagged as S603)? Then
   suppress WITH an inline comment explaining why. Is it a real vulnerability
   (hardcoded credentials, unvalidated input, missing scheme check, partial
   path resolution)? Then FIX IT — do not silence it. Builders: if QA shows a
   ruff error, you must classify it (false-positive vs real) before your unit
   can pass. Critics: flag any noqa/per-file-ignore that lacks a justifying
   comment or that suppresses a rule without verifying it's a false positive.

## Process rules that make the gates real

- **VERIFY-BEFORE-WRITE (builder)**: run the repo's QA command on every touched
  area BEFORE the final artifact+## Result write. Lint clean (warnings fixed
  or justified), applicable TypeScript compiler checks green (gate 15), tests
  green. A green run you did not personally trigger = FAIL(unverified).
- **SELF-CERTIFICATION (builder)**: closing paragraph includes one gate line —
  which of gates 1-15 pass clean, which are justified, and which are N/A
  (with the justification). Never claim an unrun check passed.
- **QUALITY GATES (critic)**: runs the QA command itself (not the builder's
  word for it); flags style signals as warn (blocker only if spec says so).
  TypeScript compiler errors or an unverified applicable typecheck are always
  blockers under gate 15, even if the spec omits the gate.
- **QUALITY section (planner)**: every spec carries gates 1-15 as done
  criteria; N/A gates named explicitly. For TypeScript work, name the exact
  typecheck command and covered tsconfig files/project references.
  Behavior-changing specs name their tests and extend EXISTING test files
  (TDD-lite / Spec-Driven Development).
- **WAVE QUALITY GATING (orchestrator, ORCHESTRATION §B2)**: unit is
  session-verified only when ## Result filled + files on disk + QA clean for
  touched paths + applicable TypeScript compiler checks green + targeted
  tests green. Typechecks cover whole affected projects, not just changed files.
- **Debt ledger** (justified warnings): platform repo docs/quality-ledger.md —
  one line per accepted warning. Visible debt ≠ invisible churn. Gate-15
  compiler failures cannot be waived as warning debt.

## Machine thresholds (all WARN level — signals, not laws)

| Signal | Frontend (eslint) | Backend (ruff) |
|---|---|---|
| Lines per function | max-lines-per-function 50 (skipBlank/Comments) | — |
| Lines per file | max-lines 300 | — |
| Complexity | complexity 10 | C90 max-complexity 10 |
| Nesting depth | max-depth 3 | — |
| Params | max-params 3 | PLR0913 max-args 4 |
| Line length | prettier printWidth 100 (owns it; E501-style rules off) | ruff format, line-length 100 (E501 ignored) |
| Unused vars | @typescript-eslint/no-unused-vars warn (argsIgnorePattern ^_) | F401/F841 (fixable) |
| Security smells | — | `S` flake8-bandit (S101 ignored in tests) |

## QA commands (the exact thing to run)

- TypeScript (frontend, backend, tests, tooling): `npm run typecheck` with a
  repo-local, lockfile-pinned compiler and explicit project coverage (gate 15).
  Single project: script `tsc --project tsconfig.json --noEmit --pretty false`.
  Project-reference graph: script `tsc -b --force --pretty false`, naming the
  solution config if it is not the default. Separate test/tooling configs not
  reachable from that graph need their own checks. Run required framework
  type generation before tsc. Other package managers use their script equivalent.
- Frontend: `npm run qa` must include the explicit typecheck stage before tests,
  e.g. `eslint . && prettier --check src && npm run typecheck && vitest run`.
  Lint, transpilation, bundling and a successful application build are not
  substitutes for an actual TypeScript compiler run with verified coverage.
- Backend (Python): `uv run ruff check . && uv run pytest -q` (uv policy: UV_CACHE_DIR=.uv-cache in backend dir).
  TypeScript backends also require the typecheck stage above.
- Compose/other repos: gates 1-15 + self-certification apply by prompt, with
  inapplicable gates explicitly marked N/A; Kotlin style per gate 7 when active.

## Quick reference: monolithic vs maintainable (from the adopted guide)

| Aspect | Anti-pattern | Best practice |
|---|---|---|
| Function length | 60–100+ lines, multiple tasks | ≤50 (warn), one task |
| Indentation | 4+ layers | ≤3, guard clauses |
| Params | 5+ loose args | 0–2; group into config |
| Error handling | generic catch-all or none | explicit, isolated |
| Testability | hardcoded deps | injected, mockable |

## Citations
Google Style Guides (C++: >40 lines "think about breaking up", "no hard limit";
pyguide → pylint); PEP 8 (79/72 char reference); Clean Code / Robert C. Martin
(one thing, ≤3 args, ideal 4 / max 60 lines); SOLID (SRP, DIP); Martin Fowler
Refactoring Catalog (guard clauses; intention vs implementation); Softensity
Clean Code Cheat Sheet; Machine Intelligence Laboratory Python Style Guide
(~30 lines, "not a hard rule"); automata/aicodeguide (Spec-Driven Development,
TDD, layer separation for AI agents); Google Cloud code review style guide
(maintainability, consistency). Community corpus: dev.to Five Lines of Code
(+29 comments); r/learnprogramming 30-line thread (95 comments; 'and' test);
SE/SO function/file-length threads (133404, 9447, 374262, 621682, 4411413,
436085). Research: arXiv 2601.16839 (364 AI-code smells; 61% of agentic PRs
merged with minimal review); GitClear 150M-LOC churn study; Uplevel 2024
survey (96% concerned; 67% debug MORE with AI); arXiv 2512.05239 (SLR of bugs
in AI-generated code, naming/consistency drift). Not adopted: hard line laws
(5/20/30/40), 79-char as review argument, 20-line targets, error-level day one.

## Gate 9 — SEC (security review, adopted 28 Sept 2026)
- The critic runs a security checklist on every substantive diff, alongside gates 1-8. Checklists live in knowledge/security-checklists/ (api-security, auth-security, business-logic, code-review, mobile-apk-release) — distilled from elementalsouls/Claude-BugHunter (MIT+CC-BY), DEFENSIVE USE ONLY against our own products, never third parties.
- Web/API diffs: run api-security.md + auth-security.md items (mass assignment, BOLA/IDOR ownership checks, function-level authz, data exposure, rate limiting, JWT validation). Business-logic changes: demand server-side validation test cases per business-logic.md. Mobile/APK releases: run mobile-apk-release.md as a release gate.
- CI layer: gitleaks (blocking) + trivy (advisory) + Dependabot run in GitHub Actions (docs/security/README.md in the platform repo). CI findings follow the same rule as gate 8: every finding audited as a potential real vulnerability BEFORE suppression; suppression only for verified false positives with an inline comment.
- Sensitive info in any artifact shared outside the repo (logs, reports, screenshots) must be redacted per evidence-hygiene practice (cookies, tokens, PII).
- References: OWASP Top 10 2025, ASVS 5.0, API Security Top 10 (knowledge/security-resources.md).

## Gate 10 — Git-commit provenance
- Every commit message carries a `[run <runid>]` marker; builders never commit (orchestrator-only commits, serialized single writer); verify-before-fix (re-read target + git log before fixing — never re-apply a reverted fix); orphan commits (no marker) audited before trusted. Enforcement: `.githooks/commit-msg` (wire per-clone via `git config core.hooksPath .githooks`).

## Gates 11-14 — adopted 26 Oct 2026 (interview-study corpus, user-directed full adoption; WARN=signal posture unchanged)

11. **CACHE CORRECTNESS** — No cache without a declared invalidation trigger (the event), a TTL fallback, and a stated tolerable staleness. Ordering: DB write COMMITS first, then invalidate; on cache-update failure DELETE the key (deleting is always safe; retry-writing a value is not). TTL is the staleness bound (the guarantee); event fan-out is a best-effort accelerator. Hot keys need stampede protection (singleflight/coalescing or jittered TTL). Any cache diff shows its proof path: invalidation:write ratio ~1.0, commit→delete lag, healthy post-write hit-ratio dip, per-key log fields (cache_key, db_commit_ts, invalidated_at). Strategy by workload: write-through where correctness beats write latency (profiles, money, inventory); write-back only for loss-tolerant high volume with a WAL/persistent tier bounding the loss. Concurrent updates: versioned entries / compare-and-set / delayed double-delete.

12. **IDEMPOTENCY** — Every retryable mutation is idempotent: webhooks (Paystack retries), PUTs, queue consumers, ETL reruns. API pattern: client Idempotency-Key; persist (scope_user, key) under a UNIQUE composite constraint — the INSERT is the atomic gate, never check-then-act; store request_hash = SHA-256(method+path+body) → key reuse with a different payload = 409/422; store response status+body for exact replay; NEVER persist a 5xx as replayable (delete the key so the client can genuinely retry); states new / in-flight (425 Too Early + Retry-After) / completed / replayed; expiry 24-48h + sweep job. ETL pattern: partition overwrite, delete-then-write in ONE transaction, or MERGE upsert keyed on the natural business key; Write-Audit-Publish — validate into staging, atomic swap to prod only when assertions pass; quality checks at ingestion (nulls, dupes, referential integrity, schema drift).

13. **UNICODE/STRING CONTRACT** — Any user-facing string comparison: unicodedata NFC normalize BEFORE casefold(); Unicode tables pinned; test fixtures built from explicit escapes ("e" + "\u0301") so composed/decomposed compare equal. Golden conformance vectors: one shared fixture file of (a, b, expected) run by EVERY consuming service's CI — disagreement = build failure. Decision on record: NFC canonical; NFKC compatibility folding is a product decision, never a silent default (source docs disagreed NFC vs NFKC — resolved).

14. **VERSION/CONTRACT DISCIPLINE** — Behavior-changing fixes (verdicts/results change) = breaking → semver MAJOR; exact pins, no floating ranges; a PR changing a pinned version without a changelog entry fails CI; build ONCE and promote the same artifact bytes across environments (never rebuild per env); drift detection: version endpoint or SBOM compared on a schedule, alert on mismatch (catches hot-patched prod).

Machine-config directives (apply on next config touch):
- ruff: add `DTZ` to select (timezone-naive datetime class). Verify S113 (request-without-timeout) and SIM115 (open-without-context-manager) stay active — they already cover the missing-timeout bug class.
- eslint (typed): add @typescript-eslint/no-floating-promises + no-misused-promises (unhandled rejections = the classic production bug); add @typescript-eslint/no-explicit-any (warn) — bans the 'any' escape hatch (verified MISSING from every config in the workspace; platform repo uncloned, so wiring happens on next clone/config touch); verify react-hooks/rules-of-hooks + exhaustive-deps are ON (stale-closure/race family); add react/no-danger (warn) and eqeqeq (smart).
- TypeScript (gate 15): declare `typescript` as a lockfile-pinned dev dependency; add an explicit `typecheck` script and make QA/CI invoke it as a required step. Document all checked tsconfig files, including app, server, tests and tooling; use project mode with `--noEmit` for a single config, or build mode with `--force` for references. Preserve intentional emit settings for referenced build dependencies; do not add `--noEmit` to a reference build blindly.
- Critic hook (gates 1-15): ask "what if two requests run this line at the same time?" on any read-modify-write of shared state; flag swallowed exceptions on sight. Independently run applicable TypeScript checks and verify they cover real source files.
- Planner TDD-lite extension: boundary-class checklist — every new behavior names tests for empty, None/null, single-element, huge, unicode, and the race case.

## Gate 15 — TypeScript compiler checks (2026-11-20)

MANDATORY, BLOCKER level; this is not one of the WARN-level style thresholds.
Applies workspace-wide to every current and future TypeScript project, including
frontends, backends, shared packages, tests and build/tooling code.

- Run an explicit, repo-local `tsc` typecheck before final Result, critic PASS,
  wave closure or push for work affecting TypeScript sources, compiler configs,
  dependencies/lockfiles, generated types or QA/CI wiring. Check the whole
  affected project and its references, not a hand-picked list of changed files.
- Require zero compiler errors in every affected configuration. Record the
  command, configs/references covered and exit status. A missing compiler,
  skipped/unrun command or check whose source coverage is unverified means
  FAIL(unverified), never PASS. Non-TypeScript or documentation-only changes
  may mark the gate N/A with an explicit reason.
- Use `tsc --project <config> --noEmit --pretty false` for a single project.
  Use `tsc -b [<solution-config>] --force --pretty false` for references, then
  check any independent test/tooling configs. `--force` avoids an incremental
  no-op being misreported as a fresh check. Honour intentional emit requirements
  of referenced dependencies and keep generated outputs out of source commits.
- A solution root containing only `files: []` and `references` can make plain
  `tsc --noEmit` succeed without checking its children. That green exit is NOT
  evidence. Verify source coverage using project references plus the effective
  configs/input lists (for example `--showConfig` / `--listFilesOnly` on leaves).
  Do not pass source filenames to tsc and accidentally bypass tsconfig settings.
- Bundlers/transpilers, ESLint and runtime tests do not replace this gate.
  Existing QA/build scripts can satisfy it only when they explicitly run the
  compiler over the required configs; CI must retain a required typecheck step
  (standalone or in that QA script), not silently ignore its exit code.
- Fix diagnostics rather than downgrading them to warning debt, disabling
  strictness, expanding excludes, introducing `any`/blanket casts, or adding
  `@ts-ignore`/`@ts-nocheck` to make the gate green. Preserve justified existing
  exclusions and settings; audit any requested exception under gate 8 before
  approval. Negative type tests may use explained `@ts-expect-error` assertions
  when they are genuinely testing an expected diagnostic.
- Machine wiring rolls forward on the next relevant config touch; this policy
  does not authorise a retroactive rewrite of skipped/archived projects.
