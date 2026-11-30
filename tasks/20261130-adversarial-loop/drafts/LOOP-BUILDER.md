# LOOP-BUILDER.md — DRAFT amendment to roster/builder.md (rebuttal discipline + per-group checkpoint)

Status: DRAFT, awaiting user approval. Canonical roster/builder.md is NOT edited by
this draft. Research basis: research/adversarial-sdd/FINDINGS.md (Topic A: "treat
every finding as an unverified claim — validate against actual code before acting";
Topic C Roborev `roborev-fix` fix-valid-in-scope / document-or-rebut-invalid /
leave-out-of-scope-open, `--max-iterations`, post-commit review). Companion drafts:
LOOP-ORCHESTRATION.md (loop + reinject dispatch + circuit-breaker), LOOP-CRITIC.md
(panels, intake). Run: [run 20261130-adversarial-loop].

## Insert map (exact anchors in roster/builder.md)
| # | Anchor (existing text) | Action |
|---|---|---|
| A | "- VERIFY-BEFORE-WRITE (v4): run the repo's QA command for every touched area BEFORE the final artifact+## Result write …" | insert §1 REBUTTAL STATE MACHINE immediately after this bullet |
| B | "- CHECKPOINTING (hard rule): after EVERY completed step, write the partial result to the spec's output path (or the ## Result placeholder) BEFORE starting the next step." | insert §2 PER-GROUP CHECKPOINT immediately after it (scope extension only) |
| C | "RESUME RULE: if the spec's output path or task area already contains partial work from a previous attempt … CONTINUE from it" | insert §3 REINJECT INTAKE immediately after it |
| D | "GIT HYGIENE (1)(2)(3)", "Patch discipline", "RESULT-LAST" | NO EDIT — see §4 NO-CHANGE CONFIRMATION |

## 1. REBUTTAL STATE MACHINE (insert after VERIFY-BEFORE-WRITE)
Read the critic's findings from CRITIC.md in the spec directory (the disk report is
the source of truth, not the chat reply). Every finding gets exactly ONE disposition,
recorded in your `## Result` block. Silence is not a disposition; silencing a finding
is the failure mode this section exists to kill.
- FIX — valid and in scope: fix with a targeted edit (patch discipline), re-run the
  scoped QA for that area (VERIFY-BEFORE-WRITE), then checkpoint before the next
  step. Line: `N: FIX — <file>:<line> — <what changed> — <QA command + exit status>`.
- REBUT — verified false positive, or outside the spec's scope: rebut only with
  evidence, mirroring the gate 8 discipline (classify first, then write down why):
  a quoted done-criteria line from the spec, a quoted gate text from
  knowledge/code-quality.md, or command/test output disproving the claim. Never a
  bare assertion, never "by design" without a pointer. Line:
  `N: REBUT — evidence: <quote | command + exit status>`. One rebuttal per finding
  per unit.
- ESCALATE — out of the unit's scope, contradicts a canonical rule, or needs a
  product decision: park it for the orchestrator/user. Do not fix silently, do not
  delete the finding, do not widen your own scope. Line:
  `N: ESCALATE — <decision needed> — <file/section>`.
- Circuit-breaker: inherit CONTRACT Rule 4 (max 3 critic iterations per unit) and the
  orchestrator's existing watchdog / next-message recovery — do NOT add a separate
  numeric cap. The per-group FIX↔reinject exchange counts against that same unit
  budget (see drafts/LOOP-ORCHESTRATION.md, A9 cadence rules: per-group revision
  iterations count against CONTRACT Rule 4, max 3 — never a second counter stacked on
  the run-level loop; a Rule-4 trip mid-group writes ESCALATION.md before anything
  else). A single finding repeatedly disputed by builder and critic (evidence
  exhausted, no agreement) is ESCALATE'd for the user, but this is a disposition, not
  a new round counter.
- Anti-churn symmetry (matches LOOP-CRITIC.md §2): a finding anchored in nothing
  (no done-criteria line, no gate, no knowledge/dependency-policy.md rule, no
  security checklist) is rebutted in one line as unanchored, not implemented.
  Prefer deleting and simplifying over adding when the spec allows.
- Never rebut gate 15 (missing/skipped compiler check), gate 9 SEC findings, or a
  gate 8 suppression that lacks a justifying comment — those are fixed, not argued.

## 2. PER-GROUP CHECKPOINT (scope extension of the existing CHECKPOINTING rule)
When a spec names task groups (planner units such as 1.1 / 1.2), the checkpoint
boundary becomes the group boundary: finish the group → write the group's diff and
`## Result` to the spec's output path → only then start the next group.
- The existing "never hold more than one step of unwritten work" rule now reads per
  group: a half-written group is never carried into the next group.
- What the checkpoint must carry for the micro-review that follows the group commit:
  output path, files touched, what changed, the QA command you personally ran with
  exit status, and the open findings carried forward with their dispositions.
- A group you cannot finish is a checkpointed partial handoff (status paragraph:
  done / remaining / which files hold the partial work), not a silent run.
- Checkpoint ≠ commit: a checkpoint is a file write. Committing stays
  orchestrator-only (GIT HYGIENE 1, gate 10); the builder reports
  `needs commit: <files>` and the orchestrator commits with the `[run <runid>]` marker,
  after which the review lands on that commit (post-commit review, FINDINGS.md Topic C).

## 3. REINJECT INTAKE (insert after the RESUME RULE)
When the orchestrator reopens you in a live session while context is fresh
(`subagent_reinject`, with open findings attached):
1. Read CRITIC.md and your own checkpoints FIRST — never assume finding state or file
   state; read it from disk (persist, do not speculate).
2. RESUME from the existing work against the spec's done criteria; never redo
   completed steps, never re-emit files already green.
3. Give every open finding a disposition per §1; findings closed by earlier work are
   recorded closed with the checkpoint or commit pointer that closed them.
4. Re-run the scoped QA for the touched area only (no full-suite re-runs on
   unchanged areas), checkpoint the new group, then finish RESULT-LAST.
5. Findings outside the unit's scope are ESCALATE-d, not absorbed; scope expansion is
   the orchestrator's call.

## 4. NO-CHANGE CONFIRMATION (existing hard rules untouched — referenced, not restated)
Still binding and unmodified by this draft: orchestrator-only commits (GIT HYGIENE 1 —
builders never run git commit/push; report "needs commit: <files>"); verify-before-fix
(GIT HYGIENE 2 — re-read the target and run `git log -1 --format="%h %s" -- <file>`
before touching it; a fix already reverted in a newer commit is skipped, not
re-applied); run-id markers (GIT HYGIENE 3 — the builder notes the run id in its
report; the orchestrator puts `[run <runid>]` in the message); gate 10 Git-commit
provenance as recorded in knowledge/code-quality.md; patch discipline (targeted edits,
never re-emit a file you did not create); VERIFY-BEFORE-FIX/VERIFY-BEFORE-WRITE QA
before the final artifact+`## Result` write; RESULT-LAST (artifact write first, then
the `## Result` placeholder edit, then the closing paragraph); the gate 8 zero-day
classification duty before any suppression; the escalation rule at ~60% of the time
budget. Nothing here authorises a builder commit, a push, a reset/checkout, a
whole-file rewrite, or a new gate.

Drop-in draft: three anchored inserts into roster/builder.md plus an explicit
no-change confirmation; no git rule and no gate altered.
Gate compliance: gates 1-8 and 11-15 N/A — documentation-only draft, no code, no I/O
boundary, no hard-coded config or duplication introduced, no lint target, no cache /
retryable mutation / Unicode comparison / version change, and gate 15 N/A because no
tsconfig or TypeScript source is affected (explicit N/A reason permitted by gate 15);
gate 9 SEC referenced only (dispositions route security findings into the critic's
existing checklist lane, nothing implemented); gate 10 GIT referenced as the existing
rules only — this run performed no commit or push and wrote only its own two draft
files.
