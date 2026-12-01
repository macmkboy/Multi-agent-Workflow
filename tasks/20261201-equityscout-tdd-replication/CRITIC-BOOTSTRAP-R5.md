# CRITIC R5 — BOOT-FIX4 (leftover stage, narrowed run-id exemption, portable generated artefacts)

Blind review of HEAD "fix(tools): no harness path baked into generated artefacts, one statement per
drop, terminal refusal printed once, fixtures own their scratch and the gate fails on leftovers,
narrowed run-id exemption". Read: CRITIC-BOOTSTRAP-R4.md, BOOT-FIX4-STATUS.md,
tools/bootstrap-tdd-README.md, tools/check.sh, tools/fixtures/fixture_lib.sh (=tools copy used for the
destructive probes). No git writes, no .env, nothing under /workspace/clinic-booking-py or
/workspace/equityscout touched. All scratch lived under /workspace/_scratch_r5 and is deleted.

## Verdict: PASS-with-notes

The narrowing claimed by FIX 5 is real and not a widened exemption: a foreign project name outside a
run path fails the stage, a foreign name riding along a `tasks/<run-id>/` path also fails (the path shape
is blanked and the remainder re-scanned), a pure run-path line passes, and the only exemption pattern in
`tools/check.sh` is that one `sed`. The generated artefacts carry zero `/workspace/multiagent` matches,
and the scratch-cluster hint is a labelled placeholder with a sentence saying who owns it, that it is not
part of the repo, and what another host should do instead — actionable off this machine. The leftover
stage is glob-based rather than list-driven, so a sixth fixture that leaves debris under the fixtures'
own root is caught (proven in a copy). What remains is one structural warn: the fixture inventory exists
in two places, so a sixth fixture added without its own `run_stage` line is scanned but never executed,
and its debris never happens — the gate stays green while a whole fixture is inert.

## Verification table

| # | Check | Result | Provenance |
|---|---|---|---|
| 1 | `bash tools/check.sh` on this repo, all stages | green, exit 0 | orchestrator-verified |
| 2 | Leftover stage can fail: plant `/workspace/_scratch_boot_plant` | `LEFTOVER scratch trees ...`, stage 1, `NOT DONE: tools/check.sh exit 1`; clean run passes it again | orchestrator-verified |
| 3 | Leftover stage implementation | glob `ls -d "$(dirname "$SCRATCH_ROOT")"/_scratch_boot*`, not a fixture-name list; stage never deletes anything | critic-verified (source read) |
| 4 | Sixth fixture copy test: `fixtures/zz_six.sh` runs `scratch_make`, leaves `<root>/zz_six`, no `run_stage` line | `bash -n` 0, `clean fixtures/zz_six.sh`, fixture never executed, `no fixture scratch left behind: 0` | critic-verified |
| 5 | Same copy, `run_stage "fixture zz_six"` added | `zz_six ran, leaving .../_scratch_boot_tdd/zz_six`; `LEFTOVER scratch trees`; stage 1; `NOT DONE` | critic-verified |
| 6 | Foreign line without run path (`clinic and easeapply are foreign projects`) in copied `fixtures/zz_probe.sh` | `FOREIGN NAME in fixtures/zz_probe.sh` (line printed), `no foreign project names: 1` | critic-verified |
| 7 | Foreign name riding a run path (`tasks/20261201-equityscout-tdd-replication/ notes about clinic`) | `FOREIGN NAME` printed for that line too; shape blanked, remainder re-scanned | critic-verified |
| 8 | Genuine run-path reference only (`tasks/.../ report for details`) | `no foreign project names: 0` | critic-verified |
| 9 | Other exemptions in `tools/check.sh` | one only: `strip_own_run_paths` (`sed -E 's\|tasks/[0-9]{8}-[a-z0-9-]+\|tasks/<own-run-id>\|g'`) applied at line 46 before the re-scan; no `grep -v`, no line-level skip, `check.sh` itself is excluded by name and the exclusion is echoed | critic-verified |
| 10 | Three rewritten README headings | every foreign-name hit in `tools/bootstrap-tdd-README.md` sits inside a `tasks/<run-id>/` shape; zero hits outside it | critic-verified |
| 11 | Scaffold under `/workspace/_scratch_r5/repo/probe_r5` (existing Python project) | `scaffold rc=0`, `written=2 skipped=0` | critic-verified |
| 12 | `grep -c '/workspace/multiagent'` generated `scripts/check.sh` + `CONSTITUTION.md` | `check.sh:0`, `CONSTITUTION.md:0`; `/workspace` appears once, as the scaffolded repo's own absolute path in the provenance line | critic-verified |
| 13 | Hint text in generated `scripts/check.sh` | `echo "  bash <this-harness>/tools/pg-local.sh run   # label: the scratch-cluster control script of the harness that ran this scaffold. It sits beside bootstrap-tdd.sh on that machine, it is not part of this repo, and this gate never runs it; on another host point this line at that host's own control script, or start Postgres any other way."` | critic-verified |
| 14 | No compound `DROP DATABASE ...; DROP ROLE ...` under `tools/` | clean | orchestrator-verified |
| 15 | `/workspace/_scratch_boot_fix3` absent | absent | orchestrator-verified |
| 16 | Pre-clean one statement per call, failure surfaced | `admin_sql "DROP DATABASE IF EXISTS $DB;"` and `admin_sql "DROP ROLE IF EXISTS $ROLE;"` on separate lines (pre-clean and teardown); live plant reproduced NOT FOUND -> provisioning -> EXISTS in an earlier round | builder-claimed + critic-verified (source) |
| 17 | Non-loopback refusal printed once, no password | earlier round: 1 `REFUSED`, 1 reason line, 0 password occurrences, fallback-skip line present | critic-verified (earlier round) |
| 18 | Gate 15 (TypeScript compiler) | n/a: `tools/` is shell; the only TS lives in generated templates and is exercised by the green `ts_local_compiler` fixture | critic-verified (scope) |

## Findings

1. **warn — gate 5 (one definition, no second copy), panel: design, disposition: FIX.** The fixture
   inventory lives twice: `fixtures/fixture_lib.sh:63` (`FIXTURE_NAMES="precedence node_fail_closed
   ts_local_compiler db_existence"`) and four hand-written `run_stage "fixture <name>" bash
   fixtures/<name>.sh` lines in `tools/check.sh`. The header comment ("one definition, no second copy")
   is true only of `SCRATCH_ROOT`. Rows 4-5 of the table are the proof: with a sixth fixture present but
   no `run_stage` line it is `bash -n`'d, foreign-scanned, never executed, and the leftover stage reports
   0; add the line and the same fixture's debris is caught immediately. Drive the loop from one list —
   `for n in $FIXTURE_NAMES; do run_stage "fixture $n" bash "fixtures/$n.sh"; done`, or derive the list
   from `fixtures/*.sh` minus `fixture_lib.sh` — so a new fixture cannot be inert.
2. **note — gate 12 (idempotency after abnormal exit), panel: lookahead, disposition: FIX (cheap).** A
   fixture killed mid-run leaves its `mktemp` dir inside `<root>/<fixture>`; every later run then prints
   `NOTE scratch parent not empty, left visible for diagnosis`, the parent `rmdir` fails and the leftover
   stage stays red until a human deletes the tree. Fail-closed is the right behaviour, but the README's
   "re-runnable and self-cleaning" is true only for normal exits. Have `scratch_make` sweep stale
   `*/` entries under its own parent before `mktemp`, or qualify the README sentence.
3. **note — gate 7 (exemption breadth), panel: design, disposition: none.** `strip_own_run_paths`
   blanks *any* `tasks/<8 digits>-<slug>`, not only this unit's id; it is shape-only, runs before the
   re-scan, and is declared in the stage output. Acceptable.
4. **note — design (glob breadth), panel: design, disposition: none.** The leftover glob catches any
   fixture that uses `fixture_lib.sh` (row 5), but (a) a future fixture hard-coding scratch outside the
   `_scratch_boot*` prefix escapes it, and (b) a matching directory that is not fixture debris (e.g. a
   human's `/workspace/_scratch_boot_notes`) fails the gate. The stage never deletes, so the false
   positive is loud and safe; the message could say "if this is not fixture debris, move it".
5. **note — FIX 2 residue, disposition: none.** The only `/workspace` string in the generated artefacts
   is the scaffolded repo's own path in `CONSTITUTION.md` ("Adopted ... into
   /workspace/_scratch_r5/repo/probe_r5"), i.e. the target's provenance, not the harness path. The hint's
   placeholder is deliberately not a runnable path, so pasting it verbatim fails loudly instead of
   silently invoking the wrong script — the right trade for a generated artefact.

## Can `tools/check.sh` be relied on as the done-gate without a human re-reading it?

Yes: every stage is a real assertion that was made to fail on purpose, the exit code tracks those stages,
and the only exemption is one declared, shape-only `sed`; the caveat is finding 1, which must land before
the next fixture is added, otherwise a new fixture can be scanned, advertised as expected, and never run.

Verdict: PASS-with-notes. The three mechanisms this unit claims are honest and I proved the failure
directions myself in a copy; the two remaining items concern future fixtures and crash recovery, not the
truth of a green run today.
