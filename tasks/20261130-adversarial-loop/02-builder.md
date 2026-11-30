# Task 02 (builder) — Draft LOOP-CRITIC.md and LOOP-BUILDER.md

[CONTEXT — read ONLY these, scoped]
- /workspace/multiagent/roster/critic.md (the real critic profile: blind, reject-by-default, gates 1-15, six security checklists, gate-8 zero-day, CRITIC.md disk report)
- /workspace/multiagent/roster/builder.md (the real builder profile: checkpointing, RESULT-LAST, GIT HYGIENE, gate-8 zero-day, self-certification line)
- /workspace/multiagent/knowledge/code-quality.md (the 15 gates — exact wording/numbering; gate 9 SEC and gate 10 git run in critic/orchestrator lanes)
- /workspace/research/adversarial-sdd/FINDINGS.md (topic A adversarial-review techniques; topic C Roborev panels + rebuttal discipline)
- /workspace/multiagent/tasks/20261130-adversarial-loop/00-PLAN.md (the loop + gap 3 and gap 4)

[DELIVERABLE] Write TWO files:
1. /workspace/multiagent/tasks/20261130-adversarial-loop/drafts/LOOP-CRITIC.md
2. /workspace/multiagent/tasks/20261130-adversarial-loop/drafts/LOOP-BUILDER.md
Both are drop-in amendment drafts (written as they would read if merged into the respective roster profiles), not essays.

[LOOP-CRITIC.md CONTENT REQUIRED]
1. Review-panel rubric: the critic runs distinct panels and synthesises ONE Verdict + gate-tagged Issues. Define panels mapped to existing gates ONLY (no new gates):
   - Security panel: gate 9 + the six knowledge/security-checklists + gate-8 zero-day audit (existing — name it, do not redefine).
   - Design/architecture panel: gate 1 single-responsibility, gate 6 layer separation/DI, knowledge/dependency-policy.md (stdlib-first, Postgres-universal) — a "does this drift toward a new dependency or a leaky abstraction?" check.
   - Correctness/contract panel: gates 11 (caching), 12 (idempotency), 13 (unicode), 14 (versioning/pins), 15 (tsc --noEmit blocker).
   - Test-value panel: gate 1 + the boundary-class TDD fixtures (empty/null/single/huge/unicode/race).
   - Lookahead panel: short pass on "what breaks this under load, concurrency, bad input, or the NEXT wave" — the adversarial/attacker persona.
2. Reject-by-default and "judge only against the spec's done criteria + named guidelines" stay; add the anti-churn clause: do NOT flag generic concerns or speculative scope creep that the guidelines do not require (this is the guardrail against overengineering).
3. Cross-model clause: for any review the critic model family must differ from the builder's (anti-sycophancy) — reference it as the orchestrator's dispatch responsibility.
4. Rebuttal handling on the critic side: when the critic receives a builder REBUT-with-evidence, it either accepts it (issue closed, logged) or upholds it with a reason (issue stays FIX/blocker). The critic never silently drops an issue.
5. Extend (draft) the critic's output format so each Issue also carries its panel tag and a FIX|REBUT-pending|ESCALATE disposition. Keep the existing Verdict PASS|FAIL and the CRITIC.md disk-report rule unchanged.

[LOOP-BUILDER.md CONTENT REQUIRED]
1. Rebuttal state machine (the builder side): every critic issue is handled as FIX | REBUT | ESCALATE. FIX = fix it. REBUT = the builder states why the finding is out-of-scope or a false positive, WITH evidence (spec line, gate text, test), never bare assertion; this mirrors gate-8 "suppress only verified false positives with an inline reason". ESCALATE = out of the unit's scope, park for the user. A builder may NOT silence an issue.
2. Per-group checkpoint discipline: when working a task group, checkpoint each group to disk before the next (reuse the existing CHECKPOINTING rule) so the micro-critic always sees a bounded, complete group diff.
3. Reinject intake: when reopened via subagent_reinject with open findings, RESUME from the existing work (existing RESUME rule), fix/rebut each open finding, re-run scoped QA, checkpoint. Never redo completed steps.
4. Confirm the existing hard rules are unchanged: orchestrator-only commits, VERIFY-BEFORE-FIX, patch discipline, RESULT-LAST. Reference them, do not restate whole sections.

[GUARDRAILS — do not break]
- No new gates. No change to the critic's blind/reject-by-default stance. No change to builder git rules.
- Do NOT touch canonical roster files. Write only your two draft files. Targeted content; do not re-emit the real roster files.
- Docs-only.

[DONE CRITERIA — QUALITY]
- Gates for these docs: 1-8,11-15 N/A (documentation-only; name N/A reason). Gate 9 SEC: only referenced, not implemented. Gate 10 GIT: reference existing rules only.
- Gate numbers 1-15 used must EXACTLY match knowledge/code-quality.md. Every panel must map to gates that already exist.
- Consistency with the real roster text (terms: blind, reject-by-default, CRITIC.md, ## Result, reinject, checkpoint).

End each file with one short closing line + ONE gate-compliance line (N/A justification for docs-only). RESULT-LAST: write each file, then close.
