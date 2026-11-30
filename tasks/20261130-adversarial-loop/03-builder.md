# Task 03 (builder) — Draft LOOP-PLANNER.md and KNOWLEDGE-ADVERSARIAL-LOOP.md

[CONTEXT — read ONLY these, scoped]
- /workspace/multiagent/roster/planner.md (the real planner profile: already explicit Spec-Driven Development, TDD-lite, boundary classes, 15-gate done criteria, unit size limit ~30 min, "plans only")
- /workspace/multiagent/knowledge/code-quality.md (15 gates — exact numbering)
- /workspace/multiagent/knowledge/dependency-policy.md (stdlib-first, Postgres-universal)
- /workspace/research/adversarial-sdd/FINDINGS.md (topic B OpenSpec/Spec Kit/Kiro/cc-sdd with the full SDD flow and citations; topic D combined pattern)
- /workspace/multiagent/tasks/20261130-adversarial-loop/00-PLAN.md (loop + gap 1 and gap 4)

[DELIVERABLE] Write TWO files:
1. /workspace/multiagent/tasks/20261130-adversarial-loop/drafts/LOOP-PLANNER.md
2. /workspace/multiagent/tasks/20261130-adversarial-loop/drafts/KNOWLEDGE-ADVERSARIAL-LOOP.md
Drop-in amendment draft and a durable knowledge entry respectively.

[LOOP-PLANNER.md CONTENT REQUIRED]
1. Task-group structuring: keep the planner's "minimal set of genuinely independent units" and ~30-min unit size limit UNCHANGED. ADD that within each unit spec, the planner lists a "## Task Groups" subsection: 2-5 ordered groups, each a natural commit/review checkpoint (cohesive set of changes), each with its own mini done-criteria derived from the unit's gates. The group is what the orchestrator commits as `[run <id>:gN]` and what the micro-critic reviews (see LOOP-ORCHESTRATION.md).
2. A rule that groups must be independently QA-able (each group can be scoped-verified alone) so the per-group commit/checkpoint is safe.
3. Right-size note: a unit may have ONE task group (no intra-wave checkpoint) when it is small; multiple groups only when the unit is medium/large. Reference CONTRACT Rule 0.
4. Do NOT change the planner's "plans only — never implements" rule or its SDD/TDD-lite section; only ADD the task-group structure. Reference the SDD lineage (OpenSpec grouped tasks.md; GitHub Spec Kit /tasks; Kiro requirements→design→tasks) briefly.

[KNOWLEDGE-ADVERSARIAL-LOOP.md CONTENT REQUIRED] (this is a durable knowledge/ entry: summary + pointers, SHORT, not a dump)
1. One-paragraph definition: SDD gives a verified plan; adversarial review attacks each step; per-task-group commits create checkpoints; automated review after each group catches compounding errors while the agent's context is warm.
2. The four harness gaps being closed (cadence, cross-model separation, gate→panel rubric, rebuttal state machine) — one line each.
3. Guardrails: review_guidelines already exist (15 gates + dependency-policy + separation-of-concerns) so the reviewer does not overengineer; SDD cadence is right-sized (skip for small/inline); cross-model separation counters sycophancy; rebuttal state machine counters rubber-stamping AND blind fixing, paired with gate-8.
4. Sources with URLs pulled from FINDINGS.md: OpenSpec (github.com/Fission-AI/OpenSpec, openspec.dev/docs/customize), GitHub Spec Kit, Kiro, cc-sdd (github.com/gotalab/cc-sdd), Roborev (roborev.io, github.com/roborev-dev/roborev), Anthropic building-effective-agents, Claude Code best-practices, Martin Fowler SDD critique (martinfowler.com/articles/exploring-gen-ai/sdd-3-tools.html). Mark anything inference-grade as such.
5. Cross-references (pointers only): ../ORCHESTRATION.md, roster/critic.md, roster/builder.md, roster/planner.md, knowledge/code-quality.md, knowledge/dependency-policy.md, knowledge/git-github-adoptions.md.

[GUARDRAILS — do not break]
- No new gates; do not change the planner's existing hard rules. No change to SDD/TDD-lite text beyond adding task-group structure.
- Do NOT touch canonical files. Write only your two draft files. Targeted content; do not re-emit the real roster/knowledge files.
- Docs-only. Keep KNOWLEDGE entry SHORT (summary + pointers), per ORCHESTRATION §F.

[DONE CRITERIA — QUALITY]
- Gates 1-8,11-15 N/A (documentation-only; name reason). Gate 9 SEC: N/A (no security implementation). Gate 10 GIT: reference existing rules only.
- Gate numbers must match code-quality.md. Sources must be real URLs from FINDINGS.md; inferences labeled.
- Consistency: terms match the real planner/knowledge files.

End each file with one short closing line + ONE gate-compliance line (N/A justification). RESULT-LAST: write each file, then close.
