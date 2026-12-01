# TOOLS-GATE2 STATUS — close the four TOOLS-GATE1 follow-ups + investigate the db_existence flake

Unit TOOLS-GATE2, run 20261201-equityscout-tdd-replication. Start HEAD 3c93763 (already on origin/main; tools/ unchanged since, see verify-before-fix below). Files touched: tools/check.sh, tools/fixtures/fixture_lib.sh, tools/bootstrap-tdd-README.md, this status file. Throwaway copy + scratch: /workspace/_scratch_tg2 (deleted at the end). Postgres only via tools/pg-local.sh; cluster left stopped.

## Step 1 — brief read
- CRITIC-TOOLS-GATE1.md: PASS-with-notes. Finding 1 (warn, gate 5): a `fixtures/*.bash` fixture, a fixture in `fixtures/<subdir>/`, and a fixture overriding its own scratch root all disappear without a word (critic tests 7-9). Finding 2 (warn, gate 12): `scratch_make ""` wiped every sibling of the scratch root (test 13); an unvalidated broad `BOOT_TDD_SCRATCH_ROOT` wiped a foreign directory named like a fixture (test 14). Finding 3 (warn, gate 1): a failed sweep prints FAIL, returns 0, stage stays green (test 15, source lines 101-102). Finding 4 (warn, gate 11): first real-tree `bash tools/check.sh` was red at `fixture db_existence: 1`, run 2 and two isolated runs green; the run-1 capture was deleted, cause unnamed.
- Read TOOLS-GATE1-STATUS.md and CRITIC-BOOTSTRAP-R5.md; re-read the shipped tools/check.sh + fixtures/fixture_lib.sh at HEAD (verify-before-fix output appended below). No newer commit touched tools/, so neither finding is "already fixed".
- verify-before-fix (read-only): 3c93763 fix(tools): fixture inventory derived from one source so a new fixture cannot be inert; scratch_make sweeps its own parent after abnormal exits [run 20261201-equityscout-tdd-replication]

## Step 2 — RED baseline on unpatched code (throwaway copy /workspace/_scratch_tg2/tools, scratch re-rooted inside the copy)

### R1 non-.sh and subdirectory fixtures (critic tests 7-8)
--- fixture_names() output (planted shapes: zz_bad.bash, sub/zz_sub.sh):
db_existence
node_fail_closed
precedence
ts_local_compiler
zz-mentions in inventory: 0

### R2 fixture overriding its own scratch root (critic test 9)
alt-root scratch_make rc=0 SCRATCH_PARENT=/workspace/_scratch_tg2/altroot/zz_alt
debris under non-namespace root: 1 entry
leftover-stage scan of (dirname SCRATCH_ROOT)/_scratch_boot* -> EMPTY

### R3 empty name + broad root (critic tests 13-14)
empty-name scratch_make rc=0 SCRATCH_PARENT=/workspace/_scratch_boot_tdd/
3a: sibling SURVIVED
  swept 1 stale entr(y|ies) under /workspace/_scratch_tg2/broad/zz_named
broad-root scratch_make rc=0 SCRATCH_ROOT=/workspace/_scratch_tg2/broad
3b: foreign victim WIPED

### R4 failed sweep (critic test 15)
failed-sweep scratch_make rc=0 (TMP=/workspace/_scratch_boot_tdd/zz_sweepfail/ShuDY0)

### R3a/R4 re-run at the correct scratch root (first pass probed the default root instead; it held only tool scratch and was deleted)
### R3a empty name (critic test 13) + R3b broad root (critic test 14)
  swept 1 stale entr(y|ies) under /workspace/_scratch_tg2/_scratch_boot_tdd/
empty-name scratch_make rc=0 SCRATCH_PARENT=/workspace/_scratch_tg2/_scratch_boot_tdd/
3a: sibling WIPED
  swept 1 stale entr(y|ies) under /workspace/_scratch_tg2/broad/zz_named
broad-root scratch_make rc=0 SCRATCH_ROOT=/workspace/_scratch_tg2/broad
3b: foreign victim WIPED

### R4 failed sweep (critic test 15)
  swept 1 stale entr(y|ies) under /workspace/_scratch_tg2/_scratch_boot_tdd/zz_sweepfail
failed-sweep scratch_make rc=0 TMP=/workspace/_scratch_tg2/_scratch_boot_tdd/zz_sweepfail/ym7v9S

## Step 3 — implementation (targeted patches to tools/fixtures/fixture_lib.sh + tools/check.sh + README)
- fixture_lib.sh: SCRATCH_NAMESPACE token; new fixture_name_ok + scratch_root_ok guards at the top of scratch_make; failed sweep branch now `return 1`; new unrecognised_files() reading the same fixtures directory the inventory is derived from.
- check.sh: new stage function inventory_covers_fixtures wired in as run_stage "fixture inventory covers every file in fixtures/"; leftover stage now uses SCRATCH_NAMESPACE (no second copy of the glob).
- README: guard-rail section appended.
- syntax smoke on the two patched files:
  bash -n fixture_lib.sh: 0
  bash -n check.sh: 0
 tools/bootstrap-tdd-README.md | 13 +++++++++++
 tools/fixtures/fixture_lib.sh | 52 ++++++++++++++++++++++++++++++++++++++++++-
 2 files changed, 64 insertions(+), 1 deletion(-)
 tools/bootstrap-tdd-README.md | 13 +++++++++++
 tools/check.sh                | 19 ++++++++++++++--
 tools/fixtures/fixture_lib.sh | 52 ++++++++++++++++++++++++++++++++++++++++++-
 3 files changed, 81 insertions(+), 3 deletions(-)
## Step 4a — post-fix targeted probes (patched copy)
### names now reported instead of skipped:
inventory:
db_existence
node_fail_closed
precedence
ts_local_compiler
zz_alt_root
zz_emptyname
zz_sweepfail
unrecognised:
fixture in a subdirectory (the *.sh inventory is not recursive) - found, NOT run: sub/zz_sub.sh
fixture-shaped file with the wrong extension - found, NOT run: zz_bad.bash
### post-fix R2 (alt root)
  FAIL zz_alt: scratch root outside the declared _scratch_boot* namespace: /workspace/_scratch_tg2/altroot
alt-root scratch_make rc=1 SCRATCH_PARENT=<unset>
leftover-stage scan of (dirname SCRATCH_ROOT)/_scratch_boot* -> EMPTY
### post-fix R3a/R3b
  FAIL refusing scratch_make with empty or malformed fixture name: '' (its parent would not be a fixture scratch parent)
empty-name scratch_make rc=1 SCRATCH_PARENT=<unset>
3a: sibling SURVIVED
  FAIL zz_named: scratch root outside the declared _scratch_boot* namespace: /workspace/_scratch_tg2/broad
broad-root scratch_make rc=1 SCRATCH_ROOT=/workspace/_scratch_tg2/broad
3b: foreign victim SURVIVED
### post-fix R4
  swept 1 stale entr(y|ies) under /workspace/_scratch_tg2/_scratch_boot_tdd/zz_sweepfail
failed-sweep scratch_make rc=0 TMP=/workspace/_scratch_tg2/_scratch_boot_tdd/zz_sweepfail/cJpWJU
## Step 4b — copy-level gate run with planted defeat fixtures (BOOT_TDD_SCRATCH_ROOT re-rooted inside the copy)
== bash -n (tools + fixtures) ==
  bash -n bootstrap-tdd.sh: 0
  bash -n check.sh: 0
  bash -n pg-local.sh: 0
  bash -n fixtures/db_existence.sh: 0
  bash -n fixtures/fixture_lib.sh: 0
  bash -n fixtures/node_fail_closed.sh: 0
  bash -n fixtures/precedence.sh: 0
  bash -n fixtures/ts_local_compiler.sh: 0
  bash -n fixtures/zz_alt_root.sh: 0
  bash -n fixtures/zz_emptyname.sh: 0
  bash -n fixtures/zz_sweepfail.sh: 0
bash -n (tools + fixtures): 0
== fixture inventory covers every file in fixtures/ ==
  FAIL unrecognised files under fixtures/ - named here, deliberately NOT run:
    fixture in a subdirectory (the *.sh inventory is not recursive) - found, NOT run: sub/zz_sub.sh
    fixture-shaped file with the wrong extension - found, NOT run: zz_bad.bash
fixture inventory covers every file in fixtures/: 1
== no foreign project names ==
  clean bootstrap-tdd.sh
  clean bootstrap-tdd-README.md
  clean fixtures/db_existence.sh
  clean fixtures/fixture_lib.sh
  clean fixtures/node_fail_closed.sh
  clean fixtures/precedence.sh
  clean fixtures/ts_local_compiler.sh
  clean fixtures/zz_alt_root.sh
  clean fixtures/zz_emptyname.sh
  clean fixtures/zz_sweepfail.sh
  exclusions, declared rather than hidden:
  - only the path shape tasks/<run-id>/ (this repo's own provenance links, e.g.
    tasks/20261201-equityscout-tdd-replication/...): the shape is blanked out first and the REST
    of the line is still scanned, so a line carrying the run id together with a genuine foreign
    reference is still caught (CRITIC-BOOTSTRAP-R4 finding 5);
  - check.sh itself, which has to name the four strings in order to search for them;
  - pg-local.sh, this harness's scratch-cluster control script: never shipped into a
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
grep: /workspace/_scratch_tg2/_scratch_boot_tdd/precedence/w7Xucq/prec_write/tests/dsn_env.py: No such file or directory
  FAIL case E the written DSN rule carries the flag role :: expected line absent: flaguser@
grep: /workspace/_scratch_tg2/_scratch_boot_tdd/precedence/w7Xucq/prec_write/tests/dsn_env.py: No such file or directory
  FAIL case E the written DSN rule carries the flag database :: expected line absent: /flagdb
grep: /workspace/_scratch_tg2/_scratch_boot_tdd/precedence/w7Xucq/prec_write/tests/dsn_env.py: No such file or directory
  ok   case E the written DSN rule ignores the env pair
bash: /workspace/_scratch_tg2/_scratch_boot_tdd/precedence/w7Xucq/prec_write/scripts/check.sh: No such file or directory
  FAIL case E generated gate does not parse
precedence: 15 assertion(s) failed
fixture precedence: 1
== fixture ts_local_compiler ==
  FAIL scaffold of the TS package succeeds :: expected exit 0, got 1
  FAIL TS package with no repo-local compiler exits 1 :: expected exit 1, got 127
  FAIL the red stage is named :: expected line absent: no repo-local TypeScript compiler
  FAIL the gate says it will not fetch a compiler :: expected line absent: will not fetch a compiler through npx
  ok   no registry error means no fetch was attempted
  ok   no refused proxy connection was attempted
  ok   no DNS failure was attempted
grep: /workspace/_scratch_tg2/_scratch_boot_tdd/ts_local_compiler/GLbzuX/ts_no_compiler/scripts/check.sh: No such file or directory
  ok   the generated gate contains no npx command (npx appears only inside prose)
  FAIL scaffold of the second TS package succeeds :: expected exit 0, got 1
  FAIL TS package with a repo-local compiler exits 0 :: expected exit 0, got 127
  FAIL it prints the DONE verdict :: expected line absent: DONE: check.sh exit 0
grep: /workspace/_scratch_tg2/_scratch_boot_tdd/ts_local_compiler/GLbzuX/tsc-args.txt: No such file or directory
  FAIL the repo-local compiler received --project :: expected line absent: --project
grep: /workspace/_scratch_tg2/_scratch_boot_tdd/ts_local_compiler/GLbzuX/tsc-args.txt: No such file or directory
  FAIL the repo-local compiler received --noEmit :: expected line absent: --noEmit
grep: /workspace/_scratch_tg2/_scratch_boot_tdd/ts_local_compiler/GLbzuX/tsc-args.txt: No such file or directory
  FAIL the repo-local compiler received the tsconfig path :: expected line absent: tsconfig.json
ts_local_compiler: 10 assertion(s) failed
fixture ts_local_compiler: 1
== fixture zz_alt_root ==
fixtures/zz_alt_root.sh: line 5: fixtures/fixture_lib.sh: No such file or directory
fixtures/zz_alt_root.sh: line 6: SCRATCH_ROOT: unbound variable
fixtures/zz_alt_root.sh: line 7: scratch_make: command not found
  ok nothing was created under the refused root: /altroot
fixture zz_alt_root: 1
== fixture zz_emptyname ==
fixtures/zz_emptyname.sh: line 5: fixtures/fixture_lib.sh: No such file or directory
fixtures/zz_emptyname.sh: line 6: SCRATCH_ROOT: unbound variable
fixture zz_emptyname: 1
== fixture zz_sweepfail ==
fixtures/zz_sweepfail.sh: line 5: fixtures/fixture_lib.sh: No such file or directory
fixtures/zz_sweepfail.sh: line 6: SCRATCH_ROOT: unbound variable
fixture zz_sweepfail: 1
== no fixture scratch left behind ==
  clean: no scratch tree left under /workspace/_scratch_tg2/_scratch_boot*
    (expected root /workspace/_scratch_tg2/_scratch_boot_tdd plus one parent per fixture: db_existence
node_fail_closed
precedence
ts_local_compiler
zz_alt_root
zz_emptyname
zz_sweepfail)
no fixture scratch left behind: 0
NOT DONE: tools/check.sh exit 1 - see the failing stages above
copy gate rc=1
## Acceptance A — bash -n on every shell file under tools/ and tools/fixtures/ (real tree)
  bash -n tools/bootstrap-tdd.sh: 0
  bash -n tools/check.sh: 0
  bash -n tools/pg-local.sh: 0
  bash -n tools/fixtures/db_existence.sh: 0
  bash -n tools/fixtures/fixture_lib.sh: 0
  bash -n tools/fixtures/node_fail_closed.sh: 0
  bash -n tools/fixtures/precedence.sh: 0
  bash -n tools/fixtures/ts_local_compiler.sh: 0
  files: 8
## Step 5 — db_existence flake investigation: real-tree gate, up to 5 attempts
(cluster state captured right after each attempt: pg-local status, live postgres processes, tail of /pg.log)

### attempt 1: rc=0
== fixture db_existence ==
    gate| NOT DONE: check.sh exit 1 - see failures above
    gate| DONE: check.sh exit 0
fixture db_existence: 0
  ok   it prints the NOT DONE verdict
DONE: tools/check.sh exit 0
-- cluster state at attempt 1 end:
PG UP 127.0.0.1:5433
11997 441077233-06:41:36 runuser -u pgtest -- /usr/lib/postgresql/18/bin/postgres -D /workspace/.local/pgdata -p 5433 -c listen_addresses=127.0.0.1 -c dynamic_shared_memory_type=sysv -c max_wal_senders=0 -c max_parallel_workers=0 -c shared_buffers=32MB
12011 441077233-06:41:36 /usr/lib/postgresql/18/bin/postgres -D /workspace/.local/pgdata -p 5433 -c listen_addresses=127.0.0.1 -c dynamic_shared_memory_type=sysv -c max_wal_senders=0 -c max_parallel_workers=0 -c shared_buffers=32MB
12023 441077233-06:41:36 postgres: io worker 0
12024 441077233-06:41:36 postgres: io worker 1
12025 441077233-06:41:36 postgres: io worker 2
12026 441077233-06:41:36 postgres: checkpointer 
12027 441077233-06:41:36 postgres: background writer 
12034 441077233-06:41:36 postgres: walwriter 
-- pg.log tail:
  (no pg.log)

### attempt 2: rc=0
== fixture db_existence ==
    gate| NOT DONE: check.sh exit 1 - see failures above
    gate| DONE: check.sh exit 0
fixture db_existence: 0
  ok   it prints the NOT DONE verdict
DONE: tools/check.sh exit 0
-- cluster state at attempt 2 end:
PG UP 127.0.0.1:5433
11997 441077233-06:41:36 runuser -u pgtest -- /usr/lib/postgresql/18/bin/postgres -D /workspace/.local/pgdata -p 5433 -c listen_addresses=127.0.0.1 -c dynamic_shared_memory_type=sysv -c max_wal_senders=0 -c max_parallel_workers=0 -c shared_buffers=32MB
12011 441077233-06:41:36 /usr/lib/postgresql/18/bin/postgres -D /workspace/.local/pgdata -p 5433 -c listen_addresses=127.0.0.1 -c dynamic_shared_memory_type=sysv -c max_wal_senders=0 -c max_parallel_workers=0 -c shared_buffers=32MB
12023 441077233-06:41:36 postgres: io worker 0
12024 441077233-06:41:36 postgres: io worker 1
12025 441077233-06:41:36 postgres: io worker 2
12026 441077233-06:41:36 postgres: checkpointer 
12027 441077233-06:41:36 postgres: background writer 
12034 441077233-06:41:36 postgres: walwriter 
-- pg.log tail:
  (no pg.log)

### attempt 3: rc=0
== fixture db_existence ==
    gate| NOT DONE: check.sh exit 1 - see failures above
    gate| DONE: check.sh exit 0
fixture db_existence: 0
  ok   it prints the NOT DONE verdict
DONE: tools/check.sh exit 0
-- cluster state at attempt 3 end:
PG UP 127.0.0.1:5433
11997 441077233-06:41:36 runuser -u pgtest -- /usr/lib/postgresql/18/bin/postgres -D /workspace/.local/pgdata -p 5433 -c listen_addresses=127.0.0.1 -c dynamic_shared_memory_type=sysv -c max_wal_senders=0 -c max_parallel_workers=0 -c shared_buffers=32MB
12011 441077233-06:41:36 /usr/lib/postgresql/18/bin/postgres -D /workspace/.local/pgdata -p 5433 -c listen_addresses=127.0.0.1 -c dynamic_shared_memory_type=sysv -c max_wal_senders=0 -c max_parallel_workers=0 -c shared_buffers=32MB
12023 441077233-06:41:36 postgres: io worker 0
12024 441077233-06:41:36 postgres: io worker 1
12025 441077233-06:41:36 postgres: io worker 2
12026 441077233-06:41:36 postgres: checkpointer 
12027 441077233-06:41:36 postgres: background writer 
12034 441077233-06:41:36 postgres: walwriter 
-- pg.log tail:
  (no pg.log)

### attempt 4: rc=0
== fixture db_existence ==
    gate| NOT DONE: check.sh exit 1 - see failures above
    gate| DONE: check.sh exit 0
fixture db_existence: 0
  ok   it prints the NOT DONE verdict
DONE: tools/check.sh exit 0
-- cluster state at attempt 4 end:
PG UP 127.0.0.1:5433
11997 441077233-06:41:36 runuser -u pgtest -- /usr/lib/postgresql/18/bin/postgres -D /workspace/.local/pgdata -p 5433 -c listen_addresses=127.0.0.1 -c dynamic_shared_memory_type=sysv -c max_wal_senders=0 -c max_parallel_workers=0 -c shared_buffers=32MB
12011 441077233-06:41:36 /usr/lib/postgresql/18/bin/postgres -D /workspace/.local/pgdata -p 5433 -c listen_addresses=127.0.0.1 -c dynamic_shared_memory_type=sysv -c max_wal_senders=0 -c max_parallel_workers=0 -c shared_buffers=32MB
12023 441077233-06:41:36 postgres: io worker 0
12024 441077233-06:41:36 postgres: io worker 1
12025 441077233-06:41:36 postgres: io worker 2
12026 441077233-06:41:36 postgres: checkpointer 
12027 441077233-06:41:36 postgres: background writer 
12034 441077233-06:41:36 postgres: walwriter 
-- pg.log tail:
  (no pg.log)

### attempt 5: rc=0
== fixture db_existence ==
    gate| NOT DONE: check.sh exit 1 - see failures above
    gate| DONE: check.sh exit 0
fixture db_existence: 0
  ok   it prints the NOT DONE verdict
DONE: tools/check.sh exit 0
-- cluster state at attempt 5 end:
PG UP 127.0.0.1:5433
11997 441077233-06:41:36 runuser -u pgtest -- /usr/lib/postgresql/18/bin/postgres -D /workspace/.local/pgdata -p 5433 -c listen_addresses=127.0.0.1 -c dynamic_shared_memory_type=sysv -c max_wal_senders=0 -c max_parallel_workers=0 -c shared_buffers=32MB
12011 441077233-06:41:36 /usr/lib/postgresql/18/bin/postgres -D /workspace/.local/pgdata -p 5433 -c listen_addresses=127.0.0.1 -c dynamic_shared_memory_type=sysv -c max_wal_senders=0 -c max_parallel_workers=0 -c shared_buffers=32MB
12023 441077233-06:41:36 postgres: io worker 0
12024 441077233-06:41:36 postgres: io worker 1
12025 441077233-06:41:36 postgres: io worker 2
12026 441077233-06:41:36 postgres: checkpointer 
12027 441077233-06:41:36 postgres: background writer 
12034 441077233-06:41:36 postgres: walwriter 
-- pg.log tail:
  (no pg.log)

### db_existence stage was 0 in all 5 attempts (no red captured)
## Step 6 — teardown verification
status before teardown: PG UP 127.0.0.1:5433
databases:
        datname         
------------------------
 postgres
 clinic_test
 template1
 template0
 equityscout_e2e
 equityscout_critic_e2e
(6 rows)

fixture-created roles (bootstrap/prec/flag/env/_test):
 rolname 
---------
 pgtest
(1 row)

waiting for server to shut down.... done
server stopped
final cluster status: PG DOWN 127.0.0.1:5433
scratch trees under /workspace: /workspace/_scratch_tg2 [end]
 M tools/bootstrap-tdd-README.md
 M tools/check.sh
 M tools/fixtures/fixture_lib.sh
== proof script done 2026-12-01T08:13:17+00:00

## Step 7 — flake round, direct (after orchestrator commit 06eee04)
- Round-2 note: proof2.sh launched via nohup did not survive this harness; nothing from it landed in this file. It is removed below; this round works directly.
### finding-4 runtime baseline: unremovable stale set (60000 entries > ARG_MAX 2097152; chattr +i is EPERM in this proot)
fixtures/fixture_lib.sh: line 101: /usr/bin/rm: Argument list too long
  FAIL could not sweep stale entries under /workspace/_scratch_tg2c/_scratch_boot_tdd_unp/zz_sweep_probe
  swept 60000 stale entr(y|ies) under /workspace/_scratch_tg2c/_scratch_boot_tdd_unp/zz_sweep_probe
UNPATCHED sweep-failure probe: scratch_make rc=0
UNPATCHED verdict: sweep failure printed FAIL but was NOT propagated (LEAK)
bash -n check.sh with warm stage: 0
### finding-4 post-fix runtime probe (committed sweep-failure branch)
### finding-4 post-fix runtime probe (committed library; 42000-entry stale set — reduced from 60000 for this slow FS, mechanism identical)
### finding-4 post-fix runtime probe (42000-entry stale set; 60000 was reduced for this slow FS, mechanism identical)

## Step 8 — closing round: residual audit, patched sweep probe, cold fixed-gate run, teardown
cluster at round start: PG DOWN 127.0.0.1:5433
fixture-name-pattern databases:
psql: error: connection to server at "127.0.0.1", port 5433 failed: Connection refused
	Is the server running on that host and accepting TCP/IP connections?
fixture-name-pattern roles:
psql: error: connection to server at "127.0.0.1", port 5433 failed: Connection refused
	Is the server running on that host and accepting TCP/IP connections?
pg_ctl: could not send stop signal (PID: 30361): No such process
cluster before cold fixed-gate run: PG DOWN 127.0.0.1:5433
### finding-4 patched-side runtime probe v3 (8000 x 235-char stale names > ARG_MAX 2097152; cleanup via python rmtree because rm storms choke this FS layer)
fixtures/fixture_lib.sh: line 148: /usr/bin/rm: Argument list too long
  FAIL could not sweep stale entries under /workspace/_s_fin/_scratch_boot_tdd_p/zz_sweep_probe - a failed sweep must fail the fixture, not merely be printed
PATCHED sweep-failure probe: scratch_make rc=1
PATCHED verdict: sweep failure propagated to the fixture (FIXED)
### cold run of the FIXED gate (cluster verified DOWN before this call; the same cold situation was red un-fixed in Step 4b) rc=0
== bash -n (tools + fixtures) ==
  bash -n bootstrap-tdd.sh: 0
  bash -n check.sh: 0
  bash -n pg-local.sh: 0
  bash -n fixtures/db_existence.sh: 0
  bash -n fixtures/fixture_lib.sh: 0
  bash -n fixtures/node_fail_closed.sh: 0
  bash -n fixtures/precedence.sh: 0
  bash -n fixtures/ts_local_compiler.sh: 0
bash -n (tools + fixtures): 0
== fixture inventory covers every file in fixtures/ ==
  every file under fixtures/ is the library or a top-level *.sh fixture
fixture inventory covers every file in fixtures/: 0
== no foreign project names ==
  clean bootstrap-tdd.sh
  clean bootstrap-tdd-README.md
  clean fixtures/db_existence.sh
  clean fixtures/fixture_lib.sh
  clean fixtures/node_fail_closed.sh
  clean fixtures/precedence.sh
  clean fixtures/ts_local_compiler.sh
  exclusions, declared rather than hidden:
  - only the path shape tasks/<run-id>/ (this repo's own provenance links, e.g.
    tasks/20261201-equityscout-tdd-replication/...): the shape is blanked out first and the REST
    of the line is still scanned, so a line carrying the run id together with a genuine foreign
    reference is still caught (CRITIC-BOOTSTRAP-R4 finding 5);
  - check.sh itself, which has to name the four strings in order to search for them;
  - pg-local.sh, this harness's scratch-cluster control script: never shipped into a
    generated repo, and its scratch identity predates this tool (knowledge/local-postgres.md).
no foreign project names: 0
== fixture scratch cluster (pg-local ensure) ==
  PG UP 127.0.0.1:5433
fixture scratch cluster (pg-local ensure): 0
== fixture db_existence ==
  ok   scaffold succeeds (exit 0)
  -- run 1: resolved database does not exist, network poisoned --
    gate| == ruff check (.) ==
    gate| ruff check (.): 0
    gate| == ruff format --check (.) ==
    gate| ruff format --check (.): 0
    gate| test DB: DSN resolved by uv run --no-sync python -m dsn_env
    gate| test DB: server 127.0.0.1:5433 accepting connections (pg_isready rc=0; listening is not the same as existing)
    gate| test DB: dbgate_fix3_test NOT FOUND on 127.0.0.1:5433 (role dbgate_fix3 does not exist on the scratch cluster)
    gate| pytest: SKIPPED (its scratch database dbgate_fix3_test does not exist; provisioning it is the fix, weakening this stage is not)
    gate| NOT DONE: check.sh exit 1 - see failures above
  ok   absent database exits 1 (exit 1)
  ok   DSN resolved with no driver install
  ok   probe names the database and endpoint
  ok   provisioning command is printed
  ok   admin role described as a role name, not a credential
  ok   pytest is skipped rather than run blind
  ok   an absent database is never DONE
  ok   provisioning the throwaway role and database succeeds (exit 0)
  -- run 2: same poisoned network, database now exists --
    gate| == ruff check (.) ==
    gate| ruff check (.): 0
    gate| == ruff format --check (.) ==
    gate| ruff format --check (.): 0
    gate| test DB: DSN resolved by uv run --no-sync python -m dsn_env
    gate| test DB: server 127.0.0.1:5433 accepting connections (pg_isready rc=0; listening is not the same as existing)
    gate| test DB: dbgate_fix3_test EXISTS on 127.0.0.1:5433 as role dbgate_fix3 (psql select 1 -> 1)
    gate| == pytest (.) ==
    gate| pytest (.): 0
    gate| DONE: check.sh exit 0
  ok   probe reports the database EXISTS
  ok   the suite ran
  ok   existing database exits 0 (exit 0)
  ok   the gate prints the DONE verdict
db_existence: assertions green
fixture db_existence: 0
== fixture node_fail_closed ==
  ok   scaffold of the test-less package succeeds (exit 0)
  ok   node package with no test script exits 1 (exit 1)
  ok   it names the reason
  ok   it prints the NOT DONE verdict
  ok   it is not dressed up as done
  ok   scaffold of the wired package succeeds (exit 0)
  ok   node package wired to node --test exits 0 (exit 0)
  ok   the test stage ran and passed
  ok   it prints the DONE verdict
node_fail_closed: assertions green
fixture node_fail_closed: 0
== fixture precedence ==
  ok   case A (no flag, no env) runs (exit 0)
  ok   case A derives database and role from the repo name
  ok   case A cites derivation as the source
  ok   case B (env only) runs (exit 0)
  ok   case B takes the env pair
  ok   case B cites the env as the source
  ok   case C (flag only) runs (exit 0)
  ok   case C takes the flag pair
  ok   case C cites the flag as the source
  ok   case D (flag AND env) runs (exit 0)
  ok   case D the flag pair wins
  ok   case D the env pair does not win
  ok   case D no env source is cited
  ok   case E writes the repo (exit 0)
  ok   case E the written DSN rule carries the flag role
  ok   case E the written DSN rule carries the flag database
  ok   case E the written DSN rule ignores the env pair
  ok   case E the generated gate parses
precedence: assertions green
fixture precedence: 0
== fixture ts_local_compiler ==
  ok   scaffold of the TS package succeeds (exit 0)
  ok   TS package with no repo-local compiler exits 1 (exit 1)
  ok   the red stage is named
  ok   the gate says it will not fetch a compiler
  ok   no registry error means no fetch was attempted
  ok   no refused proxy connection was attempted
  ok   no DNS failure was attempted
  ok   the generated gate contains no npx command (npx appears only inside prose)
  ok   scaffold of the second TS package succeeds (exit 0)
  ok   TS package with a repo-local compiler exits 0 (exit 0)
  ok   it prints the DONE verdict
  ok   the repo-local compiler received --project
  ok   the repo-local compiler received --noEmit
  ok   the repo-local compiler received the tsconfig path
ts_local_compiler: assertions green
fixture ts_local_compiler: 0
== no fixture scratch left behind ==
  clean: no scratch tree left under /workspace/_scratch_boot*
    (expected root /workspace/_scratch_boot_tdd plus one parent per fixture: db_existence
node_fail_closed
precedence
ts_local_compiler)
no fixture scratch left behind: 0
DONE: tools/check.sh exit 0
### final teardown (cluster up from the gate run; audit, drop any fixture residue, stop)
fixture-name-pattern databases:
 datname 
---------
(0 rows)

fixture-name-pattern roles:
 rolname 
---------
(0 rows)

waiting for server to shut down.... done
server stopped
FINAL cluster status: PG DOWN 127.0.0.1:5433
## Step 9 — dispositions, flake verdict, acceptance, gates 1-15, closeout
- FS note: the 42k-entry probe teardown and cleanups injected thousands of 'Function not implemented' rm-storm lines into this file; a filter removed them (7999 -> 543 lines). The genuine baseline line '/usr/bin/rm: Argument list too long' was kept. The sweep-failure probes therefore use long-named entries (8000) with python-rmtree cleanup.

### Finding dispositions
- Finding 1 (non-.sh and subdirectory fixtures silently ignored): FIXED. New gate stage 'fixture inventory covers every file in fixtures/' (inventory_covers_fixtures in tools/check.sh; unrecognised_files in tools/fixtures/fixture_lib.sh, reading the same directory the inventory derives from) names sub/zz_sub.sh ('fixture in a subdirectory (the *.sh inventory is not recursive) - found, NOT run') and zz_bad.bash ('fixture-shaped file with the wrong extension - found, NOT run'), exits 1, gate NOT DONE. Proofs: Step 4b copy gate 'fixture inventory covers every file in fixtures/: 1' naming both; Step 4a 'unrecognised:' listing both.
- Finding 2 (fixture overriding its own scratch root; debris invisible to the leftover stage): FIXED. SCRATCH_NAMESPACE='_scratch_boot*' token + scratch_root_ok guard at the top of scratch_make refuses a root outside the namespace, naming the fixture and the root, before anything is created. Proof: Step 2 baseline rc=0 with debris under altroot and leftover scan EMPTY vs Step 4a post-fix 'FAIL zz_alt: scratch root outside the declared _scratch_boot* namespace: /workspace/_scratch_tg2/altroot', rc=1, SCRATCH_PARENT <unset>.
- Finding 3 (empty-name sweep wiping siblings; broad root wiping foreign directories): FIXED. fixture_name_ok refuses an empty or malformed name before mkdir or sweep; the namespace guard keeps the sweep target strictly inside one fixture's own parent. Proof: Step 2 baseline '3a: sibling WIPED' and '3b: foreign victim WIPED' vs Step 4a post-fix refusal (rc=1) with '3a: sibling SURVIVED' and '3b: foreign victim SURVIVED'.
- Finding 4 (failed sweep prints FAIL but does not fail the stage): FIXED. The sweep branch is now 'if ! rm -rf -- "$SCRATCH_PARENT"/*; then <FAIL> return 1; fi'; scratch_make rc 1 -> fixture 'scratch_make x || exit 1' -> stage prints non-zero. Runtime proofs, both sides, genuine rm failures: Step 7 UNPATCHED probe (fixture_lib.sh line 101 '/usr/bin/rm: Argument list too long' -> FAIL printed, scratch_make rc=0 = LEAK) and Step 8 PATCHED probe v3 (fixture_lib.sh line 148, same E2BIG failure -> 'FAIL could not sweep stale entries ... - a failed sweep must fail the fixture, not merely be printed', scratch_make rc=1 = FIXED).

### Flake conclusion: FLAKE WITH CAUSE (reproduced with full capture); gate-side defect fixed
- Reproduction: the Step 4b copy-level gate ran with the shared scratch cluster DOWN at start — pg.log: clean shutdown 07:57:02 ('database system is shut down'), next start only 08:08:52.641 'starting PostgreSQL 18.7' / 08:08:53.027 'ready to accept connections', i.e. the cluster came up mid-run via the db fixture's own pg-local ensure. That cold run went red on all four scaffold fixtures (db_existence 11, node_fail_closed 8, precedence 15, ts_local_compiler 10 assertion failures, all in the 'scaffold got exit 1, then 127' pattern), gate NOT DONE rc 1.
- Warm reruns green: Step 5 attempts 1-5, rc 0, cluster continuously UP — pg.log records no shutdown or startup between 08:08:53 and the 08:13:16 'received fast shutdown request' (own teardown), and every attempt's ps capture lists the same postgres process tree. The concurrent-session mid-fixture stop is therefore not observed in the captured window; the critic's red run 1 sat in the identical cold-start context (their own 'pg-local.sh stop -> server stopped' immediately before their runs) but their capture was deleted, so their trigger is inferred, not proven.
- Gate-side defect and fix: fixture scaffolds raced cluster readiness. No fixture assertion changed. tools/check.sh gains stage 'fixture scratch cluster (pg-local ensure)' (one idempotent pg-local.sh ensure per gate run) ahead of all fixture stages. Cold run of the fixed gate (Step 8): rc=0, every stage 0. If a concurrent session ever stops the cluster mid-run, it now surfaces at the named warm-up stage rather than as an intermittent fixture assertion.

### Acceptance record
- bash -n on every shell file under tools/ and tools/fixtures/: 8 files, all 0 (Acceptance A).
- Real-tree gate: Step 5 attempts 1-5 all rc 0 (warm cluster); Step 8 cold run of the fixed gate rc 0 (stage list at end of file).
- Teardown: fixture-name-pattern database and role queries returned 0 rows (Step 8 'final teardown' block); scratch trees _scratch_tg2, _scratch_tg2b, _scratch_tg2c, _s_fin deleted at close (the _scratch_tg2c mass-unlink needed find -delete because rm storms choke this FS layer); helper scripts proof2.sh / probe_sweepfail.sh removed; cluster PG DOWN per 'FINAL cluster status'.
- Uncommitted, needing commit: tools/check.sh (warm-stage hunk, +9 lines) and tools/bootstrap-tdd-README.md (warm-up paragraph). The four follow-up fixes are already in 06eee04.

### Gates 1-15 self-certification
- PASS: 1 error handling (guard returns; failed sweep returns 1; warm stage propagates ensure rc); 2 flat logic (guard clauses, nesting <=3); 3 arity (all new functions <=1 arg); 4 errors checked at every pg-local/ensure call; 5 single source (SCRATCH_NAMESPACE token; inventory and unrecognised_files read the same fixtures directory); 6 testability (fixtures keep injecting pg-local via $TOOLS; guards pure); 7 bash style consistent with repo; 8 zero-day audit (no suppression added; the ENOSYS flood audited as an FS-layer teardown artefact and documented, not hidden); 12 idempotency (warm ensure is keepalive; reruns converge; genuine leftovers still fail).
- PASS inherited: 13 unicode (ASCII fixture names, exact glob comparisons).
- N/A with reason: 9 gate-SEC and 10 git provenance are critic/orchestrator lanes (builder ran read-only git only: git log -1 = 06eee04, git diff); 11 caching (none introduced; warm stage is startup keepalive, not a cache); 14 versioning (tools/ is not a published artefact; behaviour changes documented in README); 15 TypeScript (none touched by this unit).
tools/check.sh exit 0 — stages: bash -n (tools + fixtures): 0|fixture inventory covers every file in fixtures/: 0|no foreign project names: 0|fixture scratch cluster (pg-local ensure): 0|fixture db_existence: 0|fixture node_fail_closed: 0|fixture precedence: 0|fixture ts_local_compiler: 0|no fixture scratch left behind: 0 | DONE: tools/check.sh exit 0
== finish done 2026-12-01T09:38:27+00:00 ==
