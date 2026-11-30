# ORCHESTRATION — Run Protocol

The main chat assistant is the orchestrator. It never delegates orchestration
decisions; workers execute bounded tasks and report results.

## A. Standard run (large tasks)

1. **Triage** — print the triage block (CONTRACT.md Rule 0).
2. **Plan** — either plan directly or dispatch a `planner` sub-agent. The plan is
   task files: `tasks/<runid>/<NN>-<role>.md`. `<runid>` = `YYYYMMDD-HHMM-<slug>`.
   Each task file is SELF-CONTAINED: a sub-agent will read only that file.
   **No-anchoring amendment (2026-10-11)**: for a LARGE / multi-unit feature the
   orchestrator must NEVER do all the planning itself — always dispatch a
   `planner`. The FINAL ADOPTED PLAN = the orchestrator's own plan MERGED with the
   planner's independent plan (the orchestrator holds the final decision above the
   planner's). NO ANCHORING: the orchestrator's own plan is NEVER shared with the
   planner — the planner's task carries ONLY the goal + verified codebase FACTS +
   standing constraints (facts ≠ design decisions). The merge happens AFTER the
   planner returns, orchestrator-side; the adopted merged plan is written to the
   run dir BEFORE builders dispatch.
3. **Fan out** — dispatch builders in parallel (one `subagent_dispatch` call per
   unit, issued in a single block). Each dispatch gets:
   - `task`: "Read /workspace/multiagent/tasks/<runid>/<file>.md, execute it
     exactly, write your output where the spec says, REPLACE the ## Result
     placeholder in the file with your actual result."
   - `agent`: the profile name for its role (builder / critic / researcher /
     planner / merger — see PROFILES.md). Do NOT pass `system_prompt`.
   - `tools`: only what the role needs
   - `label`: `<runid>:<role>-<NN>`
   - Concurrency: ≤3 parallel by default (raise only with user consent; global cap 16).
   - While dispatching, append one line per dispatch to `tasks/<runid>/RUN.md`:
     `timestamp · label · subagent id · status`. Retries get new lines. The run
     must be reconstructable from RUN.md alone (observability / audit trail).
   - Tournament units (CONTRACT Rule 2): dispatch 2–3 variant builders for the
     SAME unit, deliberately different approaches.
4. **Watchdog (mandatory, v3)** — immediately after the last dispatch of a
   wave, schedule a one-shot `llm` job (`schedule_job`, `schedule_type: once`,
   name `watchdog-<runid>-<wave>`) to fire at (longest unit's timeout_seconds)
   + 5 min, minimum +15 min. The prompt must be SELF-CONTAINED (the job runs
   in a fresh turn): run id, `tasks/<runid>/` paths, instruction to read
   RUN.md + every task file's `## Result` + CHECK OUTPUT FILES on disk
   (SUCCEEDED ≠ done), then:
   - dispatched-but-unfinished unit → DO NOT attempt `subagent_dispatch`:
     headless runs (cron / workflow) are hard-blocked by the no_recursion
     guard ("run the work inline instead" — verified live 20260907-1630-
     watchdog-test, ERR-20260907-002). Instead: append findings to RUN.md
     (which units are cut off, what's missing on disk) and post a short
     notification to the user, so the next interactive message triggers
     next-message recovery (§B2) — THAT path re-dispatches ONCE with resume
     wording: "partial work may exist at <output path>; read it, continue
     from the last checkpoint, never redo completed steps". Optionally
     schedule one more watchdog +15 min as a second reminder.
   - unit still actively working (fresh RUN.md timestamps) → do nothing,
     schedule one more watchdog check +15 min;
   - all units done (disk-verified) → append final status to RUN.md and stop;
   - a unit already re-dispatched once (by interactive recovery) and failed
     again → escalate to the user, do not loop.
   Record the job name in RUN.md. One-shot jobs self-expire — no cleanup.
5. **Collect** — read each task file's `## Result`, but verify the ARTIFACT, not
   the report: `ls` + `grep -c` the files, apply the anti-vacuous-test check for any
   test-suite deliverable, and where report and disk disagree the disk wins and the
   report is void (see knowledge/subagent-dispatch-protocol.md §§4, 7). Blocked/failed
   units are re-dispatched once with the failure appended; second failure = escalate.
5b. **Done-gate (hard, 2026-11-30)** — for any code unit, run the repo's
   `bash scripts/check.sh` yourself before treating it as collected. The gate's exit-0
   line IS the unit's done criterion (AGENTS.md "Definition of done"); a green report
   against a red gate is a failed unit. Also read the diff to confirm the gate script and
   existing assertions were not relaxed to get there. Commit only on a green gate; push
   only after the critic PASS.

6. **Critique** — dispatch a `critic` blind: give it the spec paths + output paths,
   never builder identities or the run history. In tournament units the critic
   ranks the variants side by side and names a winner.
7. **Merge** — `merger` (or the orchestrator for small merges) combines into
   `runs/<runid>-final.md` and applies the critic's blockers first.
8. **Report** — to the user: what ran, what the critic said, where the output is.
   Restate actual verification performed. Before reporting, apply the self-rating
   gate (CONTRACT Rule 3): rate the merged result 1–10 against the goal; a "no"
   means fix it first, don't report yet.

### A9. Per-group adversarial checkpoint (v6, 2026-11-30)

**When it applies:** only when Rule 0 triage says **large** AND the adopted merged plan (A2) splits the run into **≥2 task groups**. Every other run keeps §A / §B as written. Skip it silently for small; medium keeps its single cold critic pass (§B).

**Loop:** after the fan-out (A3), the run iterates per task group: **collect (A5) → group critique (A6) → commit (orchestrator-only) → reinject if FAIL → next group.** Groups are the planner's decomposition (roster/planner.md TASK GROUPS); the orchestrator never invents them mid-run.

```
PLANNER (A2) → task groups G1 G2 G3 … (numbers 1.1, 1.2, 2.1 … in the plan)

 dispatch builders of Gi  (A3)
        │
 collect: disk-verified ## Result + QA (A5, wave gate)
        │
 group critique: blind critic over Gi artifacts (A6)
        │
   PASS ─┴─► COMMIT Gi (orchestrator-only, §B2 hygiene) ─┤──► next Gi
        │              ▲                                 │
   FAIL ─┴─► subagent_reinject(Gi) with the critic's     │
             issues verbatim ────────────────────────────┘
             (iteration cap = CONTRACT Rule 4; trip → ESCALATION.md, §C)

 after the last group: run-level §A6 full-diff critique (UNCHANGED, final gate) → A7 merge → A8 report
```

**Additive-A6 guarantee.** Per-group critique (A6, scoped to that group's diff) is ADDITIVE and runs during the loop; it does NOT consume or replace the existing run-level §A6 critique. The run-level §A6 still executes over the whole assembled diff after the last group and remains the final gate before A7 merge, so A1–A8 semantics are unchanged.

**1. Group commit (orchestrator-only).** Builders never `git commit`/`push` (knowledge/git-github-adoptions.md §2 rule 4; ORCHESTRATION §B2). After a group's critique passes, the orchestrator commits that group's artifacts using the **existing** full pre-commit protocol — `git fetch` → `git log HEAD..origin/main --oneline` drift check → re-read touched files (verify-before-fix) → commit → push → verify remote HEAD moved; **never** blind `git pull`; pull only if remote moved AND the tree is clean. The commit subject keeps the hook-enforced format from git-github-adoptions §3 and appends a group suffix to the run marker — unit commits use `type(scope): description [run <runid>]`, group commits use `type(scope): description [run <runid>:gN]`. Both are verified to pass the gate-10 commit-msg hook because they preserve the `[run <runid>` marker (verified hook-safe; orchestrator-checked against `.githooks/commit-msg`). `:gN` is a suffix inside the existing hook-accepted subject, never a replacement for `[run <runid>]`; `[run <runid>]` stays mandatory and the orphan-commit audit is unchanged. A commit whose group is still FAIL-pending is not made: never persist a failing group as if it were reviewed.

**2. Critic stays blind and reject-by-default.** The group critic is the same `critic` role as A6 — dispatched on spec paths + output paths only, never builder identities or run history, verdicts reject-by-default. A9 does not create a new review role, panel, or SEC gate: the critic's existing SEC panel covers security claims (knowledge/security-adoptions.md). What is new is only the **cadence** (once per group instead of once per run) — the harness analogue of Roborev's `git post-commit` hook firing a background review on each task group's commit (research/adversarial-sdd/FINDINGS.md, Topic C/D).

**3. Reinject on FAIL.** A group FAIL re-dispatches **that group's builder** via `subagent_reinject` (same subagent id — §B2 inline-fallback rule; never a fresh dispatch for the failed task), carrying the critic's issues verbatim and the resume wording ("partial work may exist at <output path>; continue from the last checkpoint"). This is the harness analogue of Roborev's `agent-hook` / `/roborev-fix` injecting review IDs while context is still fresh — the point of committing per group is that fixes land before flawed assumptions propagate into the next group (Anthropic, compounding errors across agent steps, cited in FINDINGS.md Topic D).

**4. Circuit breakers unchanged.** A9 adds **no** new loop and **no** new cap:
- per-group revision iterations count against **CONTRACT Rule 4** (max 3), the same single loop A6/§C already uses — it is not a second counter stacked on the run-level loop;
- Rule 4 tripping mid-group → `tasks/<runid>/ESCALATION.md` written BEFORE escalating (§C escalation dump), commit nothing further for that group, and the §A Watchdog step (step 4) / §B2 next-message recovery behave exactly as they do today;
- the inline-fallback threshold (10 sequential failures of the same run id) and `timeout_seconds` at tool maximum stay as in §B2.

**5. Cross-model separation (mandatory, within existing Model economics).** Within the existing CONTRACT "Model economics" rule: for a group's critique dispatch, prefer a critic on a **different model family** than the builders that wrote the group — reviewer independence from writer context (Claude Code fresh-context reviewer; Roborev cross-vendor `review_agent` routing — FINDINGS.md Topic A/C). Cross-model separation (reviewer model family != the group's builder family) is mandatory and overrides the cheaper-model preference; the cheaper `model_id` option applies only where it still keeps the reviewer's family distinct from the builder's, consistent with CONTRACT model economics (default model kept for critics). Default model for design/security groups (§C hunts). No new dispatch mechanism: this is a `model_id` choice on the ordinary critic dispatch. If no model family distinct from the group's builder is available for the reviewer, fall back to the default model for the critique and record the reason in the group's `## Result` (and the run's RUN.md ledger); this is the only permitted exception and it must be recorded, never silent.

**6. Right-size guardrail (anti-churn).** Cadence overhead is real: per-group critic dispatches cost tokens and Fowler's SDD critique warns against heavy multi-file workflows on trivial changes, while Roborev warns that a reviewer with no repo-specific guidance drives overengineering churn (FINDINGS.md Topic D). Therefore:
- **small** (Rule 0): no cadence, no group commits.
- **medium**: no cadence; §B's single cold critic pass is the review.
- **large with <2 groups**: A1–A8 as-is; one run-level critic.
- **fine commits**: when a group's builders finish in several small units, commit the group once at its critique PASS rather than per file — the harness analogue of Roborev `post_commit_batch_size` (FINDINGS.md Topic C). Groups are the unit of review; sub-group commits are allowed only when a group spans >30 min of work (§B2 unit sizing) and each such commit still passes §B2 hygiene intact.
- Rebuttal path: a builder that judges a finding invalid documents the rebuttal in the task file's `## Result` / `## Addendum` (§D append-only) instead of silently fixing it — the harness analogue of `roborev job comment --rebuttal`; the critic's blocker still outranks the rebuttal until the orchestrator or the user overrules it.

**7. SDD↔TDD done-of-done guard.** A group PASS commits that group only; the unit's definition of done is UNCHANGED — `check.sh` exit 0 plus a full-wave critic PASS (see knowledge/tdd-constitution.md and gates 1-15). The per-group commit is an intra-unit checkpoint, not a competing definition of done, and it does not alter the TDD red/green/refactor loop.

**Non-goals (explicit):** no change to A1–A8 semantics; no new roster role; no new gate numbers (1–15 remain as knowledge/code-quality.md); no change to §D state hygiene, RUN.md, UNIT_LEDGER, §E smoke test, or the `runs/` merge/report flow. Rationale and sources: knowledge/adversarial-review-loop.md.

## B. Medium tasks

Solo execution, but with one cold critic pass before reporting done — either a
sub-agent critic or a deliberate self-review against the spec, stated explicitly.

## B2. Sizing and checkpoints (v2 — anti-death rules)

Workers die when runs exceed budget or the parent turn ends; runs are
in-memory and NOT resumable — for FOREGROUND dispatches. (Background
dispatches are the one exception — see the survival bullet below.)
These rules make every run survivable:

- **Unit sizing**: one dispatch = ≤30 minutes of worker work INCLUDING
  verification. Large builds / suites are staged units chained with Depends
  (prepare → build → verify), never one monolithic unit.
- **Checkpoint-or-die**: workers must write partial output to disk after every
  step (builder/researcher/merger prompts v2 enforce this). Orchestrator-side:
  never hold plan or RUN.md updates in memory — write them immediately.
- **Background long commands**: any command expected over ~2 minutes runs
  detached (workspace_run_background / background:true) and is polled. A
  foreground wait on a build is the #1 cause of budget death (vite ~1m50s
  killed a turn; vitest+build in one turn killed another).
- **Background dispatches survive the parent turn (2026-10-15)**: the
  cascade-cancel rule above applies to FOREGROUND dispatches only —
  `run_in_background: true` sub-agent dispatches keep running after the
  orchestrator's turn is wall-clock-cancelled (observed: background builders
  finishing 30–90 min later, artifacts on disk, SUCCEEDED states visible
  next session). Caveat: SUCCEEDED can still carry STALE mid-work narration
  while disk holds partial state (seen 2× — once left a tsc-RED tree) —
  disk verification remains the only truth; the orchestrator closes the gap
  with merge-fixes (dedup, duplicate properties) at collect time.
- **Timeout per dispatch**: always set `timeout_seconds` to the tool MAXIMUM
  (1800 on the RikkaHub harness). Never shrink a cap so failures iterate faster —
  a low cap converts in-progress reasoning into a TIMED_OUT and burns a failure
  slot against the wrong budget (observed 31 Oct 2026; see
  knowledge/subagent-dispatch-protocol.md §1). Silence is not a stuck signal;
  the failure signals are `trip_count: 0` + a template reply, or no file delta
  across two checks — both are prompt-shape problems (ibid. §3).
- **Early-stop**: if a worker nears ~60% of its budget it must stop, checkpoint,
  and hand off a status paragraph. The orchestrator treats a clean partial as
  a success and re-dispatches a continuation unit referencing the partial.
- **Recovery protocol (parent turn dies)**: on the next turn, read
  `tasks/<runid>/RUN.md` + the task files' `## Result` sections from disk,
  mark each unit done/partial/not-started, then re-dispatch only what's
  missing. Never re-plan from memory.
- **Next-message recovery (mandatory, v2)**: at the start of ANY user
  message, if any run directory under `tasks/` contains dispatch lines
  without a final status in RUN.md, or task files with unfilled `## Result`
  placeholders, scan it FIRST, re-dispatch partial units with resume
  wording, and report run status alongside the user's request. A user
  message is a free recovery trigger — never waste it. (Complements the
  §A watchdog, which fires on a timer; this fires on the user's next ping.)
  This is also THE re-dispatch path for §A watchdog escalations: the headless
  watchdog detects cut-offs and notifies (it cannot dispatch — no_recursion);
  recovery here does the actual re-dispatch.
- **Inline fallback threshold (v2, 1 Nov 2026)**: the orchestrator goes inline
  ONLY after **10 sequential failures** of the SAME run id — `subagent_reinject`
  the same id, never a fresh dispatch for the failed task. Applies to every unit
  type. No early-inline exceptions for small/mechanical tasks; see
  knowledge/subagent-dispatch-protocol.md §2 (supersedes every earlier figure —
  FIVE, SEVEN — wherever they appear).
- **Wave quality gating (v4, 2026-09-14)**: a unit is session-verified only
  when (a) ## Result filled, (b) output files on disk, (c) QA clean for
  touched paths, (d) applicable TypeScript compiler checks green (gate 15),
  (e) targeted tests green. Typechecks must cover entire affected tsconfig
  projects/references, including applicable test/tooling configs: zero compiler
  errors, verified source coverage, and a recorded command plus exit status.
  Missing, skipped or no-op typechecks block closure; documented N/A is valid
  for non-TypeScript or documentation-only work. QA-clean means: no NEW lint
  findings on touched paths and zero ERRORS on touched paths (pre-existing
  errors on a touched file are fixed by the touching unit; pre-existing
  warnings are fixed or one-line-justified in the repo's quality ledger —
  e.g. platform/docs/quality-ledger.md). The orchestrator runs QA inline
  (seconds) as part of wave-gate verification; gates + commands:
  /workspace/multiagent/knowledge/code-quality.md. Rationale: 61% of
  agentic PRs are merged with minimal review (arXiv 2601.16839) — this
  check is the counter-gate.
- **Git-commit hygiene (incident 6ac1e91)**:
  1. Orchestrator-only commits (builders never git commit/push) — serialized single writer eliminates commit-ordering races + gives every commit provenance.
  2. Orchestrator pre-commit protocol: `git fetch` + `git log HEAD..origin/main --oneline` (drift check) → re-read every file the commit touches → run the commit with [run <runid>] marker → push → verify remote HEAD moved. NEVER blind `git pull` on this device: all sessions share one working tree, parallel sessions almost always have uncommitted in-flight builder work, and a pull (merge/checkout) on a dirty tree is the wave-2 destructive-op incident class — pull ONLY if the drift check shows remote moved AND the working tree is clean.
  3. Orphan-commit audit: any commit without a run-id marker gets audited (git show + cross-check against active runs) before it's trusted.
  4. Incident audit trail: reference the 6ac1e91/cccff8f chain (wrong fix re-applied over fresher state; deployed stale; pooler rejected the options param) as the motivating case.

## C. Failure design (from MindStudio, adapted)

- **Timeout**: `subagent_dispatch` has `timeout_seconds`; set per unit (default 600).
- **Bad output**: critic FAIL → one revision loop (max 3 total, Rule 4), revision
  task file includes the critic's issues verbatim.
- **Escalation dump**: when the iteration cap trips, write `tasks/<runid>/ESCALATION.md`
  BEFORE escalating — critic issues verbatim, best-attempt paths, what was tried.
  The human (or a future run) resumes from that file; nobody re-burns tokens
  rediscovering the failure.
- **Blocked dependency**: dependent task files carry `Depends: <NN>`; the
  orchestrator holds them until the dependency's `## Result: done` exists.
- **Partial completion**: task files are idempotent — a re-dispatch REPLACES the
  `## Result` section; nothing depends on in-place edits elsewhere.
- **Resume-by-default (v2)**: before re-dispatching a failed/partial unit, the
  orchestrator reads the spec's output area on disk and records in RUN.md what
  is already done. The re-dispatch task text states: "partial work exists at
  <path>; read it, verify against done criteria, continue from the last
  checkpoint — do not redo completed steps."
- **Statelessness**: never assume a worker remembers anything; every dispatch
  re-states the file paths and the format.
- **Scaffold before dispatch (hard ordering)**: `tasks/<runid>/` with RUN.md
  and all task files must exist on disk BEFORE any `subagent_dispatch` call.
  Run 20260906-b2 dispatched from session memory; when every run was cut by
  the turn budget, there was no spec or audit trail to recover from. RUN.md
  is the orchestrator's write-ahead log: write the dispatch line before
  dispatching, update the status after.

## D. State hygiene

- One run = one directory under `tasks/`. Never mutate a completed run's task files
  (append-only corrections in a `## Addendum`).
- `runs/` holds only merged artifacts a human might read.
- After the run: the orchestrator distils durable lessons into memory (memory_tool)
  or `~/learnings/`, and deletes nothing — task files are the audit trail.
- **UNIT_LEDGER (2026-11-02, every project)**: every project maintains a disk-based
  unit ledger (`tasks/UNIT_LEDGER.md` or equivalent) listing every unit with its
  status, outcome file, and commit. Read it BEFORE dispatching any unit — if a unit
  is ✅ CLOSED or 🔄 IN-FLIGHT, skip it. Update the ledger at every closure. The
  ledger is the source of truth for unit state, NOT the orchestrator's context
  window (which goes stale across turns and parallel sessions). Prevents the
  wasted-dispatch class of bug where stale context re-dispatches already-completed
  units.

## E. Smoke test (grigorev-style verification)

Run when the system is installed or after harness changes:

1. Create `tasks/smoke-<date>/` with three task files: `01-builder.md`,
   `02-builder.md`, `03-builder.md`. Each spec: compute one distinct arithmetic
   result (e.g. 17×23, 2^12−1, sum of primes <30) and write it to
   `tasks/smoke-<date>/out-<NN>.md` with the role name and result.
2. Dispatch the three builders in parallel (single block, `agent="builder"`).
   Also dispatch one 1-trip probe (`agent="builder"`, task = reply PROFILOK,
   timeout 90) to confirm profile resolution still works after app updates.
3. Verify all three output files exist with correct arithmetic (orchestrator
   recomputes).
4. Dispatch one `critic` over the three specs + outputs.
5. PASS → record `runs/smoke-<date>-PASS.md`. Any failure → fix the protocol, rerun.

## F. Knowledge & context layer (memory tiers, file-based)

Workers are stateless, so durable context lives in files — three tiers, per the
context-engineering model in the harmonization stack:

- **Project context** — conventions live where the project lives (e.g.
  `/workspace/ai-job-search/RIKKAHUB.md`). Task specs POINT at them, never copy them.
- **Task context** — the task spec itself (self-contained).
- **Collaborative context** — other agents' outputs. Cross-unit dependencies are
  expressed as file paths (`Depends: <NN>`); a dependent worker reads the upstream
  `## Result` straight off disk — no agent-to-agent messaging.

Durable research findings go to `/workspace/multiagent/knowledge/<topic>.md`,
written by researchers; later runs reference them instead of re-researching.
`knowledge/README.md` is the index. Entries stay SHORT — summary + pointers, not
dumps — and a task spec references only the 1–3 files relevant to it. The memory
layer is a filter, not an archive: fetching the few relevant facts beats carrying
the whole history.
