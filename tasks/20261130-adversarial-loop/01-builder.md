# Task 01 (builder) — Draft LOOP-ORCHESTRATION.md

[CONTEXT — read ONLY these, scoped]
- /workspace/multiagent/ORCHESTRATION.md (the real protocol; you are proposing an amendment to section A)
- /workspace/multiagent/CONTRACT.md (Rule 0 triage sizes, Rule 4 iteration cap)
- /workspace/multiagent/knowledge/git-github-adoptions.md (§2 GIT-HYGIENE, §4 parallel-session playbook, orchestrator-only commits, [run <id>] marker)
- /workspace/research/adversarial-sdd/FINDINGS.md (topic D + the OpenSpec/Roborev cadence, for citations)
- /workspace/multiagent/tasks/20261130-adversarial-loop/00-PLAN.md (the loop diagram and the four gaps)

[DELIVERABLE] Write ONE file:
/workspace/multiagent/tasks/20261130-adversarial-loop/drafts/LOOP-ORCHESTRATION.md
It is a drop-in amendment draft for ORCHESTRATION.md, written as it would read if inserted (not a discussion of whether to insert).

[CONTENT REQUIRED]
1. A new section titled "## A.2 Per-Task-Group Adversarial Checkpoint" that slots between §A step 5 (Dispatch) and step 6 (Critique). It must state: within a unit, the planner groups that unit's tasks into task groups (see LOOP-PLANNER.md); after a builder checkpoints a group to disk, the orchestrator runs scoped QA + a scoped commit `type(scope): ... [run <runid>:gN]`, then dispatches a micro-critic over that group's diff only.
2. The micro-critic dispatch rule: fresh context (reads only the group's diff + its spec), and cross-model separation (micro-critic model family != the builder's model family) — state this as a hard rule.
3. Finding handling: each issue is FIX | REBUT(evidence) | ESCALATE. FIX → `subagent_reinject` the open findings back to the SAME builder before the next group. REBUT with proof is accepted and logged, not "fixed". ESCALATE is parked for the user. Point to LOOP-CRITIC.md / LOOP-BUILDER.md for the detail.
4. Circuit-breaker interaction: the existing Rule-4 3-iteration cap governs the unit; intra-group reinjections count toward that unit cap, never a new loop.
5. The existing §A step 6 full-wave critic remains the final gate before merge/push; the micro-review supplements it, it does not replace it.
6. Right-size guardrail (hard): micro-review applies only to medium/large units; small/inline units (CONTRACT Rule 0) skip it. Cite the anti-overengineering concern (Fowler critique of SDD, and the Roborev "review_guidelines required or it churns" note) — reference FINDINGS.md and knowledge/code-quality.md as the guidelines.
7. A short ASCII diagram of the loop (copy the shape from 00-PLAN.md).

[GUARDRAILS — do not break]
- Do NOT alter orchestrator-only commits, no-blind-pull, scoped git add, or [run <id>] rules; your commit format only ADDS the `:gN` group suffix.
- Do NOT touch canonical files. Write only your one draft file. Targeted content; do not re-emit the whole ORCHESTRATION.md.
- Docs-only: no code, no shell commands beyond illustrating the commit message.

[DONE CRITERIA — QUALITY (docs-only)]
- Gates 1-8, 11-15: N/A (documentation-only; name a N/A reason). Gate 9 SEC: N/A unless a security claim is made (it should reference the critic's existing SEC panel, not add a new one). Gate 10 GIT: your amendment must reference existing GIT-HYGIENE rules, not redefine them.
- Consistency: every term used must match the real files (critic, builder, run id, scoped add, reinject). No invented rules that conflict with CONTRACT/ORCHESTRATION.
- Cite at least: OpenSpec apply-commit cadence, Roborev post-commit/agent-hook, Anthropic compounding-errors — via knowledge/... or FINDINGS.md.

End with one short paragraph + ONE gate-compliance line (state N/A justification for docs-only). RESULT-LAST: write the file first, then the closing line.
