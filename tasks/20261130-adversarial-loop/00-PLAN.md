# PLAN 20261130-adversarial-loop — Adversarial Review Cadence Upgrade

## Goal
Turn three chat ideas (spec-driven development + adversarial reviews + commit-after-each-task-group with immediate automated review) into concrete, byte-safe draft amendments to this harness's doctrine, without contradicting CONTRACT.md, ORCHESTRATION.md, or knowledge/git-github-adoptions.md. Drafts only; nothing canonical is edited and nothing is committed until the user approves.

## What the harness ALREADY has (do not restate as new)
- Spec-Driven Development: roster/planner.md is explicitly SDD (TDD-lite + boundary classes).
- Adversarial review: roster/critic.md is a blind, reject-by-default reviewer over gates 1–15 + six security checklists + gate-8 zero-day audit; critic-before-push is a hard gate.
- Review guidelines exist: knowledge/code-quality.md (15 gates), knowledge/dependency-policy.md, builder separation-of-concerns.
- Git hygiene: orchestrator-only commits, [run <id>] marker, scoped git add, no blind pull.

## The four genuine gaps this package adds
1. Cadence: adversarial micro-review per TASK GROUP with a fresh-context reinjection to the same builder before the next group (the wave critic stays the final gate).
2. Cross-model separation: any review dispatch must run on a model family different from the builder's (anti-sycophancy).
3. Gate→panel rubric: critic reviews in named panels (security, design/architecture, correctness/contract, test-value, lookahead), each mapped to specific gates, synthesised into one Verdict.
4. Rebuttal state machine: each critic issue is FIX | REBUT(evidence) | ESCALATE; builder fixes or rebuts with proof, never silences (pairs with gate 8).

## Proposed loop (draft target behavior)
```
plan (planner groups unit tasks into task groups, each a commit/review checkpoint)
  └─ for each task group:
       builder implements + CHECKPOINTS to disk            (existing checkpoint rule)
       orchestrator: scoped QA → scoped commit [run <id>:gN]   (orchestrator-only)
       micro-critic: fresh-context review of THAT group's diff   (cross-model vs builder)
          └─ issues classified FIX | REBUT | ESCALATE
       FIX → subagent_reinject(open findings) to the SAME builder, before next group
       REBUT-with-proof accepted → logged, not "fixed" (anti-churn)
       ESCALATE → parked for the user
  └─ end of unit: existing full-wave critic (§A step 6) as the final gate
close-out / merge (existing, unchanged)
```
Circuit-breaker interaction: the existing Rule-4 3-iteration cap governs the whole unit loop; intra-group reinjections count toward that unit cap, not a new infinite loop. Right-size guardrail: micro-review applies to medium/large units only; small/inline units (CONTRACT Rule 0) skip it.

## Package layout (drafts/)
- 01 → LOOP-ORCHESTRATION.md (the loop + diagram + cross-model dispatch rule + circuit-breaker + right-size guardrail)
- 02 → LOOP-CRITIC.md + LOOP-BUILDER.md (review panels & gate map; rebuttal state machine & per-group checkpoint)
- 03 → LOOP-PLANNER.md + KNOWLEDGE-ADVERSARIAL-LOOP.md (task-group structuring; consolidated doctrine + source citations + guardrails)

## Dispatch order
One parallel wave: builders 01, 02, 03 (independent draft files). Then a blind critic over all five drafts (coherence vs CONTRACT/ORCHESTRATION/git-hygiene, gate numbering, reject-by-default preserved, cross-model present). Then orchestrator merges into PROPOSAL.md and reports for approval.

## Done criteria for the whole run
Five draft files on disk under drafts/ that: name exact insert positions relative to the real files; introduce no contradiction with existing rules; keep every existing hard rule intact; cite the research (knowledge/... or FINDINGS.md); and read as drop-in amendment sections, not prose essays.
