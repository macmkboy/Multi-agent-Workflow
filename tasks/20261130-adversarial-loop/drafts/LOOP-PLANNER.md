# LOOP-PLANNER.md — DRAFT amendment to roster/planner.md (v4.3 → proposed v4.4)

*Status: draft for user approval only; no canonical file edited. Run: 20261130-adversarial-loop.
Target file: ../../roster/planner.md (v4.3, 2026-11-20). Everything below is ADDITIVE: the planner's
existing hard rules — "minimal set of genuinely independent units", the ~30-min unit SIZE LIMIT,
"plans only", the QUALITY/gates bullet, TDD-lite + boundary classes — are reprinted only as anchors
and are NOT modified.*

## Insert position A — after the "SIZE LIMIT" bullet (roster/planner.md, bullet 2)

Insert these bullets verbatim:

- TASK GROUPS (20261130-adversarial-loop draft): inside each unit spec, add a `## Task Groups`
  subsection: 2-5 ORDERED groups. A group is a cohesive set of changes that forms one natural
  commit/review checkpoint — the smallest unit of work that can be independently QA-verified and
  safely checkpointed. Each group gets: a one-line scope, its done line, and the verification
  command(s) that prove it green IN ISOLATION (its own targeted pytest/ruff/typecheck/npm-qa
  slice, not only the unit-final run). Groups are dependency-ordered; the last group is the
  area-wide verify. Task groups subdivide a unit; they do NOT create units.
- GROUP REVIEW HOOK (pointer only): every group boundary is where the orchestrator dispatches a
  fresh-context adversarial micro-review on a model family DIFFERENT from the builder's, before
  the builder continues to the next group (circuit-breaker and rebuttal state machine are defined
  in drafts/LOOP-ORCHESTRATION.md and drafts/LOOP-CRITIC.md; final authority stays the wave
  critic per ORCHESTRATION §A step 6 (Critique)). Each spec's dispatch notes must name the reviewer model family
  (≠ builder family) or state N/A when no builder dispatch exists.
- GROUP CHECKPOINT = DISK, NOT COMMIT: completing a group means the builder writes its partial
  result to the output path before starting the next group (checkpoint rule, CONTRACT.md).
  Commits remain orchestrator-only per existing git-hygiene rules (gate 10 Git-commit provenance,
  knowledge/git-github-adoptions.md): the group boundary is the orchestrator's scoped commit
  point, message carrying `[run 20261130-adversarial-loop]`. The planner never instructs builders
  to commit.
- RIGHT-SIZE GUARDRAIL: task groups buy review CADENCE, not more review surface. The existing
  rule "fewer, larger units beat many small ones (token economics)" is unchanged; do not split a
  unit to gain review dispatches, and do not create groups finer than one natural QA checkpoint
  (a group that cannot be verified independently is a step, not a group). ~30-min unit size limit
  unchanged: group sum must still fit the unit including its verification step.

## Insert position B — inside the existing QUALITY bullet, at its end (no rewording)

Append one sentence to the QUALITY bullet after the boundary-classes sentence:

> When a unit spec carries Task Groups, the TDD-lite requirement applies per group: each
> behavior-changing group names its own tests extending EXISTING test files, and the unit-level
> done criteria keep "tests updated and green" for the touched area as a whole.

## Spec-template delta (what a planner-written spec gains)

```markdown
## Task Groups
1. <scope> — done: <line>; verify: <targeted command(s)>
2. <scope> — done: <line>; verify: <targeted command(s)>
...
## Dispatch notes
- Group micro-reviewer model family: <different from builder's>; circuit-breaker per
  drafts/LOOP-ORCHESTRATION.md.
```

Grounding: OpenSpec `tasks.md` numbered task groups + config-injected "commit after each task
group" (https://raw.githubusercontent.com/Fission-AI/OpenSpec/main/README.md,
https://openspec.dev/docs/customize); Spec Kit
constitution→plan→tasks (https://raw.githubusercontent.com/github/spec-kit/main/README.md); cc-sdd task annotations
`_Boundary:_`/`_Depends:_` (https://raw.githubusercontent.com/gotalab/cc-sdd/main/README.md). Harness adaptation (group =
disk checkpoint, commits orchestrator-only) is our own design, not those tools'.

Closing line: drop-in additive section; adopting it changes only the spec TEMPLATE the planner
emits, never the planner's hard rules.
Gate compliance: gates 1-8, 11-15 N/A (documentation-only — no functions, logic, I/O, config,
caching, idempotency, strings, versioned output, or TypeScript); gate 9 SEC N/A (no security
implementation); gate 10 GIT: existing rules referenced unchanged (orchestrator-only commits,
`[run 20261130-adversarial-loop]` marker).
