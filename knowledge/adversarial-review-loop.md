# Adversarial Review Cadence — doctrine (adopted 2026-11-30)

Summary + pointers (ORCHESTRATION §F). The existing gate set (1-15, `knowledge/code-quality.md`) is unchanged: this adds CADENCE and STRUCTURE around reviews, never new gates. Adopted via run `20261130-adversarial-loop` (critic PASS); wired into `ORCHESTRATION.md` §A9 and roster `builder` / `planner` / `critic` (v6).

## Definition

Spec-first decomposition (planner, SDD/TDD-lite) into independent ~30-min units; each unit spec subdivides into 2-5 task groups; every group boundary triggers a fresh-context adversarial micro-review by a critic on a DIFFERENT model family than the builder's (anti-sycophancy), with the builder rebutting per issue (FIX | REBUT-with-evidence | ESCALATE) before the next group. The wave critic over the 15 gates remains the final gate before any commit, and commits stay orchestrator-only. Spec is the anchor of review; review is the enforcement mechanism.

## What it adds (four gaps closed)

1. **Cadence** — per-task-group micro-review + fresh-context reinjection to the same builder before the next group; group completion is a disk checkpoint, not a commit.
2. **Cross-model separation** — a review dispatch uses a model family ≠ the builder's. Rationale (INFERENCE, medium confidence; academic sycophancy sources not fetched): same-family self-review risks sycophantic agreement.
3. **Gate→panel rubric** — the critic reviews in named panels (security, design/architecture, correctness/contract, test-value, lookahead), each mapped only to existing gates 1-15, synthesised into one Verdict.
4. **Rebuttal state machine** — FIX | REBUT(evidence) | ESCALATE, inheriting CONTRACT Rule 4 (max 3 iterations per unit); repeated unresolved findings escalate, never silently dropped.

## Guardrails (hard)

- No new gates; gates 1-15 stay the only gate set; the critic's blind reject-by-default stance is preserved.
- No new autonomy boundaries: commits stay orchestrator-only (gate 10 Git-commit provenance, `knowledge/git-github-adoptions.md`); agent hooks like Roborev's post-commit auto-review are cited as research, not adopted.
- Unit size limit (~30 min) and "fewer, larger units" unchanged; task groups are checkpoints inside units, not units.
- The wave critic stays the final gate (ORCHESTRATION §A step 6 — Critique); stdlib-first / Postgres-universal (`knowledge/dependency-policy.md`) is untouched.
- Per-group commits use the existing `[run <runid>]` format with an appended `:gN` group suffix (verified hook-safe against `.githooks/commit-msg`).

## Wired into

- `ORCHESTRATION.md` §A9 — Per-group adversarial checkpoint (cadence, group commit, circuit breakers, cross-model, right-size guardrail, SDD↔TDD done-of-done guard).
- `roster/critic.md` — REVIEW PANELS (v6) + Rebuttal intake.
- `roster/builder.md` — TASK-GROUP CHECKPOINT (v6) + REVIEW-INTAKE FIX/REBUT/ESCALATE (v6).
- `roster/planner.md` — TASK GROUPS (v6) + Task Groups & TDD-lite (v6).

## Sources (verified in FINDINGS.md, fetched 2026-11-30)

- OpenSpec (brownfield spec-first; proposal/specs/design/tasks; archive-after-change): https://raw.githubusercontent.com/Fission-AI/OpenSpec/main/README.md · https://openspec.dev/docs/cli · https://openspec.dev/docs/quickstart · https://openspec.dev/docs/customize (config-injected commit-after-task-group)
- GitHub Spec Kit (constitution→spec→plan→tasks→implement): https://raw.githubusercontent.com/github/spec-kit/main/README.md
- cc-sdd / Kiro lineage (EARS, `_Boundary:_`/`_Depends:_`, per-task independent reviewer): https://raw.githubusercontent.com/gotalab/cc-sdd/main/README.md · https://kiro.dev/docs/specs/
- Roborev (fresh-context per-diff review, sub-agent review panels, auto-fix loop): https://www.roborev.io/ · https://raw.githubusercontent.com/roborev-dev/roborev/main/README.md · https://www.roborev.io/docs/advanced/subagent-review-panels.md · https://www.roborev.io/docs/agent-hook.md
- Writer/reviewer separation & fresh context; orchestrator pattern: https://code.claude.com/docs/en/best-practices · https://www.anthropic.com/research/building-effective-agents
- Spec-as-anchor (SDD-tools critique): https://martinfowler.com/articles/exploring-gen-ai/sdd-3-tools.html
- Full grounding: `/workspace/research/adversarial-sdd/FINDINGS.md`

## Cross-references (pointers only)

`../ORCHESTRATION.md` §A9 · `../CONTRACT.md` Rule 4 · `roster/critic.md` · `roster/builder.md` · `roster/planner.md` · `knowledge/code-quality.md` · `knowledge/dependency-policy.md` · `knowledge/git-github-adoptions.md` · `knowledge/tdd-constitution.md`
