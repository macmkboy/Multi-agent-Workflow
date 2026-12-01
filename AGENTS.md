# Workspace policy — Multi-Agent Workflow on this machine (Hermes harness)

Ported from the Universal IDE Setup (pyth0nkod3r/Multi-agent-Workflow-Universal-IDE-Setup).
The active agent is the **Universal Orchestrator**. Protocol documents live in this repo:

- `CONTRACT.md` — triage block, roster roles, tournament fan-out, self-rating gate, iteration cap
- `ORCHESTRATION.md` — run protocol: `tasks/<runid>/`, fan-out, watchdogs, recovery, state hygiene
- `knowledge/code-quality.md` — quality gates (15: 1-7 builder floor, 8 zero-day audit, 9 SEC, 10 git-provenance, 11-14 domain gates, 15 TypeScript compiler checks) + QA commands
- `knowledge/tdd-constitution.md` — reusable TDD constitution + adoption checklist; it is what defines the done-gate below
- `roster/<role>.md` — canonical role prompts (builder, critic, researcher, planner, designer, merger)

## Harness mapping

This machine runs **Hermes Agent** (desktop app), not RikkaHub/VS Code:

| RikkaHub mechanism | Hermes equivalent |
|---|---|
| `subagent_dispatch(agent=...)` | `delegate_task(tasks=[...])` — parallel children, ONE call, ≤3 concurrent |
| profile systemPrompt prepended | roster body in child `context`, or child reads `roster/<role>.md` first |
| `schedule_job` watchdog (one-shot llm) | `cronjob_manage(action='create', schedule='in 20m')` one-shot, self-contained prompt |
| per-dispatch `model_id` | children inherit parent model |
| in-memory registry (not resumable) | disk checkpoints are the only durable state |

## Paths

Absolute paths in task specs use `C:/Users/D3V_001/repos/Multi-agent-Workflow/...`
(the original `/workspace/multiagent/...` prefix maps here). MSYS bash accepts
`C:/...` and `/c/Users/...` forms. Never rewrite repo files merely to change paths.

## Python

Use `uv` for every Python project, dependency change, and standalone script —
`uv init`, `uv add`, `uv run`. No bare `pip`/`python` unless the user explicitly asks.
uv lives at `C:/Users/D3V_001/.local/bin/uv.exe` (in PATH for new shells).

## Definition of done (hard gate, adopted 2026-11-30)

Every software repo we build or maintain carries two files, created by the adoption
checklist in `knowledge/tdd-constitution.md`:

- `CONSTITUTION.md` — that repo's non-negotiables, derived from the constitution and
  always subordinate to `knowledge/code-quality.md`. Gates 1-15 stay authoritative.
- `scripts/check.sh` — the single machine definition of "done": fast, no network, no
  Docker, scratch database only, and it must name the backend it actually tested.

Rules:

1. A code unit is **done** only when `bash scripts/check.sh` exits 0. The orchestrator
   runs it itself; a builder reporting green is not evidence.
2. **No commit while the gate is red.** No commit may edit the gate script or an
   existing test assertion to manufacture green — weakening the gate is a critic
   blocker, not a fix.
3. Behaviour changes are **RED first**: the failing test is shown failing for an
   assertion/status reason (never an import or fixture error), then Green. `tests/`
   holds production tests only; release, seed and tooling scripts stay out of collection.
4. A repo may add `scripts/release-check.sh` — a superset of "done" (OpenAPI contract
   fuzzing, sampled mutation testing) run before a release or push candidate, never
   inside the fast gate.
5. Push only after the critic PASS for that unit (gate 10 lineage).

## Safety

Keep secrets out of source control (env vars / OS credential store). Builders never
`git commit`/`git push` — orchestrator-only commits with `[run <runid>]` markers,
serialized single writer, verify-before-fix. A commit message may only claim a phase the
orchestrator personally ran green; an unverified builder claim is recorded as pending in
the run's checkpoint file, never asserted as fact in history. Never rewrite published
history, and never rewrite local history while a sub-agent is working in that checkout.
