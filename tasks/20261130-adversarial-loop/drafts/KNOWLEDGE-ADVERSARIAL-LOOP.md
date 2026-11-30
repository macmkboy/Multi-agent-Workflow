# Adversarial Loop Doctrine (DRAFT knowledge entry — run 20261130-adversarial-loop)

*Status: draft; promotion to knowledge/ requires user approval. One topic, summary + pointers,
per ORCHESTRATION §F. The existing gate set (1-15, knowledge/code-quality.md) is unchanged: this
entry adds CADENCE and STRUCTURE around reviews, never new gates.*

## Definition (one paragraph)

The adversarial loop: spec-first decomposition (planner, SDD/TDD-lite) into independent
~30-min units; each unit spec subdivides into 2-5 task groups; every group boundary triggers a
fresh-context adversarial micro-review by a critic on a DIFFERENT model family than the builder's
(anti-sycophancy), with the builder rebutting per issue (FIX | REBUT-with-evidence | ESCALATE)
before the next group; the wave critic over the 15 gates remains the final gate before any commit,
and commits stay orchestrator-only. Spec is the anchor of review; review is the enforcement
mechanism (inference framing; SDD-tool critique in Sources).

## What this package adds (the four gaps)

1. **Cadence** — per-task-group micro-review + fresh-context reinjection to the same builder
   before the next group; group completion = disk checkpoint, not a commit.
2. **Cross-model separation** — review dispatch must use a model family ≠ builder's.
   Rationale: same-family self-review risks sycophantic agreement — labeled INFERENCE (medium
   confidence in FINDINGS.md; academic sycophancy sources were not fetched).
3. **Gate→panel rubric** — critic reviews in named panels (security, design/architecture,
   correctness/contract, test-value, lookahead), each mapped to existing gates 1-15, synthesised
   into one Verdict. Panelist ≠ main critic: a panel is a critic-to-critic adversarial layer.
4. **Rebuttal state machine** — FIX | REBUT(evidence) | ESCALATE with a circuit-breaker: after
   repeated review rejections on the same group, stop and escalate to the orchestrator/human
   (mirrors cc-sdd's auto-debug pass and Roborev auto-fix loop).

## Guardrails (hard)

- No new gates; gates 1-15 stay the only gate set; critic's blind reject-by-default preserved.
- No new autonomy boundaries: commits orchestrator-only (gate 10 Git-commit provenance,
  knowledge/git-github-adoptions.md); agent hooks like Roborev's post-turn auto-review are cited
  as research, not adopted.
- Unit size limit (~30 min) and "fewer, larger units" unchanged; groups are checkpoints inside
  units, not units.
- Wave critic stays the final gate (ORCHESTRATION §A step 6 — Critique); stdlib-first / Postgres-universal
  (knowledge/dependency-policy.md) is untouched by this doctrine.

## Sources (verified in FINDINGS.md, fetched 2026-11-30)

- OpenSpec (brownfield spec-first; proposal/specs/design/tasks; archive-after-change):
  https://raw.githubusercontent.com/Fission-AI/OpenSpec/main/README.md ·
  https://openspec.dev/docs/cli · https://openspec.dev/docs/quickstart ·
  https://openspec.dev/docs/customize (config-injected commit-after-task-group)
- GitHub Spec Kit (constitution→spec→plan→tasks→implement):
  https://raw.githubusercontent.com/github/spec-kit/main/README.md
- cc-sdd / Kiro lineage (EARS, `_Boundary:_`/`_Depends:_`, per-task independent reviewer):
  https://raw.githubusercontent.com/gotalab/cc-sdd/main/README.md · https://kiro.dev/docs/specs/
- Roborev (fresh-context per-diff review, sub-agent review panels, auto-fix loop):
  https://www.roborev.io/ · https://raw.githubusercontent.com/roborev-dev/roborev/main/README.md ·
  https://www.roborev.io/docs/advanced/subagent-review-panels.md ·
  https://www.roborev.io/docs/agent-hook.md
- Writer/reviewer separation & fresh context; orchestrator pattern:
  https://code.claude.com/docs/en/best-practices ·
  https://www.anthropic.com/research/building-effective-agents
- Spec-as-anchor (SDD-tools critique):
  https://martinfowler.com/articles/exploring-gen-ai/sdd-3-tools.html
- Full grounding: /workspace/research/adversarial-sdd/FINDINGS.md

## Cross-references (pointers only)

../ORCHESTRATION.md · ../CONTRACT.md · roster/critic.md · roster/builder.md · roster/planner.md ·
knowledge/code-quality.md · knowledge/dependency-policy.md · knowledge/git-github-adoptions.md ·
drafts/LOOP-ORCHESTRATION.md · drafts/LOOP-CRITIC.md · drafts/LOOP-BUILDER.md ·
drafts/LOOP-PLANNER.md

Closing line: consolidated doctrine entry; durable home after approval is knowledge/ADVERSARIAL-LOOP.md.
Gate compliance: gates 1-8, 11-15 N/A (documentation-only — no code, I/O, config, cache,
idempotency, string, versioned-output, or TypeScript surface); gate 9 SEC N/A (no security
implementation; cross-model rule is process, not code); gate 10 GIT: existing rules referenced
only, unchanged.
