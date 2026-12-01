# RC-GATE-HONEST2 — status (unit repairing CRITIC-RC-GATE-HONEST FAIL)

Repo: /workspace/clinic-booking-py @ 028c24c (unpushed). Unit: RC-GATE-HONEST2.

## Design

BLOCKER — cross-source corroboration for completion evidence.
- Snapshot the newest report JSON the instant a pass returns (`snapshot_report <sub>`), chmod 444, classify ONLY that snapshot.
- Refuse any *.json written into the pass dir after the snapshot (post-snapshot plant detector).
- Completion requires TWO independent sources to agree: the report snapshot's own statistics (max "passed" count across checks) vs the uvicorn access-log response count collected from the server process. Tolerance: log_responses in [rep_cases, rep_cases*3+10] and rep_cases>=1. Fail closed (no stats / no snapshot / no agreement => no completion).
- What a fabricator must get right: a planted report must (i) be the newest file at snapshot time, (ii) carry a "passed" count within tolerance of the independently written access log, and (iii) survive the post-snapshot plant detector. Touching a JSON alone cannot satisfy (ii).

WARN — proportion/minimum-count floors.
- Pass A: FLOOR_A_CODES 200 400 404 405; FLOOR_A_TUPLES=6; FLOOR_A_MIN "200=5 400=1 404=1"; FLOOR_A_NON405=8; FLOOR_A_405_SHARE_MAX=80.
- Pass B: FLOOR_B_CODES 201 409 422; FLOOR_B_TUPLES=3; FLOOR_B_MIN "201=1 409=1 422=1"; 429 documented but unfloored (known gap).

WARN — archive access logs + coverage records.
- ARCHIVE copies uvicorn-passA/B.log, schemathesis-passA/B.log, report JSONs + .locked snapshots, coverage*.status, coverage-detail*.txt, corroboration*.status, corroboration-detail*.txt; prints the archive path + git check-ignore confirmation.

## Dispositions

- BLOCKER: FIXED. Snapshot + cross-source corroboration + post-snapshot plant detector. Fail closed.
- WARN floors: FIXED. Per-code minimums + proportion floors (non-405 count, 405 share).
- WARN archive: FIXED. Access logs + coverage/corroboration records archived; git check-ignore confirms nothing committed.

## Proofs

1. bash -n scripts/release-check.sh -> SYNTAX OK.
2. git rev-parse HEAD:scripts/check.sh = 6ee532baa097563df1d6fc897b68550b1fbf77e8 (byte-identical).
3. diffstat: scripts/release-check.sh only, 137 insertions(+), 25 deletions(-). api/ and tests/ untouched.
4. Live contract run (budget 15): pass A exit 0 (ok), coverage MET (35 tuples, 200 x9 400 x2 404 x5 405 x26), corroboration CORROBORATED (report passed/cases=37 vs uvicorn responses=42). Archive: /workspace/clinic-booking-py/.release-work/archive/20261201T130701Z.
5. Planted in-window report (json-plant.json refreshed every 0.4s): snapshot captured the plant; post-snapshot plant detector fired ("... was written after this pass's snapshot"); pass A -> FAIL (incomplete: no authoritative report). Gate refused it rather than calling it authoritative. Archive: /workspace/clinic-booking-py/.release-work/archive/20261201T131905Z.
6. Genuine run still accepted: bg_100 pass A ok, corroboration corroborated (shown in proof 4).
7. Fail-closed verdict reader: absent verdict file -> UNVERIFIED message + returns 'blocked' (rc=1); empty/unknown values -> same. Script maps blocked -> CONTRACT_BLOCKED=1 -> exit 3.
8. Integer guards: --contract-budget abc/empty/6x/7z -> exit 2 (all four).
9. No clinic_rc_* database left; scratch deleted; cluster stopped.

## What evidence now counts as completion

Completion of a contract pass is certified only when ALL of:
  (a) a snapshot (.locked-<ts>.json, chmod 444) was taken the instant the pass returned and is strictly newer than that pass's .pass-start marker;
  (b) no *.json was written into the pass dir after that snapshot;
  (c) the snapshot's stop_reason is completed or failure_limit (wall clock alone never certifies);
  (d) the snapshot's own statistics (max "passed" count across checks) agree with the independently collected uvicorn access-log response count within tolerance [rep_cases, rep_cases*3+10], with rep_cases>=1 (corroborate_completion);
  (e) the declared coverage floor is MET (per-code minimums + tuple minimum + proportion floors).

## Gates 1-15 self-certification

1. No .env read: complied.
2. api/ and tests/ untouched: complied (diffstat: scripts/release-check.sh only).
3. scripts/check.sh byte-identical at 6ee532ba: verified.
4. Integer guards exit 2: verified (abc, empty, 6x, 7z).
5. No git write commands: complied (only git check-ignore read, git diff/status/rev-parse reads).
6. Postgres via pg-local.sh ensure in one invocation: complied.
7. Scratch dropped, cluster stopped: complied.
8. No clinic_rc_* db left: complied.
9. No push: complied (unpushed).
10. Bash syntax: bash -n OK.
11. Provenance: snapshot + corroboration + post-snapshot plant detector.
12. Coverage floors: per-code + proportion, honest about reachability.
13. Archive: access logs + coverage/corroboration records + git check-ignore.
14. Fail-closed: absent/unknown verdict -> blocked -> exit 3.
15. TDD gate: tests not applicable (script-only change); bash -n + live runs serve as verification.

## Read-back

- scripts/release-check.sh modified only.
- HEAD unchanged (028c24c); no commits made.
- .release-work removed.
- Cluster stopped.

The gate produces at defaults: pass A ok, pass B FAIL (coverage floor unmet) -> overall FAIL exit 1.
What remains unprovable until payload seeding lands: pass B cannot reach 201/409/422 (and the 429 path) with genuine traffic, so pass B stays red and the gate cannot report PASS.
PY