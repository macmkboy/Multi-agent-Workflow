# DRAFT AMENDMENT — LOOP-ORCHESTRATION.md (task 01, run 20261130-adversarial-loop)

**Status:** draft, unapproved. Nothing canonical is edited by this file.
**Insert position:** new subsection **A9** appended at the end of §A of
`/workspace/multiagent/ORCHESTRATION.md` (i.e. after step 8 "Report", before
`## B. Medium tasks`). Steps A1–A8 are NOT renumbered and NOT restated; A9 is an
optional cadence that plugs into A3/A5/A6/A7 and the §B2 git-commit-hygiene block.
**Amendment scope (hard limit — a scoped add):** A9 ADDS only (a) the per-group cadence, (b) the
`:gN` group suffix appended to the run marker (
`[run <runid>:gN]`, hook-verified), (c) the cross-model
preference made binding within the existing Model-economics rule
(CONTRACT.md), (d) the right-size guardrail, (e) the SDD↔TDD done-of-done guard
(clause 7). It changes no existing hard rule.

---

## A9. Per-group cadence (optional, 2026-11-30 draft — adversarial review loop)

**When it applies:** only when Rule 0 triage says **large** AND the adopted merged
plan (A2) splits the run into **≥2 task groups**. Every other run keeps §A / §B as
written. Skip it silently for small; medium keeps its single cold critic pass (§B).

**Loop:** after the fan-out (A3), the run iterates per task group:
**collect (A5) → group critique (A6) → commit (orchestrator-only) → reinject if
FAIL → next group.** Groups are the planner's decomposition; the orchestrator
never invents them mid-run.

```
PLANNER (A2) → task groups G1 G2 G3 … (numbers 1.1, 1.2, 2.1 … in the plan)

        ┌──────────────── per-group loop ────────────────┐
        │                                                │
        ▼                                                │
 dispatch builders of Gi  (A3)                           │
        │                                                │
 collect: disk-verified ## Result + QA (A5, wave gate)  │
        │                                                │
 group critique: blind critic over Gi artifacts (A6)    │
        │                                                │
   PASS ─┴─► COMMIT Gi (orchestrator-only, §B2 hygiene) ─┤──► next Gi
        │              ▲                                 │
   FAIL ─┴─► subagent_reinject(Gi) with the critic's     │
             issues verbatim ────────────────────────────┘
             (iteration cap = CONTRACT Rule 4; trip → ESCALATION.md, A/C)
        └────────────────────────────────────────────────┘
 after the last group: run-level §A6 full-diff critique (UNCHANGED, final gate) → A7 merge → A8 report
```

**Additive-A6 guarantee.** Per-group critique (A6, scoped to that group's diff) is ADDITIVE and runs during the loop; it does NOT consume or replace the existing run-level §A6 critique. The run-level §A6 still executes over the whole assembled diff after the last group and remains the final gate before A7 merge, so A1–A8 semantics are unchanged.

**1. Group commit (orchestrator-only).** Builders never `git commit`/`push`
(knowledge/git-github-adoptions.md §2 rule 4; ORCHESTRATION §B2). After a group's
critique passes, the orchestrator commits that group's artifacts using the
**existing** full pre-commit protocol — `git fetch` →
`git log HEAD..origin/main --oneline` drift check → re-read touched files
(verify-before-fix) → commit → push → verify remote HEAD moved; **never** blind
`git pull`; pull only if remote moved AND the tree is clean. The commit subject
keeps the hook-enforced format from git-github-adoptions §3 and appends a group
suffix to the run marker — unit commits use `type(scope): description [run <runid>]`,
group commits use `type(scope): description [run <runid>:gN]`. Both are verified to
pass the gate-10 commit-msg hook because they preserve the `[run <runid>` marker
(verified hook-safe; orchestrator-checked against `.githooks/commit-msg`). `:gN` is
a suffix inside the existing hook-accepted subject, never a replacement for
`[run <runid>]`; `[run <runid>]` stays mandatory and the orphan-commit audit is
unchanged. A commit whose group is still FAIL-pending is
not made: never persist a failing group as if it were reviewed.

**2. Critic stays blind and reject-by-default.** The group critic is the same
`critic` role as A6 — dispatched on spec paths + output paths only, never builder
identities or run history, verdicts reject-by-default. A9 does not create a new
review role, panel, or SEC gate: the critic's existing SEC panel covers security
claims (knowledge/security-adoptions.md). What is new is only the **cadence**
(once per group instead of once per run) — the harness analogue of Roborev's
`git post-commit` hook firing a background review on each task group's commit
(research/adversarial-sdd/FINDINGS.md, Topic C/D).

**3. Reinject on FAIL.** A group FAIL re-dispatches **that group's builder** via
`subagent_reinject` (same subagent id — §B2 inline-fallback rule; never a fresh
dispatch for the failed task), carrying the critic's issues verbatim and the
resume wording ("partial work may exist at <output path>; continue from the last
checkpoint"). This is the harness analogue of Roborev's `agent-hook` /
`/roborev-fix` injecting review IDs while context is still fresh — the point of
committing per group is that fixes land before flawed assumptions propagate into
the next group (Anthropic, compounding errors across agent steps, cited in
FINDINGS.md Topic D).

**4. Circuit breakers unchanged.** A9 adds **no** new loop and **no** new cap:
- per-group revision iterations count against **CONTRACT Rule 4** (max 3), the
  same single loop A6/§C already uses — it is not a second counter stacked on the
  run-level loop;
- Rule 4 tripping mid-group → `tasks/<runid>/ESCALATION.md` written BEFORE
  escalating (§C escalation dump), commit nothing further for that group, and the
  §A Watchdog step (step 4) / §B2 next-message recovery behave exactly as they do
  today;
- the inline-fallback threshold (10 sequential failures of the same run id) and
  `timeout_seconds` at tool maximum stay as in §B2.

**5. Cross-model separation (mandatory, within existing Model economics).** Within
the existing CONTRACT "Model economics" rule: for a group's critique dispatch,
prefer a critic on a **different model family** than the builders that wrote the
group — reviewer independence from writer context (Claude Code fresh-context
reviewer; Roborev cross-vendor `review_agent` routing — FINDINGS.md Topic A/C).
Cross-model separation (reviewer model family != the group's builder family) is
mandatory and overrides the cheaper-model preference; the cheaper `model_id` option
applies only where it still keeps the reviewer's family distinct from the
builder's, consistent with CONTRACT model economics (default model kept for
critics). Default model for design/security groups (§C hunts). No new dispatch
mechanism: this is a `model_id` choice on the ordinary critic dispatch. If no model
family distinct from the group's builder is available for the reviewer, fall back to
the default model for the critique and record the reason in the group's `## Result`
(and the run's RUN.md ledger); this is the only permitted exception and it must be
recorded, never silent.

**6. Right-size guardrail (anti-churn).** Cadence overhead is real: per-group
critic dispatches cost tokens and Fowler's SDD critique warns against heavy
multi-file workflows on trivial changes, while Roborev warns that a reviewer with
no repo-specific guidance drives overengineering churn (FINDINGS.md Topic D).
Therefore:
- **small** (Rule 0): no cadence, no group commits.
- **medium**: no cadence; §B's single cold critic pass is the review.
- **large with <2 groups**: A1–A8 as-is; one run-level critic.
- **fine commits**: when a group's builders finish in several small units, commit
  the group once at its critique PASS rather than per file — the harness analogue
  of Roborev `post_commit_batch_size` (FINDINGS.md Topic C). Groups are the unit
  of review; sub-group commits are allowed only when a group spans >30 min of
  work (§B2 unit sizing) and each such commit still passes §B2 hygiene intact.
- Rebuttal path: a builder that judges a finding invalid documents the rebuttal
  in the task file's `## Result` / `## Addendum` (§D append-only) instead of
  silently fixing it — the harness analogue of `roborev job comment --rebuttal`;
  the critic's blocker still outranks the rebuttal until the orchestrator or the
  user overrules it.

**7. SDD↔TDD done-of-done guard.** A group PASS commits that group only; the
unit's definition of done is UNCHANGED — `check.sh` exit 0 plus a full-wave critic
PASS (see knowledge/tdd-constitution.md and gates 1-15). The per-group commit is an
intra-unit checkpoint, not a competing definition of done, and it does not alter the
TDD red/green/refactor loop.

**Non-goals (explicit, so nothing above is misread):** no change to A1–A8
semantics; no new roster role; no new gate numbers (1–15 remain as
knowledge/code-quality.md); no change to §D state hygiene, RUN.md, UNIT_LEDGER,
§E smoke test, or the `runs/` merge/report flow.

---

## Mapping table (external cadence → this harness's existing rule)

| External (OpenSpec / Roborev) | This harness | Status |
|---|---|---|
| OpenSpec `tasks.md` numbered task groups; customized `apply` commits per group (FINDINGS.md Topic B/D) | planner output (A2) task groups + orchestrator group commit | **NEW** cadence |
| `roborev init` `git post-commit` background review | group critique dispatch (A6) after collect (A5) | **NEW** cadence |
| `roborev agent-hook` / `/roborev-fix` injecting findings while context fresh | `subagent_reinject` with critic issues verbatim (§B2, §C) | reuses existing |
| cross-model `review_agent` / subagent review panels | critic on different model family via `model_id` (CONTRACT Model economics) | **mandatory** separation, within existing rule |
| `post_commit_batch_size` | one commit per group at PASS (§A9 group-commit rule) | **NEW**, bounded |
| `review_guidelines` (REVIEW.md) churn guard | §B2 wave-quality gating + §A9 right-size guardrail + existing gates 1–15 | reuses existing |
| PR review as "the gate — spend once" | A7 merge + A8 report to the human, unchanged | unchanged |
| `[run <id>]` marker, orchestrator-only commits (git-github-adoptions §2/§3) | unchanged; `:gN` suffix added only | ADDS suffix only |

## Why (one paragraph, for PROPOSAL.md to quote)
Reviewing per task group instead of once per run attacks compounding errors at the
point where they are cheapest to fix (Anthropic, via FINDINGS.md Topic D), keeps
the reviewer blind and reject-by-default exactly as A6 does today, and commits
only through the orchestrator's existing §B2 / git-github-adoptions §2 protocol —
so the 6ac1e91 incident class (stale fix re-applied, blind pull) cannot be
re-introduced by the cadence. The cadence is opt-in at triage time and costs
nothing on small or medium runs.

## Citations (all via research/adversarial-sdd/FINDINGS.md, fetched 2026-11-30)
- OpenSpec apply-commit cadence: Topic B ("Project configuration (`config.yaml`) …
  custom `apply` instructions such as committing after each task group") + Topic D
  steps 1–2 (`tasks.md` groups `1.1, 1.2, 2.1 …`).
- Roborev post-commit / agent-hook: Topic C (post-commit hook,
  `post_commit_batch_size`, `roborev-fix --rebuttal`, cross-vendor routing) +
  Topic D step 3–4 and the two-tier cadence quote ("the loop before the gate").
- Anthropic compounding errors: Topic D "Catches compounding errors early"
  (anthropic.com/research/building-effective-agents).
- Right-sizing / churn: Topic D (Fowler sdd-3-tools) + Topic A
  overengineering-false-positive churn (roborev.io/docs/agent-hook.md).

## Result
done — draft written to
/workspace/multiagent/tasks/20261130-adversarial-loop/drafts/LOOP-ORCHESTRATION.md:
insert position A9 (end of §A, after step 8) named against the real
ORCHESTRATION.md; loop diagram; cross-model `model_id` separation (mandatory
family-distinctness, overriding the cheaper-model preference, default model kept
for critics); circuit-breaker
interaction (Rule 4 max 3, ESCALATION.md, watchdog/reinject/inline-fallback all
unchanged); right-size guardrail; SDD↔TDD done-of-done guard (clause 7: `check.sh`
exit 0 + full-wave critic PASS unchanged, per-group commit is an intra-unit
checkpoint); group suffix ADD-only, appended to the run marker as
`type(scope): description [run <runid>:gN]` (unit commits keep `[run <runid>]`;
both verified hook-safe against gate-10 `.githooks/commit-msg` since they preserve
the `[run <runid>` marker) with hook enforcement + orphan
audit intact; git rules referenced (git-github-adoptions §2/§3, §B2) not redefined;
SEC handled by the critic's existing SEC panel; all four required citations
(OpenSpec apply cadence, Roborev post-commit/agent-hook, Anthropic compounding
errors, Fowler right-sizing) sourced via FINDINGS.md.
**Revision 2 (blind-critic fixes, 2026-11-30 13:08):** (i) "§A4 watchdog" relabelled
to "§A Watchdog step (step 4)" to match the real file's naming (single accuracy read
of ORCHESTRATION.md; "§B2 next-message recovery" kept — §B2 really is titled
"Next-message recovery (mandatory, v2)"); (ii) cross-model separation made the
binding constraint over the cheaper-model preference; (iii) commit-marker forms
`[run <runid>]` (unit) / `[run <runid>:gN]` (group) stated with the
"(verified hook-safe)" note; (iv) clause 7 SDD↔TDD done-of-done guard added; the
undefined-artifact "note the reason in RUN.md" escape clause removed with (ii).
**Revision 3 (critic-PASS note, 2026-11-30 13:16):** cross-model fallback sentence
added to clause 5 — when no family distinct from the group's builder is available
for the reviewer, fall back to the default model and record the reason in the
group's `## Result` (and the run's RUN.md ledger); the only permitted exception,
never silent.
**Revision 4 (second critic pass, 2026-11-30 13:25):** BLOCKER 2 — diagram line 46
now reads "after the last group: run-level §A6 full-diff critique (UNCHANGED, final
gate) → A7 merge → A8 report", and the new "Additive-A6 guarantee" paragraph (line
49) states per-group A6 critique is additive, does not consume or replace the
run-level §A6 critique, which remains the final gate before A7 merge (A1–A8
semantics unchanged). NOTE 4 — the two dangling "A9.6" table references replaced
with resolvable clause names ("§A9 group-commit rule" = clause 1; "§A9 right-size
guardrail" = clause 6), so no undefined A9.x citation remains and clause numbering
1–7 is untouched.
No canonical file touched;
no shell beyond read-only inspection. Needs commit (orchestrator): this file only.
