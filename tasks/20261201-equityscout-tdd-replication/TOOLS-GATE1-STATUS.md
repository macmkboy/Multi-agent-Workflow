# TOOLS-GATE1 — status (step 1: brief read + verify-before-fix)

HEAD verified on disk: `3dc7e48 docs(runs): BOOT-FIX4 critic PASS-with-notes ... [run 20261201-equityscout-tdd-replication]`
(dispatch brief said a587269; `git log -1 -- tools/` state matches the reviewed code — no newer fix to the
two findings exists, so neither is "already fixed, skipping"). `git status --porcelain -- tools/` clean.

## Findings re-read from CRITIC-BOOTSTRAP-R5.md and confirmed against source

1. **warn — gate 5, FIX.** Confirmed: `tools/fixtures/fixture_lib.sh:63` holds
   `FIXTURE_NAMES="precedence node_fail_closed ts_local_compiler db_existence"`, and `tools/check.sh`
   hand-writes four `run_stage "fixture <name>" bash fixtures/<name>.sh` lines. `FIXTURE_NAMES` is used
   only in the leftover stage's message; the stage list itself is the second copy.
   **Disposition: FIX.** Collapse to one directory-derived definition: `fixture_lib.sh` derives
   `FIXTURE_NAMES` from `fixtures/*.sh` minus `fixture_lib.sh` (the directory IS the inventory), and
   `check.sh` runs one loop over it. A sixth fixture file then registers itself automatically.
2. **note — gate 12, FIX (cheap).** Confirmed: `scratch_make` `mkdir -p`s the parent and `mktemp`s into
   it without looking at what a killed earlier run left there; `scratch_remove` then prints
   `NOTE scratch parent not empty` and the parent survives every later run.
   **Disposition: FIX (automatic sweep, judged safe).** `scratch_make` will sweep stale entries directly
   under its OWN parent `$SCRATCH_ROOT/<fixture>` before `mktemp`, report `swept N stale entr(ies)`, and
   the README will state the sweep plainly. Safety: the swept scope is exactly the fixture's private
   scratch parent — the same directory `scratch_remove` already rmdirs — rooted at the declared
   `BOOT_TDD_SCRATCH_ROOT` namespace `_scratch_boot*`; no user content lives there by contract. The
   parent-LEVEL leftover stage is NOT touched: a leftover tree at `/workspace/_scratch_boot*` (root level
   or an unexpected parent) still fails the gate.

## Steps (each checkpointed here before starting the next)

1. Done: brief + critic + both sources read; HEAD verified. (this file)
2. Edits: `fixtures/fixture_lib.sh` (derived inventory + parent sweep), `tools/check.sh` (loop over the
   derived list), README wording.
3. Proofs in throwaway copy `/workspace/_scratch_tg1/{old,new}/tools` (never /workspace/multiagent/tools):
   (a) OLD design, sixth fixture unregistered -> silently skipped, gate prints
   `no fixture scratch left behind: 0` (false green, with an explicit "did it run?" probe);
   (b) NEW design, same sixth fixture -> executed automatically, planted debris caught, stage 1, NOT DONE.
4. Sweep proof: stale inner dir planted -> gate green with the sweep reported; separately a parent-level
   planted `/workspace/_scratch_tg1_new/_scratch_boot_plant` -> gate still fails (stage kept).
5. Acceptance on the real tree: `bash -n` on every shell file under tools/ and tools/fixtures/,
   `bash tools/check.sh` twice (both green, every stage + exit code, no scratch left), planted-debris
   negative test still failing. DB/role/cluster + scratch cleanup confirmed.
6. Read-back + per-finding disposition + gates 1-15 self-certification.

(findings 3-5 of the critic carry disposition "none" and are out of this unit's scope.)
>> A1 OLD lib, quiet_probe run directly
>> exit=0
RUN-Marker: quiet_probe executed (dir /workspace/_scratch_tg1/oldroot/quiet_probe/i9FQqY)
quiet_probe: parent kept - debris planted
quiet_probe: assertions green
>> A2 OLD gate with unregistered sixth fixture present
>> exit=1
== bash -n (tools + fixtures) ==
  bash -n bootstrap-tdd.sh: 0
  bash -n check.sh: 0
  bash -n pg-local.sh: 0
  bash -n fixtures/db_existence.sh: 0
  bash -n fixtures/fixture_lib.sh: 0
  bash -n fixtures/node_fail_closed.sh: 0
  bash -n fixtures/precedence.sh: 0
  bash -n fixtures/quiet_probe.sh: 0
  bash -n fixtures/ts_local_compiler.sh: 0
bash -n (tools + fixtures): 0
== no foreign project names ==
  clean bootstrap-tdd.sh
  clean bootstrap-tdd-README.md
  clean fixtures/db_existence.sh
  clean fixtures/fixture_lib.sh
  clean fixtures/node_fail_closed.sh
  clean fixtures/precedence.sh
  clean fixtures/quiet_probe.sh
  clean fixtures/ts_local_compiler.sh
  exclusions, declared rather than hidden:
    tasks/20261201-equityscout-tdd-replication/...): the shape is blanked out first and the REST
    of the line is still scanned, so a line carrying the run id together with a genuine foreign
    reference is still caught (CRITIC-BOOTSTRAP-R4 finding 5);
    generated repo, and its scratch identity predates this tool (knowledge/local-postgres.md).
no foreign project names: 0
== fixture precedence ==
  FAIL case A (no flag, no env) runs :: expected exit 0, got 1
  FAIL case A derives database and role from the repo name :: expected line absent: database prec_demo_test as role prec_demo
  FAIL case A cites derivation as the source :: expected line absent: (db source: derived from repo name; role source: derived from repo name)
  FAIL case B (env only) runs :: expected exit 0, got 1
  FAIL case B takes the env pair :: expected line absent: database envdb as role envuser
  FAIL case B cites the env as the source :: expected line absent: (db source: env BOOTSTRAP_TEST_DB; role source: env BOOTSTRAP_TEST_USER)
  FAIL case C (flag only) runs :: expected exit 0, got 1
  FAIL case C takes the flag pair :: expected line absent: database flagdb as role flaguser
  FAIL case C cites the flag as the source :: expected line absent: (db source: --test-db flag; role source: --test-user flag)
  FAIL case D (flag AND env) runs :: expected exit 0, got 1
  FAIL case D the flag pair wins :: expected line absent: database flagdb as role flaguser
  ok   case D the env pair does not win
  ok   case D no env source is cited
  FAIL case E writes the repo :: expected exit 0, got 1
grep: /workspace/_scratch_tg1/oldroot/precedence/PlDPwp/prec_write/tests/dsn_env.py: No such file or directory
  FAIL case E the written DSN rule carries the flag role :: expected line absent: flaguser@
grep: /workspace/_scratch_tg1/oldroot/precedence/PlDPwp/prec_write/tests/dsn_env.py: No such file or directory
  FAIL case E the written DSN rule carries the flag database :: expected line absent: /flagdb
grep: /workspace/_scratch_tg1/oldroot/precedence/PlDPwp/prec_write/tests/dsn_env.py: No such file or directory
  ok   case E the written DSN rule ignores the env pair
bash: /workspace/_scratch_tg1/oldroot/precedence/PlDPwp/prec_write/scripts/check.sh: No such file or directory
  FAIL case E generated gate does not parse
precedence: 15 assertion(s) failed
fixture precedence: 1
== fixture node_fail_closed ==
  FAIL scaffold of the test-less package succeeds :: expected exit 0, got 1
  FAIL node package with no test script exits 1 :: expected exit 1, got 127
  FAIL it names the reason :: expected line absent: no test script wired in
  FAIL it prints the NOT DONE verdict :: expected line absent: NOT DONE: check.sh exit 1
  ok   it is not dressed up as done
  FAIL scaffold of the wired package succeeds :: expected exit 0, got 1
  FAIL node package wired to node --test exits 0 :: expected exit 0, got 127
  FAIL the test stage ran and passed :: expected line absent: node tests
  FAIL it prints the DONE verdict :: expected line absent: DONE: check.sh exit 0
node_fail_closed: 8 assertion(s) failed
fixture node_fail_closed: 1
== fixture ts_local_compiler ==
  FAIL scaffold of the TS package succeeds :: expected exit 0, got 1
  FAIL TS package with no repo-local compiler exits 1 :: expected exit 1, got 127
  FAIL the red stage is named :: expected line absent: no repo-local TypeScript compiler
  FAIL the gate says it will not fetch a compiler :: expected line absent: will not fetch a compiler through npx
  ok   no registry error means no fetch was attempted
  ok   no refused proxy connection was attempted
  ok   no DNS failure was attempted
grep: /workspace/_scratch_tg1/oldroot/ts_local_compiler/CBNX3h/ts_no_compiler/scripts/check.sh: No such file or directory
  ok   the generated gate contains no npx command (npx appears only inside prose)
  FAIL scaffold of the second TS package succeeds :: expected exit 0, got 1
  FAIL TS package with a repo-local compiler exits 0 :: expected exit 0, got 127
  FAIL it prints the DONE verdict :: expected line absent: DONE: check.sh exit 0
grep: /workspace/_scratch_tg1/oldroot/ts_local_compiler/CBNX3h/tsc-args.txt: No such file or directory
  FAIL the repo-local compiler received --project :: expected line absent: --project
grep: /workspace/_scratch_tg1/oldroot/ts_local_compiler/CBNX3h/tsc-args.txt: No such file or directory
  FAIL the repo-local compiler received --noEmit :: expected line absent: --noEmit
grep: /workspace/_scratch_tg1/oldroot/ts_local_compiler/CBNX3h/tsc-args.txt: No such file or directory
  FAIL the repo-local compiler received the tsconfig path :: expected line absent: tsconfig.json
ts_local_compiler: 10 assertion(s) failed
fixture ts_local_compiler: 1
== fixture db_existence ==
  FAIL scaffold succeeds :: expected exit 0, got 1
  -- run 1: resolved database does not exist, network poisoned --
  FAIL absent database exits 1 :: expected exit 1, got 127
  FAIL DSN resolved with no driver install :: expected line absent: DSN resolved by
  FAIL probe names the database and endpoint :: expected line absent: test DB: dbgate_fix3_test NOT FOUND on 127.0.0.1:5433
  FAIL provisioning command is printed :: expected line absent: CREATE DATABASE dbgate_fix3_test OWNER dbgate_fix3
  FAIL admin role described as a role name, not a credential :: expected line absent: role name, never a credential
  FAIL pytest is skipped rather than run blind :: expected line absent: pytest: SKIPPED
  ok   an absent database is never DONE
  ok   provisioning the throwaway role and database succeeds (exit 0)
  -- run 2: same poisoned network, database now exists --
  FAIL probe reports the database EXISTS :: expected line absent: test DB: dbgate_fix3_test EXISTS on 127.0.0.1:5433
  FAIL the suite ran :: expected line absent: pytest
  FAIL existing database exits 0 :: expected exit 0, got 127
  FAIL the gate prints the DONE verdict :: expected line absent: DONE: check.sh exit 0
db_existence: 11 assertion(s) failed
fixture db_existence: 1
== no fixture scratch left behind ==
  clean: no scratch tree left under /workspace/_scratch_tg1/_scratch_boot*
    (expected root /workspace/_scratch_tg1/oldroot plus one parent per fixture: precedence node_fail_closed ts_local_compiler db_existence)
no fixture scratch left behind: 0
NOT DONE: tools/check.sh exit 1 - see the failing stages above
>> B NEW gate: sixth fixture auto-registered, planted debris caught
>> exit=1
== bash -n (tools + fixtures) ==
  bash -n bootstrap-tdd.sh: 0
  bash -n check.sh: 0
  bash -n pg-local.sh: 0
  bash -n fixtures/db_existence.sh: 0
  bash -n fixtures/fixture_lib.sh: 0
  bash -n fixtures/node_fail_closed.sh: 0
  bash -n fixtures/precedence.sh: 0
  bash -n fixtures/quiet_probe.sh: 0
  bash -n fixtures/ts_local_compiler.sh: 0
bash -n (tools + fixtures): 0
== no foreign project names ==
  clean bootstrap-tdd.sh
  clean bootstrap-tdd-README.md
  clean fixtures/db_existence.sh
  clean fixtures/fixture_lib.sh
  clean fixtures/node_fail_closed.sh
  clean fixtures/precedence.sh
  clean fixtures/quiet_probe.sh
  clean fixtures/ts_local_compiler.sh
  exclusions, declared rather than hidden:
    tasks/20261201-equityscout-tdd-replication/...): the shape is blanked out first and the REST
    of the line is still scanned, so a line carrying the run id together with a genuine foreign
    reference is still caught (CRITIC-BOOTSTRAP-R4 finding 5);
    generated repo, and its scratch identity predates this tool (knowledge/local-postgres.md).
no foreign project names: 0
== fixture db_existence ==
  FAIL scaffold succeeds :: expected exit 0, got 1
  -- run 1: resolved database does not exist, network poisoned --
  FAIL absent database exits 1 :: expected exit 1, got 127
  FAIL DSN resolved with no driver install :: expected line absent: DSN resolved by
  FAIL probe names the database and endpoint :: expected line absent: test DB: dbgate_fix3_test NOT FOUND on 127.0.0.1:5433
  FAIL provisioning command is printed :: expected line absent: CREATE DATABASE dbgate_fix3_test OWNER dbgate_fix3
  FAIL admin role described as a role name, not a credential :: expected line absent: role name, never a credential
  FAIL pytest is skipped rather than run blind :: expected line absent: pytest: SKIPPED
  ok   an absent database is never DONE
  ok   provisioning the throwaway role and database succeeds (exit 0)
  -- run 2: same poisoned network, database now exists --
  FAIL probe reports the database EXISTS :: expected line absent: test DB: dbgate_fix3_test EXISTS on 127.0.0.1:5433
  FAIL the suite ran :: expected line absent: pytest
  FAIL existing database exits 0 :: expected exit 0, got 127
  FAIL the gate prints the DONE verdict :: expected line absent: DONE: check.sh exit 0
db_existence: 11 assertion(s) failed
fixture db_existence: 1
== fixture node_fail_closed ==
  FAIL scaffold of the test-less package succeeds :: expected exit 0, got 1
  FAIL node package with no test script exits 1 :: expected exit 1, got 127
  FAIL it names the reason :: expected line absent: no test script wired in
  FAIL it prints the NOT DONE verdict :: expected line absent: NOT DONE: check.sh exit 1
  ok   it is not dressed up as done
  FAIL scaffold of the wired package succeeds :: expected exit 0, got 1
  FAIL node package wired to node --test exits 0 :: expected exit 0, got 127
  FAIL the test stage ran and passed :: expected line absent: node tests
  FAIL it prints the DONE verdict :: expected line absent: DONE: check.sh exit 0
node_fail_closed: 8 assertion(s) failed
fixture node_fail_closed: 1
== fixture precedence ==
  FAIL case A (no flag, no env) runs :: expected exit 0, got 1
  FAIL case A derives database and role from the repo name :: expected line absent: database prec_demo_test as role prec_demo
  FAIL case A cites derivation as the source :: expected line absent: (db source: derived from repo name; role source: derived from repo name)
  FAIL case B (env only) runs :: expected exit 0, got 1
  FAIL case B takes the env pair :: expected line absent: database envdb as role envuser
  FAIL case B cites the env as the source :: expected line absent: (db source: env BOOTSTRAP_TEST_DB; role source: env BOOTSTRAP_TEST_USER)
  FAIL case C (flag only) runs :: expected exit 0, got 1
  FAIL case C takes the flag pair :: expected line absent: database flagdb as role flaguser
  FAIL case C cites the flag as the source :: expected line absent: (db source: --test-db flag; role source: --test-user flag)
  FAIL case D (flag AND env) runs :: expected exit 0, got 1
  FAIL case D the flag pair wins :: expected line absent: database flagdb as role flaguser
  ok   case D the env pair does not win
  ok   case D no env source is cited
  FAIL case E writes the repo :: expected exit 0, got 1
grep: /workspace/_scratch_tg1/newroot/precedence/WDTuMw/prec_write/tests/dsn_env.py: No such file or directory
  FAIL case E the written DSN rule carries the flag role :: expected line absent: flaguser@
grep: /workspace/_scratch_tg1/newroot/precedence/WDTuMw/prec_write/tests/dsn_env.py: No such file or directory
  FAIL case E the written DSN rule carries the flag database :: expected line absent: /flagdb
grep: /workspace/_scratch_tg1/newroot/precedence/WDTuMw/prec_write/tests/dsn_env.py: No such file or directory
  ok   case E the written DSN rule ignores the env pair
bash: /workspace/_scratch_tg1/newroot/precedence/WDTuMw/prec_write/scripts/check.sh: No such file or directory
  FAIL case E generated gate does not parse
precedence: 15 assertion(s) failed
fixture precedence: 1
== fixture quiet_probe ==
RUN-Marker: quiet_probe executed (dir /workspace/_scratch_tg1/newroot/quiet_probe/MqNNGe)
quiet_probe: parent kept - debris planted
quiet_probe: assertions green
fixture quiet_probe: 0
== fixture ts_local_compiler ==
  FAIL scaffold of the TS package succeeds :: expected exit 0, got 1
  FAIL TS package with no repo-local compiler exits 1 :: expected exit 1, got 127
  FAIL the red stage is named :: expected line absent: no repo-local TypeScript compiler
  FAIL the gate says it will not fetch a compiler :: expected line absent: will not fetch a compiler through npx
  ok   no registry error means no fetch was attempted
  ok   no refused proxy connection was attempted
  ok   no DNS failure was attempted
grep: /workspace/_scratch_tg1/newroot/ts_local_compiler/4cp4GC/ts_no_compiler/scripts/check.sh: No such file or directory
  ok   the generated gate contains no npx command (npx appears only inside prose)
  FAIL scaffold of the second TS package succeeds :: expected exit 0, got 1
  FAIL TS package with a repo-local compiler exits 0 :: expected exit 0, got 127
  FAIL it prints the DONE verdict :: expected line absent: DONE: check.sh exit 0
grep: /workspace/_scratch_tg1/newroot/ts_local_compiler/4cp4GC/tsc-args.txt: No such file or directory
  FAIL the repo-local compiler received --project :: expected line absent: --project
grep: /workspace/_scratch_tg1/newroot/ts_local_compiler/4cp4GC/tsc-args.txt: No such file or directory
  FAIL the repo-local compiler received --noEmit :: expected line absent: --noEmit
grep: /workspace/_scratch_tg1/newroot/ts_local_compiler/4cp4GC/tsc-args.txt: No such file or directory
  FAIL the repo-local compiler received the tsconfig path :: expected line absent: tsconfig.json
ts_local_compiler: 10 assertion(s) failed
fixture ts_local_compiler: 1
== no fixture scratch left behind ==
  clean: no scratch tree left under /workspace/_scratch_tg1/_scratch_boot*
    (expected root /workspace/_scratch_tg1/newroot plus one parent per fixture: db_existence
node_fail_closed
precedence
quiet_probe
ts_local_compiler)
no fixture scratch left behind: 0
NOT DONE: tools/check.sh exit 1 - see the failing stages above
>> C1 stale inner entry planted -> swept, gate green
>> exit=0
>> C2 planted debris negative test (must fail the gate)
>> exit=1
>> ACCEPTANCE RUN 1 (real tools/check.sh)
>> exit=0
>> ACCEPTANCE RUN 2 (real tools/check.sh)
>> exit=0

>> B-rerun NEW gate, glob-visible scratch root (exit=1)
== bash -n (tools + fixtures) ==
== no foreign project names ==
== fixture db_existence ==
== fixture node_fail_closed ==
== fixture precedence ==
== fixture quiet_probe ==
RUN-Marker: quiet_probe executed (dir /workspace/_scratch_tg1/_scratch_boot_new/quiet_probe/b2Rpk4)
quiet_probe: parent kept - debris planted
quiet_probe: assertions green
== fixture ts_local_compiler ==
== no fixture scratch left behind ==
  LEFTOVER scratch trees (a fixture failed to remove its own directory):
    /workspace/_scratch_tg1/_scratch_boot_new
no fixture scratch left behind: 1
NOT DONE: tools/check.sh exit 1 - see the failing stages above

>> C1 planted stale entry inside precedence own parent -> swept, gate green (exit=0)
bash -n (tools + fixtures): 0
no foreign project names: 0
fixture db_existence: 0
fixture node_fail_closed: 0
  swept 1 stale entr(y|ies) under /workspace/_scratch_boot_tdd/precedence
fixture precedence: 0
fixture ts_local_compiler: 0
no fixture scratch left behind: 0
DONE: tools/check.sh exit 0

>> C2 planted root-level leftover -> stage STILL fails, gate red (exit=1)
bash -n (tools + fixtures): 0
no foreign project names: 0
fixture db_existence: 0
fixture node_fail_closed: 0
fixture precedence: 0
fixture ts_local_compiler: 0
  LEFTOVER scratch trees (a fixture failed to remove its own directory):
    /workspace/_scratch_boot_plant
no fixture scratch left behind: 1
NOT DONE: tools/check.sh exit 1 - see the failing stages above

>> ACCEPTANCE RUN 1 (exit=0)
  bash -n bootstrap-tdd.sh: 0
  bash -n check.sh: 0
  bash -n pg-local.sh: 0
  bash -n fixtures/db_existence.sh: 0
  bash -n fixtures/fixture_lib.sh: 0
  bash -n fixtures/node_fail_closed.sh: 0
  bash -n fixtures/precedence.sh: 0
  bash -n fixtures/ts_local_compiler.sh: 0
bash -n (tools + fixtures): 0
no foreign project names: 0
fixture db_existence: 0
fixture node_fail_closed: 0
fixture precedence: 0
fixture ts_local_compiler: 0
  clean: no scratch tree left under /workspace/_scratch_boot*
    (expected root /workspace/_scratch_boot_tdd plus one parent per fixture: db_existence
no fixture scratch left behind: 0
DONE: tools/check.sh exit 0

>> ACCEPTANCE RUN 2 (exit=0)
  bash -n bootstrap-tdd.sh: 0
  bash -n check.sh: 0
  bash -n pg-local.sh: 0
  bash -n fixtures/db_existence.sh: 0
  bash -n fixtures/fixture_lib.sh: 0
  bash -n fixtures/node_fail_closed.sh: 0
  bash -n fixtures/precedence.sh: 0
  bash -n fixtures/ts_local_compiler.sh: 0
bash -n (tools + fixtures): 0
no foreign project names: 0
fixture db_existence: 0
fixture node_fail_closed: 0
fixture precedence: 0
fixture ts_local_compiler: 0
  clean: no scratch tree left under /workspace/_scratch_boot*
    (expected root /workspace/_scratch_boot_tdd plus one parent per fixture: db_existence
no fixture scratch left behind: 0
DONE: tools/check.sh exit 0

>> B-rerun note: the first B run used BOOT_TDD_SCRATCH_ROOT=/workspace/_scratch_tg1/newroot, whose name
>> is outside the leftover glob `_scratch_boot*`, so the planted tree was visible only to `find` and not to
>> the stage. B-rerun (above) uses /workspace/_scratch_tg1/_scratch_boot_new, which the glob covers, and the
>> stage then reports the debris itself: LEFTOVER + `no fixture scratch left behind: 1` + NOT DONE, exit 1.
>> That is a live confirmation of critic note 4 (glob breadth by prefix): a scratch root outside the
>> `_scratch_boot*` namespace escapes the stage. Left as-is; the README already names the root namespace.
>>
>> Copy artifact, stated honestly: in both throwaway copies the four shipped fixtures go red
>> (`scaffold ... expected exit 0, got 1`, exit 127 for the generated gates) because the copies are not a
>> git repo, so `bootstrap-tdd.sh` refuses to scaffold there. That is a property of the throwaway, not of
>> this unit's change: the same four fixtures are green in every run on the real tree (PRE/C1/C2/ACC1/ACC2).
>> The A2-vs-B comparison is about WHICH fixture stages the gate creates and what the leftover stage
>> reports - both observable in the copy logs.

## Results — per-finding disposition and proofs

### Finding 1 (warn, gate 5) — FIX'd, single source proven both directions
- Before: `tools/fixtures/fixture_lib.sh:63` `FIXTURE_NAMES="precedence node_fail_closed ts_local_compiler
  db_existence"` (used only in the leftover stage's message) plus `tools/check.sh:82-85` four hand-written
  `run_stage "fixture ..."` lines - the inventory existed twice, under a comment claiming one definition.
- After: `fixture_lib.sh` derives the inventory from the directory (`fixture_names()` = `fixtures/*.sh`
  minus `fixture_lib.sh`); `check.sh` runs `run_fixtures`, one loop over `$FIXTURE_NAMES`, and fails loudly
  if the derived list is empty. No hand-maintained copy remains anywhere.
- Proof (a) FALSE GREEN, old design (`_scratch_tg1/old`, check.sh + fixture_lib.sh from a587269):
  `A1` ran the sixth fixture `quiet_probe.sh` directly - it executed, planted
  `_scratch_tg1/oldroot/quiet_probe/planted_debris/debris.txt` and kept its parent
  (`quiet_probe: parent kept - debris planted`). `A2` ran that copy's gate with the sixth fixture sitting
  in `fixtures/`: the stages the OLD gate created were exactly `bash -n`, `no foreign project names`,
  `fixture precedence`, `fixture node_fail_closed`, `fixture ts_local_compiler`, `fixture db_existence`,
  `no fixture scratch left behind` - no `== fixture quiet_probe ==` stage, no `RUN-Marker`, i.e. the
  fixture was silently skipped (grep assertion printed `CONFIRMED: quiet_probe never executed by the OLD
  gate`), while the leftover stage printed `clean: no scratch tree left ...` and
  `no fixture scratch left behind: 0`. Six fixtures in the directory, four executed, the gate still
  advertising an inventory that never runs.
- Proof (b) FIX, same fixture and same copy shape (`_scratch_tg1/new`, working-tree check.sh + library),
  scratch root `/workspace/_scratch_tg1/_scratch_boot_new`: stages created were
  `bash -n`, `no foreign project names`, `fixture db_existence`, `fixture node_fail_closed`,
  `fixture precedence`, **`fixture quiet_probe`**, `fixture ts_local_compiler`, `no fixture scratch left
  behind` - the sixth registered itself automatically (`RUN-Marker: quiet_probe executed`, `CONFIRMED:
  quiet_probe executed automatically`), and its planted debris was caught by the gate itself:
  `LEFTOVER scratch trees (a fixture failed to remove its own directory):`
  `    /workspace/_scratch_tg1/_scratch_boot_new` → `no fixture scratch left behind: 1` →
  `NOT DONE: tools/check.sh exit 1`, exit 1.
- Bonus visible effect: the leftover stage's advertised inventory is now the derived, sorted list
  (`db_existence node_fail_closed precedence ts_local_compiler`), so what the gate lists and what it runs
  are literally the same variable.

### Finding 2 (note, gate 12) — FIX'd by automatic sweep (judged safe), proven both ways
- `scratch_make` now sweeps stale entries directly under its own parent before `mktemp`, guarded by
  `FAIL could not sweep ...`, and reports `swept N stale entr(y|ies) under <parent>`.
- Safety reasoning for automatic sweeping rather than wording-only qualification: the swept scope is
  exactly `$BOOT_TDD_SCRATCH_ROOT/<fixture>` - the same private directory `scratch_remove` already owns
  and `rmdir`s, inside the tool's declared scratch namespace - so by contract it contains only fixture
  scratch. Sweeping it cannot destroy user content, and not sweeping it makes the gate permanently red
  after any SIGKILL, which is what the critic flagged.
- Proof green: planted `/workspace/_scratch_boot_tdd/precedence/stale_from_sigkill/x`, ran the real gate →
  `  swept 1 stale entr(y|ies) under /workspace/_scratch_boot_tdd/precedence`, `fixture precedence: 0`,
  `no fixture scratch left behind: 0`, `DONE: tools/check.sh exit 0`, exit 0, and no
  `NOTE scratch parent not empty` line anywhere in that run.
- Proof the kept stage is NOT weakened: planted a root-level tree `/workspace/_scratch_boot_plant/keep.txt`
  (never touched by the sweep, because the sweep only looks inside `<root>/<fixture>`), ran the gate →
  every other stage 0, `LEFTOVER scratch trees ...:     /workspace/_scratch_boot_plant`,
  `no fixture scratch left behind: 1`, `NOT DONE: tools/check.sh exit 1`, exit 1. Planted-debris negative
  test still fails the gate.
- README wording updated at both places where "self-cleaning" appeared, so the claim is true after
  abnormal exits and the sweep's scope is stated in the docs.

## Acceptance on the real tree
- `bash -n` on every shell file under tools/ and tools/fixtures/ (explicit loop, all 8 files): 0 -
  `bootstrap-tdd.sh, check.sh, pg-local.sh, fixtures/db_existence.sh, fixtures/fixture_lib.sh,
  fixtures/node_fail_closed.sh, fixtures/precedence.sh, fixtures/ts_local_compiler.sh`.
- `bash tools/check.sh` RUN 1 exit 0 and RUN 2 exit 0; every stage printed its own exit code:
  `bash -n (tools + fixtures): 0`, `no foreign project names: 0`, `fixture db_existence: 0`,
  `fixture node_fail_closed: 0`, `fixture precedence: 0`, `fixture ts_local_compiler: 0`,
  `no fixture scratch left behind: 0`, final line `DONE: tools/check.sh exit 0`.
- Postgres only via `bash tools/pg-local.sh ensure` inside a single `db_existence` fixture invocation;
  teardown verified after the runs: `sql -lqt | grep _test` -> no databases, role query for
  `bootstrap_test, prec_demo, flaguser, envuser` -> no roles, `bash tools/pg-local.sh status` ->
  `PG DOWN 127.0.0.1:5433`.
- Scratch cleanup verified: `find /workspace -maxdepth 1 -name '_scratch_boot*'` -> 0; the throwaway
  trees `_scratch_tg1/{old,new,oldroot,newroot,_scratch_boot_new,quiet}` and the planted trees
  (`_scratch_boot_plant`, `stale_from_sigkill`) were all deleted. Nothing under
  `/workspace/clinic-booking-py` or `/workspace/equityscout` was read or written; `.env` never read; no
  git write command was run (read-only `git log/show/archive/rev-parse/status` only).
- Files touched, exactly as scoped: `tools/check.sh`, `tools/fixtures/fixture_lib.sh`,
  `tools/bootstrap-tdd-README.md`, this status file. No new fixture-list source was introduced - the
  single source is the directory listing inside `fixture_lib.sh`.
- needs commit: tools/check.sh, tools/fixtures/fixture_lib.sh, tools/bootstrap-tdd-README.md,
  tasks/20261201-equityscout-tdd-replication/TOOLS-GATE1-STATUS.md  [run 20261201-equityscout-tdd-replication]
- Environment drift observed (not mine): HEAD moved during this unit from `3dc7e48` to `d7912e9`
  (another session committed docs); `git log -- tools/` between a587269 and HEAD stays empty, so the
  reviewed tools code is unchanged and neither finding was "already fixed".

## Gates 1-15 self-certification
- PASS (verified): 1 single responsibility (`fixture_names`, `fixtures_dir`, `run_fixtures`, the sweep is
  its own step in `scratch_make`); 2 flat logic (loop + guards, nesting <=2, no happy path buried);
  4 error handling at the boundaries I touched (`FAIL cannot locate the fixtures directory`,
  `FAIL could not sweep`, empty-inventory FAIL, fixture `NOT RUN` path) - no silent catch-all;
  5 no duplication/no hard-coded config (inventory derived from the directory; scratch root stays
  `BOOT_TDD_SCRATCH_ROOT`; sweep scope derived from it); 7 style follows the existing shell convention,
  verified by the gate's own `bash -n`; 8 zero-day audit: the only destructive statement added is
  `rm -rf -- "$SCRATCH_PARENT"/*` whose glob cannot leave the fixture's own parent, no suppression was
  added anywhere; 12 idempotency/self-healing - this is the finding fixed, reruns converge after an
  abnormal exit while genuine leftovers still fail; 15 N/A with reason (no TypeScript in this unit).
- PASS (inherited/unchanged, re-verified by the two acceptance runs): 3 arity - `scratch_make` 1 arg,
  new functions 0 args; 6 testability - fixtures keep injecting `pg-local.sh` via `$TOOLS`, nothing new
  constructed inside business logic; 13 unicode - fixture names are ASCII and comparisons are exact glob
  matches, nothing user-facing to normalise; 14 versioning - `tools/` is not a published artefact and no
  shipped behaviour of a generated repo changed; the gate behaviour change (auto-registered fixtures) is
  documented in the README.
- N/A with reason: 9 gate SEC and 10 git provenance are critic/orchestrator lanes (I did run
  verify-before-fix: `git log -1`, `git show a587269:...`, `git status --porcelain -- tools/`); 11 caching
  - no cache introduced; 14's semver clause - no versioned package here.
- Cosmetic, deliberately not hidden: the sweep line prints `entr(y|ies)` and the leftover stage prints the
  derived list multi-line because `FIXTURE_NAMES` now carries newlines. Both are wording only; both were
  visible in the pasted output above.

tools/check.sh exit 0 — stages: bash -n (tools + fixtures): 0 | no foreign project names: 0 | fixture db_existence: 0 | fixture node_fail_closed: 0 | fixture precedence: 0 | fixture ts_local_compiler: 0 | no fixture scratch left behind: 0 | DONE: tools/check.sh exit 0
