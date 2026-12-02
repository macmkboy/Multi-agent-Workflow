# CRITIC-TOOLS-GATE5 — blind adversarial review

- Unit: TOOLS-GATE5 (fixture scratch symlink containment)
- Reviewed commit: f68c665 (tools/fixtures/fixture_lib.sh, tools/fixtures/scratch_symlink_guard.sh, tools/check.sh)
- Working tree note: `git status` at review time showed ` M tools/bootstrap-tdd-README.md` — the README wording fix is UNCOMMITTED (see B-3).
- TOOLS-GATE5-STATUS.md was NOT read (blind review). Verdict formed independently.
- Scratch cluster 5433: confirmed UP + provisioned (status UP; `sql "select 1"` → 1 row) — left UP+provisioned. No other cluster touched.
- Date: 2026-12-02. Critic ran every probe personally; no builder log was taken as evidence.

## Table (rows appended as verified)

| Row | Check | Method | Result |
|---|---|---|---|
| A-1 | Planted symlink as a fixture's scratch child (under the declared root's parent tree) → NAMED refusal | `ln -s /tmp/critic_gate5/t1 $SCRATCH_ROOT/critic_probe_child` then `scratch_make critic_probe_child`: rc=1, `REFUSED: … critic_probe_child is a symlink to /tmp/critic_gate5/t1 - fixture scratch is never created through a symlink …` | PASS |
| A-2 | Nothing created at the symlink target; target contents untouched; planted link left visible | target listing after refusal: only the planted `canary.txt`; canary body intact; link still present (a link) | PASS |
| A-3 | (a) Symlinked scratch ROOT via the override | `BOOT_TDD_SCRATCH_ROOT=/workspace/_scratch_boot_manualroot` (a link → /tmp/critic_gate5/t2) in a child bash: rc=1, named refusal printing link + target; target empty (nothing created); link still a link | PASS |
| A-4 | (b) Symlink hiding among the parent's stale entries | real parent `critic_sweep_probe` with `stale_dir`+`stale_file`+`redirect→/tmp/critic_gate5/t3`: rc=1, link named, `rm -f` removed the LINK only, `swept 2 stale entr(y|ies)`, `FAIL … refused condition`, target dir+file untouched, parent rmdir'd by rollback (no debris) | PASS |
| A-5 | (c) no_scratch_leftovers NAMES the link rather than listing through it | full `check.sh` run with `/workspace/_scratch_boot_tdd` planted as a symlink → stage printed `… is a SYMLINK to /tmp/critic_gate5/t1 … this stage does not list through a link`, stage rc=1, gate NOT DONE (exit 1); target contents untouched afterwards | PASS |
| A-6 | `scratch_declared_location` (pwd -P) refuses a declared path resolving elsewhere | direct + in-flow calls on link→/tmp targets: `REFUSED: … resolves to /tmp/critic_gate5/t3 - the declared path passes through a symlink …` rc=1; dangling link → `REFUSED: cannot resolve the physical location … containment cannot be proven` rc=1 | PASS |
| A-7 | `scratch_make_rollback` leaves NO debris after a refusal | child-link refusal: no parent left; root kept only the planted link (removed by critic afterwards); parent declared-location refusal: rollback rmdir'd nothing through the link, scratch dirs gone; sweep-refusal case: parent rmdir'd | PASS (but see W-1 hidden-entry gap) |
| B-1 | Scratch child link accepted at HEAD~1 | `git show HEAD~1:tools/fixtures/fixture_lib.sh` sourced; plant identical: `TMP=/workspace/_scratch_boot_abroot/ab_probe/YU1MwG` created | ACCEPTED (residual real) |
| B-2 | Scratch ROOT link accepted at HEAD~1 (scratch physically OUTSIDE the declared parent) | old lib + `BOOT_TDD_SCRATCH_ROOT`=planted link: rc=0; `ab_probe` appeared inside the link target `/tmp/critic_gate5/t2` — scratch lived physically outside `/workspace` | ACCEPTED (residual real) |
| B-3 | Wording truthfulness: old "declared root or a descendant of it" claim corrected everywhere the guard's behaviour is described | fixture_lib.sh comment + `scratch_make` error message at HEAD: corrected ("must be exactly the declared root … or deeper than the declared root, is not allowed"). README **at HEAD f68c665**: line 313-314 STILL says "accepts a root only if it is the declared root or a descendant of it" — the correction exists only as an UNCOMMITTED working-tree edit; the commit message claims "wording corrected" | **FAIL at HEAD** → blocker |
| C-1 | Dead descendant branch removed | `scratch_root_ok` accepts only the exact `SCRATCH_ROOT_DECLARED` string; no `*/*`-accept branch remains; old code's own `case "$root" in "$SCRATCH_PARENT_DIR"/*/*) return 1` confirmed the claimed descendant permission was already dead at HEAD~1 | PASS |
| C-2 | No text promises containment the guard does not provide (at the reviewed HEAD) | README-at-HEAD still promises "or a descendant of it" | FAIL (same blocker B-3) |
| D-1 | `bash tools/check.sh` end-to-end | critic's own run: **EXIT=0**, all 10 stages rc=0 (bash -n, inventory, no-foreign-names, warm cluster, 5 fixtures, leftover stage) | PASS |
| D-2 | bash -n | 9/9 files rc 0 (bootstrap-tdd.sh, check.sh, pg-local.sh, 6 fixtures incl. scratch_symlink_guard.sh) | PASS |
| D-3 | Inventory/coverage with FIXTURE_HELPERS still the single declaration | `FIXTURE_HELPERS = fixture_lib.sh`; executed inventory = db_existence, node_fail_closed, precedence, scratch_symlink_guard, ts_local_compiler; every file under fixtures/ declared or top-level fixture | PASS |
| D-4 | New fixture auto-registered and green | scratch_symlink_guard reached by the `fixtures/*.sh` glob, 15 assertions "assertions green", stage rc=0 | PASS |
| D-5 | Pre-existing fixtures green | db_existence 0, node_fail_closed 0, precedence 0, ts_local_compiler 0; db_existence exercised the 5433 scratch DB | PASS |
| D-6 | No-foreign-names green | stage rc=0; pg-local.sh exclusion is a DECLARED exclusion (its scratch identity predates the gate); check.sh names the four strings itself | PASS |
| D-7 | Warm 5433 green | attempt 1/4 `ensure` → `PG UP`, confirmed UP via `pg-local.sh status` | PASS |
| D-8 | Leftover stage green, no scratch anywhere | `clean: nothing left inside /workspace/_scratch_boot_tdd and no _scratch_boot* tree in /workspace` | PASS |
| D-9 | No new dependencies; check.sh behaviour unchanged except guard+wording | commit diff limited to check.sh (leftover stage), fixture_lib.sh, scratch_symlink_guard.sh (+ run docs); guard/library use only ln/mkdir/rm/find/rmdir/readlink/pwd | PASS |
| E-1 | Items not certifiable | see Warnings + Uncertified below | — |

## Findings

### Blocker (1)

**B-3/C-2 — README wording truthfulness fails AT the reviewed HEAD.** `git show HEAD:tools/bootstrap-tdd-README.md` still states scratch_root_ok "accepts a root only if it is the declared root **or a descendant of it**" — exactly the false promise the unit was chartered to correct — while the commit message asserts "wording corrected". The corrected README exists only as an uncommitted ` M tools/bootstrap-tdd-README.md` in the working tree (18+/6-). Verification item 3's README leg therefore fails at f68c665, and the unit's own gate evidence (check.sh) cannot catch it (check.sh does not lint README prose against code behaviour). Remediation: commit the README fix in this unit (or amend) before the unit is considered closed; nothing should be pushed until that commit lands and a re-check passes. The corrected working-tree text itself is accurate (verified against behaviour: exact root only; leftover stage names links).

### Warnings (carry as follow-ups)

**W-1 — hidden entries evade the stale sweep glob; rollback can then leave debris (gate 8 / gate 12 posture).** `scratch_make`'s link detection and stale listing use `find -mindepth 1 -maxdepth 1` (which SEES dotfiles), but the actual sweep is `rm -rf -- "$SCRATCH_PARENT"/*` (glob skips dotfiles). Repro: parent containing `.hidden_stale` + a symlink → link named+removed, sweep runs, but `.hidden_stale` survives; `links_found=1` → refusal → `scratch_make_rollback` → `rmdir` fails ("parent not empty", left visible) and a `_scratch_boot*` entry now sits inside the scratch root, which the next `no_scratch_leftovers` stage reports as leftover. Same gap exists for a non-refused fixture (abnormal-exit leftovers named but unremovable by the sweep). Fix direction: sweep with `find -mindepth 1 -maxdepth 1 -exec rm -rf {} +` (or equivalent) so listed == swept. Not exercised by the guard fixture (its plant has no dotfiles) — a hole in the fixture's coverage of its own claim ("the refusal leaves no debris").

**W-2 — sweep-count message overcounts.** "swept N stale entr(y|ies)" counts the `find` listing taken BEFORE the named links were removed, so a parent with 2 genuine entries + 1 link prints "swept 2" when 1 link + 2 genuine entries were actually removed (guard fixture's case 3 passes only because it matches this inflated number). Cosmetic honesty: the printed number should reflect what was actually swept.

**W-3 — 5433 lifecycle flakiness in this session (environment, not a GATE5 regression).** At review start `pg-local.sh status` reported PG DOWN: the persistent keeper had died (sandbox restart between sessions is the likeliest cause), leaving orphaned SysV segments — `/tmp/sysvshm` table measured at 63/64 entries, mostly `natt=0` orphans — and three failed startups (`could not get shared memory segment: No space left on device`, 09:53/09:56/09:58) BEFORE my ensure calls. `pg-local.sh ensure` then repeatedly recovered correctly (named reap of the recorded key, stale-pidfile removal after the live-owner witness, PG UP, provisioning confirmed via `sql "select 1"`). However the postmaster died again after several tool calls (last known-up timestamps with no shutdown log entry = SIGKILL-class death). Left at review end: UP + provisioned. Follow-up owner: the keeper/reaper lane (CRITIC-PG-LOCAL-RECOVER2 warn F6 table exhaustion is consistent with what was measured).

### Certifications worth stating explicitly

- The symlink escape is genuinely closed on all four surfaces I probed: scratch child, scratch root via override, stale-entry sweep, and the leftover stage's own scan — each produced a NAMED refusal (link + target printed), exit 1, nothing created at the target, target contents byte-identical, planted link left visible (not hidden).
- `pwd -P` layer adds the between-check race cover (dangling and swapped components refused on physical location).
- A/B honesty confirmed: the identical plant was ACCEPTED by the HEAD~1 library and produced scratch physically inside the link target — the residual was real, not hypothetical.
- check.sh was green for me, personally triggered, exit 0 end-to-end (10/10 stages, 69 ok-lines, guard fixture 15 assertions green), and it correctly turns exit 1 when the scratch root is a planted link.

## Uncertified / not done

- Did not review the untracked working-tree extras (`rikkahub-agentx-issues-20261026.md`, `tasks/20261120-2117-tsc-quality-gate/`) — out of unit scope, flagged only so the next commit pass does not sweep them in accidentally.
- Did not certify keeper-process persistence across harness teardowns (W-3); only the ensure/reap recovery path.
- Pre-existing legacy `_scratch_gate4*` debris at `/workspace` root is outside the `_scratch_boot*` namespace and therefore outside the leftover stage's declared scope — untouched, noted.

## Verdict

**FAIL** — one blocker (B-3/C-2: at the reviewed HEAD f68c665 the README still carries the false "declared root or a descendant of it" claim; the correction is uncommitted in the working tree even though the commit message claims it was corrected). Everything else passed independently: symlink containment is genuinely closed (child link, override root link, stale-sweep link, leftover-stage link — all named refusals, exit 1, target untouched, link visible), the A/B residual against HEAD~1 is real, the dead descendant branch is gone, `scratch_declared_location`/`scratch_make_rollback` behave as claimed, and `bash tools/check.sh` ran green end-to-end for me (exit 0, warm 5433 green) and red (exit 1) when I planted a linked scratch root. Path to PASS: commit the README correction (and ideally fold in W-1's dotfile sweep fix or log it as a named follow-up), then re-run check.sh and re-review.

## Closing (gate self-certification for this review)

I ran every check myself: 5 new-code plant scenarios (child link, override root link, stale-entry link, leftover stage, declared-location direct/in-flow including dangling), the HEAD~1 A/B reproduction proving the old library accepted the identical plant with scratch landing physically outside the declared parent, `bash tools/check.sh` (exit 0 personally, 10/10 stages, guard fixture auto-registered green with 15 assertions, bash -n 9/9, FIXTURE_HELPERS single declaration intact, no-foreign-names clean), planted-link leftover-stage run (correctly red, names the link, never lists through it), and 5433 left UP+provisioned with no other cluster touched. Gates applied to the review: verification-before-verdict (nothing taken from builder logs — TOOLS-GATE5-STATUS.md never opened), error-handling scrutiny (named refusals verified), gate 8 posture (W-1 treated as a real hole, not cosmetic). Blockers: 1 (README wording uncommitted at HEAD). Warnings: 3 (dotfile sweep gap, sweep-count overcount, keeper flakiness). Verdict FAIL. No commits, no pushes made.

---

# ADDENDUM — blocker closure re-check (2026-12-02, cheap confirmation only)

Re-checked per instruction, no heavy cluster runs (the harness SIGKILLs postmasters started in ephemeral tool calls).

| Item | Command | Result |
|---|---|---|
| Fix commit present | `git log --oneline -3` | `fe28933` (my FAIL record), `50c3478` (README wording fix), `f68c665` (guard) — order as claimed |
| False claim removed from HEAD README | `git show HEAD:tools/bootstrap-tdd-README.md \| grep -n 'descendant\|declared root'` | Line 312 now reads "accepts **exactly the declared root - nothing deeper**". The only surviving occurrence of "the declared root or a descendant of it" is at lines 315-316, inside an explicitly retrospective sentence ("The wording here used to say … the README described a permission the guard did not grant; TOOLS-GATE5 corrected the claim rather than loosening the guard") — historical framing, not a promise. No forward-looking descendant claim remains anywhere in HEAD. |
| HEAD matches verified behaviour | compared to my own probes (A-1..A-6) + `scratch_root_ok` accepting only the exact declared string | Text and behaviour agree: exact declared root, directly inside `SCRATCH_PARENT_DIR`, `_scratch_boot*` namespace; leftover stage names links rather than listing through them |
| Working tree | `git status --short` | No tracked modification left dangling; the previously-uncommitted ` M tools/bootstrap-tdd-README.md` is now committed as 50c3478 |

**Blocker B-3/C-2: CLOSED (builder rebuttal accepted — evidence is the commit itself plus my independent grep of HEAD).**

## Final verdict

**PASS.** The unit's sole blocker (README carrying the false "declared root or a descendant of it" claim at HEAD) is closed by commit 50c3478, independently confirmed above. All other rows stand as originally verified by me in this review: five independent symlink-escape reproductions (planted scratch child, symlinked scratch root via override, symlink among stale parent entries with link-only removal and untouched target, leftover-stage naming instead of listing through a link, and `pwd -P` declared-location refusals incl. dangling links), `scratch_make_rollback` leaving no scratch debris, the HEAD~1 A/B proving the old library genuinely accepted the identical plant with scratch physically outside the declared parent, the dead descendant branch removed, and `bash tools/check.sh` personally run green (exit 0, 10/10 stages, bash -n 9/9, scratch_symlink_guard auto-registered green with 15 assertions, FIXTURE_HELPERS still the single declaration, no-foreign-names clean, warm 5433 green, leftover stage clean) and correctly red when a linked scratch root was planted.

## Follow-ups to carry (warns, NOT blockers)

- **W-1 (gate 8/12):** hidden/dotfile leftovers evade the stale sweep — `find -mindepth 1 -maxdepth 1` lists them but `rm -rf "$SCRATCH_PARENT"/*` cannot remove them, so a refusal can leave a `_scratch_boot*` entry that a later `no_scratch_leftovers` stage names as debris. Sweep should match what it lists (`find … -exec rm -rf {} +`).
- **W-2:** the "swept N stale entr(y|ies)" message counts the pre-removal listing, so it overcounts by the removed links; it should report what was actually swept.
- **W-3 → dedicated unit (gate 12/14, reaper lane):** recurring F6 SysV shim-table exhaustion observed in-session — `/tmp/sysvshm` measured at 63/64 entries of `natt=0` orphans with repeated `could not get shared memory segment: No space left on device` startup failures, recoverable only by freeing segments (full table reset was needed for sustained recovery). Needs a reclaim unit in shim.c/pg-local.sh (periodic or on-ENOSPC orphan reclaim honouring the live-owner proof), designed together with the F1 duplicate-id hazard it ties into (id reuse across half-torn table entries).

No commits, no pushes made by this re-check. 5433 left as found; no cluster was otherwise touched.
