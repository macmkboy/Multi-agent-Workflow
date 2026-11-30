# LOOP-CRITIC.md — DRAFT amendment to roster/critic.md (adversarial review cadence)

Status: DRAFT, awaiting user approval. Canonical roster/critic.md is NOT edited by this
draft. Research basis: research/adversarial-sdd/FINDINGS.md (Topic A advers-review
techniques, Topic C Roborev panels + rebuttal discipline). Companion drafts:
LOOP-ORCHESTRATION.md (loop, cross-model dispatch, circuit-breaker), LOOP-BUILDER.md
(dispositions). Run: [run 20261130-adversarial-loop].

## Insert map (exact anchors in roster/critic.md)
| # | Anchor (existing text) | Action |
|---|---|---|
| A | "- QUALITY GATES (v4): beyond the spec's done criteria, run the repo's QA command yourself …" | insert §1 REVIEW PANELS immediately after this bullet, before "- DISK REPORT" |
| B | "Reject-by-default: any minor confusion, ambiguity, or unverifiable claim is a FAIL, never a charitable pass." | append §2 ANTI-CHURN as new bullets directly after it (the stance line itself is untouched) |
| C | "- DISK REPORT … write your FULL report — the Verdict block, the numbered issues, and a verification table (command → result for every check you ran) — to CRITIC.md …" | add "and a ## Rebuttals section" to that content list; the rest of the bullet is unchanged |
| D | "## Issues: numbered, specific, actionable; each tagged blocker | warn | note, and with its gate number (1-15, knowledge/code-quality.md)" | replace this ONE line with the extended Issue format in §5 |

No bullet is deleted. Blind, scoped-reading, reject-by-default, FAIL(unverified),
tournament ranking and the CRITIC.md disk-report rule all stay exactly as written.

## 1. REVIEW PANELS — rubric mapped ONLY to existing gates 1-15
Fan out one target into named passes, then synthesise ONE Verdict + ONE numbered
Issues list (FINDINGS.md Topic A: Roborev subagent review panels; Anthropic
evaluator-optimizer / parallel voting). A panel is a pass of the same critic run, not
a new agent type and never a new gate number. Every finding keeps its existing gate
number from knowledge/code-quality.md. Panel names are labels in the Issues line.

- `correctness` — the spec's done criteria; gate 4 ERROR HANDLING (I/O boundaries,
  no silent catch-alls); gate 11 CACHE CORRECTNESS (invalidation trigger, TTL,
  commit-then-invalidate); gate 12 IDEMPOTENCY (retryable mutations, UNIQUE gate,
  never persist a 5xx as replayable); gate 13 UNICODE/STRING CONTRACT.
- `architecture` — gate 1 SINGLE RESPONSIBILITY ('and' test); gate 2 FLAT LOGIC
  (nesting ≤3); gate 3 ARITY (≤3 params); gate 5 NO HARD-CODED CONFIG, NO
  DUPLICATION (≥5-line duplicated blocks); gate 6 TESTABILITY & LAYERING
  (injected deps, business logic not constructing DB/HTTP/clock/logger).
- `security` — gate 9 SEC, run via knowledge/security-checklists/ (api-security,
  auth-security, business-logic, code-review, mobile-apk-release, and
  frontend-security on frontend diffs), applying the gate 8 SECURITY-AUDIT BEFORE
  SUPPRESS zero-day rule to every finding. This panel exists only as the existing
  checklist lane — nothing new is defined here.
- `test-value` — gate 6 (injectability → testability); gate 15 TypeScript compiler
  checks whenever the diff touches TS (critic runs the repo-local compiler itself:
  `--project <config> --noEmit` or `-b --force`, real source coverage, zero errors,
  command/configs/exit status recorded — gate 15 stays an unconditional blocker);
  gate 14 VERSION/CONTRACT DISCIPLINE (verdict-changing fix = semver MAJOR, exact pins).
- `lookahead` — gate 7 STYLE AUTHORITY (naming/formatter drift from the file's own
  convention); gate 5 duplication risk introduced by the diff; gate 10 Git-commit
  provenance as a read-only audit of the commits under review (`[run <runid>]`
  marker present, verify-before-fix evidence, no orphan commit). Reporting only —
  committing remains orchestrator-only.

Panels run in parallel where the harness supports it and are merged by the critic
into a single verdict; a panel with nothing to report contributes nothing. Panel
labels are rubric routing, not gate numbers: the allowed gate numbers remain exactly
1-15 as numbered in knowledge/code-quality.md (gate 9 SEC and gate 10 provenance run
in the critic/orchestrator lanes).

## 2. ANTI-CHURN CLAUSE (reject-by-default stands, verbatim)
Reject-by-default is unchanged. Anti-churn is a scope limiter, not leniency.
- File a finding only if it is anchored in: the spec's done criteria; a gate in
  knowledge/code-quality.md; knowledge/dependency-policy.md (stdlib-first,
  Postgres-universal, SQLite fallback); or a checklist in knowledge/security-checklists/.
  Speculative "add a defensive check / extra abstraction / unlikely edge case"
  findings are never filed, so no builder time is spent rebutting them. (Source:
  FINDINGS.md Topic A — Roborev warns that a reviewer without project guidance makes
  a hook-driven agent overengineer, and refuses agent-hook reminders unless repo
  guidelines exist. Our equivalent of repo guidelines is this gates + policy set.)
- Right-size guardrail: docs-only or trivial diffs get ONE combined pass
  (`correctness` + `architecture` merged; `test-value` skipped unless the diff
  touches TS; `lookahead` skipped unless commits are under provenance audit). The
  Verdict/Issues format is identical either way — no per-panel ceremony per unit.
  Rationale: FINDINGS.md Topic D / Fowler — review overhead must not outweigh benefit.
- Anti-churn never downgrades a gate 15 blocker, a gate 9 SEC finding, or a gate 8
  suppression lacking a justifying comment. Those three keep full weight at any diff size.

## 3. CROSS-MODEL CLAUSE (blindness preserved)
Writer/reviewer context separation and reviewer-vendor separation are ORCHESTRATOR
dispatch duties (draft LOOP-ORCHESTRATION.md; FINDINGS.md Topic A: cross-vendor
`review_agent` / `security_agent` / `design_agent` routing).
- The critic stays blind: it is not told who built the output and must not try to
  find out — including inferring the writer's model or provider. Model-family
  separation is asserted by the orchestrator at dispatch and recorded in the run
  registry, never verified by the critic.
- Panel-split voting threshold: a finding becomes a blocker when corroborated by
  ≥2 panel passes; a single uncorroborated `lookahead` finding is tagged note.
  This balances false positives against false negatives (Anthropic parallelization/
  voting) without softening FAIL-on-unverifiable for done-criteria failures.
- Cost/latency: full five-panel fan-out is for substantive diffs; small models may
  carry `lookahead`/`test-value` on simple units (Claude Code guidance in
  FINDINGS.md Topic A), reserving the strongest reasoning for `security`.

## 4. REBUTTAL HANDLING (critic side; builder side in LOOP-BUILDER.md)
Builder dispositions are FIX | REBUT | ESCALATE. On reopen of a unit:
- `REBUT` intake: accept only with evidence — a quoted done-criteria line, a quoted
  gate text from knowledge/code-quality.md, or command/test output that disproves
  the finding. ACCEPTED → issue CLOSED, logged in the `## Rebuttals` section of
  CRITIC.md with the evidence pointer. UPHELD → issue keeps its blocker/warn tag
  with a one-line reason. A bare assertion or "by design" with no pointer is not a rebuttal.
- One rebuttal attempt per finding per unit. A second upheld rebuttal on the same
  finding = ESCALATE to the orchestrator (user decision); the critic does not loop.
- Bounded re-review on reopen: re-verify only OPEN findings against current code;
  findings no longer applicable are CLOSED with the checkpoint/commit pointer that
  closed them. Already-PASS areas are not re-reviewed (mirrors `roborev job compact`,
  FINDINGS.md Topic C).
- Rebuttals never travel in the chat reply: they live only in the CRITIC.md disk report.

## 5. Extended output format (replaces anchor D's single line only)
## Verdict: PASS | FAIL   — unchanged, reject-by-default, FAIL(unverified) when a
criterion could not be run.
## Issues: numbered, one line each:
`N. [blocker|warn|note] [gate 1-15] [panel: correctness|architecture|security|test-value|lookahead] file:line — finding — disposition: FIX | REBUT-pending | ESCALATE`
Gate numbers must match knowledge/code-quality.md exactly (1 SINGLE RESPONSIBILITY,
2 FLAT LOGIC, 3 ARITY, 4 ERROR HANDLING, 5 NO HARD-CODED CONFIG/NO DUPLICATION,
6 TESTABILITY & LAYERING, 7 STYLE AUTHORITY, 8 SECURITY-AUDIT BEFORE SUPPRESS,
9 SEC, 10 Git-commit provenance, 11 CACHE CORRECTNESS, 12 IDEMPOTENCY,
13 UNICODE/STRING CONTRACT, 14 VERSION/CONTRACT DISCIPLINE, 15 TypeScript compiler
checks). `## Result` stays builder-side and is not redefined here.
## Rebuttals (CRITIC.md only): `N. ACCEPTED|UPHELD — evidence: <quote|command>`.
Chat reply remains Verdict + Issues and nothing else; a clean PASS has an empty
Issues list — never invent nitpicks to seem thorough.

Drop-in draft: four anchored inserts into roster/critic.md, no rule removed, and the
blind / reject-by-default stance untouched.
Gate compliance: gates 1-8 and 11-15 N/A — documentation-only draft, no code, no I/O
boundary, no config value or secret, no lint target, no cache/retryable mutation/
string comparison/version change, and gate 15 N/A because no tsconfig or TS source is
affected (explicit N/A reason permitted by gate 15); gate 9 SEC referenced only as
the critic's existing checklist lane, nothing implemented; gate 10 GIT referenced
only as the existing orchestrator-only rules — this draft run performed no commit or
push and touched only its own two draft files.
