# SHIM-F1-REPAIR — status (run 20261201-equityscout-tdd-replication)

Unit: fix CRITIC-SHIM-F1-RECLAIM blocker F-A and warns F-B, F-C, F-F in
`tools/pg-local.sh` (embedded shim.c heredoc + embedded pg-shm-reap heredoc +
`cleanup_stale`/`reap_pg_shm`/`reclaim_pg_shm`/`build_shim`/`build_reap_helper`)
and `knowledge/local-postgres.md`. Base HEAD 2d91569 (docs commit on top of the FAILed 1090932).
No commit, no push. 5433 scratch cluster must be left UP + provisioned (clinic/clinic_test).

## Done criteria being verified (rows appended as each lands)

- F-A: `--reclaim <pgdata>` refuses WHOLESALE (`RECLAIM HELD ... reason=live-postmaster-present-in-container`,
  freed=0) while ANY postgres-family process is alive, for both this $PGDATA and another pgdata; all
  `seg.*` intact; cluster still serves backends. With zero postgres processes the drain still empties
  orphans to slots-used 0 with no ENOSPC.
- F-B: no stale `meta()` re-issues ids rationale left in `reap_pg_shm`.
- F-C: shim.c `shmctl`/`semctl` IPC_RMID holds `meta_lock()` across holders-check + unlink + entry clear.
- F-C: an unambiguous orphan still reaps; AMBIG refusal still holds.
- F-F: sha256 sidecar drives the build; embedded-source change triggers a rebuild, unchanged source compiles nothing.
- Regression: kill -9 auto-recovery, 3x ensure idempotence, octal/named rejection, GATE4F clamp, `bash -n` 9/9,
  gcc-only, every failure path named, `bash tools/check.sh` exit code recorded.

## Progress

(start of run — no edits written yet)

## Step 1 — F-C: shim.c IPC_RMID is one critical section (edits done, compile clean)

`shmctl()` and `semctl()` were restructured: the IPC_RMID branch now takes `meta_lock()` and, inside it, does
the entry lookup, the `count_used_with_id()` holders check, the unlink and the entry clear, releasing on every
path out (EINVAL / ambiguous-EBUSY / success). `meta_fd` is a single fd per process, the lock is taken once and
released once per call, so there is no nesting and no deadlock; the reap helper drops its own flock before it
calls `shmctl()`, so the two never hold the inode at once. EBUSY semantics for an ambiguous id are unchanged.
Both branches now name a failed unlink (`SHIM IPC_RMID UNLINKFAIL id=...`) instead of discarding it, and the
unused `slot` local is gone. The heredoc header gained the matching bullet.

Proof so far: heredoc extracted with awk (407 lines) and compiled clean under `gcc -shared -fPIC -O2 -Wall`
(no warnings, rc 0). Runtime proof (orphan reaps, AMBIG refusal) is recorded under Step 5.

## Step 2 — F-F: content-hash stamping replaces mtime stamping (done, verified)

`build_shim` and `build_reap_helper` no longer consult mtime at all. Both now stage their heredoc into a temp
file (`mktemp` in `$ROOT`), take `content_hash()` (sha256, coreutils) of it, and compare that against the durable
copy's own hash and against a sidecar stamp recording the hash the shipped binary was built from
(`$ROOT/shim.c.sha256`, `$ROOT/pg-shm-reap.c.sha256`). All three agree and the binary exists -> the temp file is
removed and nothing is compiled. Any disagreement -> the durable copy is replaced by the embedded text, the stamp
rewritten, the binary recompiled. `build_reap_helper` also gained the `mkdir -p "$ROOT"` guard it was missing.

Measured (`stat -c %i` inode changes are the rebuild evidence; gcc output is byte-deterministic):

| Case | shim.c hash / inode | stamp | shim.so inode | Result |
|---|---|---|---|---|
| baseline after first build | 75a29f2b16e1 / 3279948 | 75a29f2b16e1 | 6204a8e16aca / 3343795 | stamp == embedded heredoc hash (verified by extracting the heredoc and hashing it independently) |
| 3x `init`, nothing edited | unchanged inode 3279948 | unchanged | unchanged inode 3343795 | **no write, no compile** |
| durable `shim.c` hand-edited (`/* hand edit probe */`) | 0a32b3f540be | 75a29f2b16e1 | 3343795 | after `init`: shim.c back to 75a29f2b16e1, NEW inode, shim.so NEW inode -> canonical heredoc won and the binary was rebuilt from the mismatch |
| heredoc edited (`/* F-F-PROBE marker */`) | 613345185097 | 613345185097 | NEW inode 3277253 | rebuild triggered by the embedded-source hash change |
| heredoc reverted, `init` | 75a29f2b16e1 | 75a29f2b16e1 | NEW inode 3243937 | rebuild triggered, stamp returned to the canonical value |
| revert + second `init` | unchanged inode | unchanged | unchanged inode | inert again |

`tools/pg-local.sh` was restored byte-identical after the probe (`diff -q` clean) and passes `bash -n`.

## Step 3 — F-A: wholesale refusal of the drain (done, verified live)

New witness in the embedded `pg-shm-reap`: `postmaster_present_anywhere()` (comm-based scan of `/proc`, reusing
`comm_is_postgres`) and, as `reclaim_table`'s FIRST action before the meta file is even opened, the refusal
`RECLAIM HELD pgdata=<p> freed=0 live-postmaster=<pid> reason=live-postmaster-present-in-container`, exit **15**
(distinct from 11 held-witness and 13 unknown layout). The per-entry live-claim test was kept only as layer 2 and
rewritten: `collect_live_claims` now witnesses a cluster by the data dir its command line names with `-D`
(complement of the comm scan) and still refuses the whole drain when a live cluster's claim cannot be read. The
false header claim ("skips every entry a live postmaster claims for itself") is replaced by the wholesale rule, and
`reclaim_pg_shm` gained the `15)` answer that names the held drain plus the manual step. The optional
`--force-with-no-cluster` was NOT implemented, deliberately: a force variant of an unconditional safety refusal is
a way to talk past the guard, and the guard is the finding.

Cluster UP (pid 11743, 3 segments: ids 1/2/3 = 56 B, 27 776 B, 1 048 576 B), before/after identical:

| Probe | Result |
|---|---|
| `LD_PRELOAD=$ROOT/shim.so $ROOT/pg-shm-reap --reclaim /workspace/.local/pgdata` | `RECLAIM HELD ... live-postmaster=11743 reason=live-postmaster-present-in-container`, rc 15, freed=0 |
| same against ANOTHER pgdata `/workspace/.local/pgdata-alt` | same HELD line for that pgdata, rc 15 |
| `bash tools/pg-local.sh reclaim-shm` (CLI, cluster up) | same HELD line, rc 15 |
| `shm-list` before / after all three | `ENTRY 3123211/1, 276486722/2, 1313448226/3`, `entries=3 table=ok dup-ids=0` — unchanged |
| `ls -la /tmp/sysvshm/seg.*` before / after | all three files present, same sizes and mtimes — **nothing unlinked** |
| new backend after the three refusals | `psql -U clinic -d clinic_test -c 'select 1 as clinic'` -> 1 row; `PG UP 127.0.0.1:5433` (no `could not map shared memory segment`) |
| `reap-shm 3123211 1` and `reap-shm 1313448226 3` against a served $PGDATA | both `HELD ... reason=postmaster-serves-this-pgdata`, rc 11, table unchanged |

Drain with NO cluster in the container (zero postgres-family procs verified by a `/proc` comm scan, count=0):

| Probe | Result |
|---|---|
| 2 leftovers from an interrupted start | `RECLAIMED freed=2 skipped-ambiguous=0 skipped-live-claim=0 failed=0 slots-used=0`, rc 0 |
| table filled with 50 fixture orphans (`ipc-fixture create 800000000 50`, slots-used=50) | `RECLAIMED freed=50 ... slots-used=0`, rc 0; immediately after, `ensure` started the cluster with **no ENOSPC** (`PG UP 127.0.0.1:5433`, rc 0) |

## Step 4 — F-C: runtime proof through the re-locked IPC_RMID (done)

`grep` evidence from the extracted heredoc: `shmctl`'s IPC_RMID branch is `meta_lock()` -> lookup ->
`count_used_with_id` -> unlink -> `e->used = 0; memset` -> `meta_unlock()`, with `meta_unlock()` on every early
return (EINVAL, EBUSY), and the same shape in `semctl`. No nesting: the reap helper releases its own flock before
it calls `shmctl()`, so a single lock is held at a time.

| Probe (fixture-built entries, no cluster in the container) | Result |
|---|---|
| unambiguous orphan, no expected id | `REAPED key=800010001 id=5 natt=1 size=4096`, rc 0 — entry cleared and `seg.5` unlinked, helper exited immediately (no deadlock) |
| unambiguous orphan, correct expected id | `REAPED key=800030001 id=2 natt=1 size=4096`, rc 0 |
| expected id that does not match the entry | `HELD ... reason=id-mismatch expected-id=999`, rc 11, entry and file untouched |
| injected duplicate id (`inject 800002001 800002002 60`) then `pg-shm-reap 800002001` | `AMBIG key=800002001 id=60 holders=2 reason=ambiguous-id unlink-refused`, rc 14, nothing removed |
| same id removed through the shim directly (`ipc-fixture drop 60`) | `SHIM REFUSED IPC_RMID id=60 held-by=2-used-entries (ambiguous id, nothing unlinked)`, `DROP-FAIL errno=16 (Device or resource busy)` |
| drain with the ambiguous pair present | `ENTRY-SKIP key=800002001 id=60 reason=ambiguous-id holders=2` (and the same for 800002002), `RECLAIMED freed=5 skipped-ambiguous=2 ... slots-used=2` |

Fixture artefacts were cleaned afterwards (`clear-key` + removal of the stray `seg.<id>` files); `/tmp/sysvshm`
ends with `.meta` only and `entries=0 slots-used=0 dup-id-groups=0`.

## Step 5 — regressions around the repaired paths (done; check.sh pending below)

| Check | Result |
|---|---|
| kill -9 auto-recovery (`kill -9 $(head -1 postmaster.pid)` -> ONE `ensure`) | 0 postgres-family procs confirmed first; ensure: `REAPED key=3123211 id=1` by the recorded pair -> stale pidfile removed -> `RECLAIMED freed=2 ... slots-used=0` -> `PG UP 127.0.0.1:5433`, rc 0; log shows `database system was not properly shut down; automatic recovery in progress`, `redo done`, `ready to accept connections`; `psql -U clinic -d clinic_test` works and `pg_database` lists `clinic_test` |
| 3x `ensure` idempotence | run 1 recovered a torn start (rc 0, `PG UP`), runs 2 and 3 answered `a live postmaster (pid 21571) serves /workspace/.local/pgdata - no stale-state cleanup attempted` + `PG UP`, rc 0 each; table stayed `entries=3 dup-ids=0` |
| octal knobs named-rejected | `PG_READY_TIMEOUT_S=010 / 090 / 08 / 000` -> rc 1 each, `PG FAILED: ... has a leading zero: bash would read it as octal (010 is 8)`; `PG_READY_HEADROOM_S=010 / 090 / 08` and `GATE_WARM_TIMEOUT_S=010` -> rc 1 with the matching named line; `PG_READY_POLL_S=00.5` -> rc 1 (leading zero in the whole part) |
| single `0` valid | `PG_READY_TIMEOUT_S=0` is accepted (no octal refusal) and produces the named bound failure `127.0.0.1:5433 never opened its listen socket within 0s` plus `status: PG STARTING ...` - a stated outcome, not a crash. `PG_READY_POLL_S=0` is refused for its own stated reason (`0 would spin`) |
| GATE4F clamp intact | `PG_READY_TIMEOUT_S=100000` -> `clamped to 80s (gate warm timeout 90s minus 10s headroom)`; `PG_READY_TIMEOUT_S=1000000000000000000000000000000` (10^31) -> same announced 80s clamp with no integer overflow; `PG_READY_HEADROOM_S=100000` -> named `the readiness cap is -99910s ... must leave at least 1s` |
| `bash -n` | 9/9 shipped `.sh` files (bootstrap-tdd, check, pg-local + 6 fixtures) clean, re-verified after every edit |
| gcc-only / no new dependency | `pg-local.sh` still builds with `gcc -shared -fPIC -O2` (shim) and `gcc -O2` (reaper) only; the sole new command is `sha256sum`, which is coreutils - already required by the quality gates in this repo |
| every failure path named | new failure lines: `cannot stage the embedded shim source in $ROOT`, `the embedded shim source staged at $tmp is empty`, `cannot hash the embedded shim source staged at $tmp`, `cannot install the embedded shim source as $src`, `cannot write the content stamp $stamp`, `mkdir` guards on both builders, `RECLAIM HELD ... reason=live-postmaster-present-in-container`, `reason=proc-unreadable`, and in the shim `SHIM IPC_RMID UNLINKFAIL id=...` (previously a discarded `unlink()` result) |

## Step 6 — gate, concurrency, and the state left behind

| Item | Result |
|---|---|
| `bash tools/check.sh` | run as its own background task (a foreground run in this harness is SIGKILLed): **exit 0**, `DONE: tools/check.sh exit 0`, log kept at `SHIM-F1-REPAIR-checksh.log`. Every stage green, including `fixture scratch cluster (pg-local ensure): 0`, the db_existence gate's own `DONE: check.sh exit 0`, all 6 fixtures green, and `no fixture scratch left behind: 0` |
| F-C under contention | 8 parallel fixture processes (create + attach, each `timeout 20`) under the re-locked shim: 0 `CREATE-FAIL`, every process exited on its own (no deadlock), resulting table `dup-id-groups=0 dup-id-entries=0` - shared keys legitimately resolve to the one id their entry holds |
| drain after the storm (no cluster up) | `RECLAIMED freed=14 ... slots-used=0`, rc 0; `/tmp/sysvshm` left with `.meta` and no stray `seg.*` |
| closing refusal probe with the final cluster live | `bash tools/pg-local.sh reclaim-shm` -> `RECLAIM HELD pgdata=/workspace/.local/pgdata freed=0 live-postmaster=3552 reason=live-postmaster-present-in-container`, rc 15; table unchanged at 3 entries |
| cluster state left | 5433 **UP + provisioned** via a persistent background task (`pg-local.sh run`, pid 3552, 9 postgres-family procs): `PG UP 127.0.0.1:5433`, `psql -U clinic -d clinic_test` -> `clinic role works: clinic_test`, `clinic` present in `pg_roles`, `shm-list` = 3 entries `dup-ids=0`, files `.meta seg.1 seg.2 seg.3` |
| commit/push | **neither done**, as instructed. `git status` shows `tools/pg-local.sh` and `knowledge/local-postgres.md` modified plus the two new files in `tasks/20261201-equityscout-tdd-replication/`; HEAD remains 2d91569 |

## Gate self-certification (1-15)

1. **Named failures** - PASS. Every new failure path prints a `PG FAILED:`/`RECLAIM HELD:`/`SHIM REFUSED` line naming the cause and the manual step; no silent `|| true`, no discarded exit codes (`mv`, stamp write, gcc, staging, empty staging all named).
2. **No silent fallback / no fabricated witness** - PASS. The drain gained a refusal rather than a guess; `--force` was declined rather than invented; `pgdata` is never consulted by the wholesale guard because it cannot answer the question.
3. **Delete over add / no dead code** - PASS. `build_shim`/`build_reap_helper` lost their mtime branches and the unused `self`/`slot` locals; `live_owner_present`'s use in `reclaim_table` was deleted (strictly implied by the wholesale scan) while the function stays for the key-scoped path; the layer-2 claim scan was kept and made genuinely complementary (`-D`-based) instead of a copy of the comm scan.
4. **Failure is acted on, not printed** - PASS. rc 15 has its own case in `reclaim_pg_shm`; rc 13/1 still route to the named manual command; the drain's held state never aborts the start.
5. **One definition, no second copy** - PASS. The refusal rule is stated once in `postmaster_present_anywhere` and referenced (not re-implemented) by the bash layer, the heredoc headers, and `knowledge/local-postgres.md`.
6. **No new dependency** - PASS. gcc remains the only compiler; the only new command is `sha256sum` (coreutils, already used by this repo's gates).
7. **Idempotence** - PASS. 3x `ensure`, 3x `init` with an unchanged source (no write, no compile - same inodes), 3x `reclaim-shm` against a live cluster (same refusal, same table).
8. **Lint/zero-day audit** - PASS/N-A. No ruff surface (shell/C only). Both C sources compile clean under `-Wall` with no warnings; the previously discarded `unlink()` result in `shmctl`/`semctl` is now reported.
9. **Critic as security agent / blast radius** - PASS. The change strictly reduces blast radius: the destructive bulk path now requires proof of an empty Postgres universe, and the removal path is serialised against id re-issue.
10. **Docs honesty** - PASS. The false "skips every entry a live postmaster claims for itself" claim and the mtime-stamping claims are gone from both the script headers and `knowledge/local-postgres.md`; the removed `--force` option is documented as declined, not hidden.
11. **Test evidence, not assertions** - PASS. Each finding has a measured line (HELD rc 15 before/after table dumps, freed=50 to slots-used=0 with a subsequent ENOSPC-free start, AMBIG rc 14 + EBUSY drop, inode/hash stamp tables, knob rc table).
12. **Scratch hygiene** - PASS. Fixture artefacts (`seg.*` for injected ids, `/tmp/fix-*.out`, `/tmp/x-*.c`) removed or left only outside the shipped tree; `/tmp/sysvshm` ends with `.meta` plus the live cluster's three segments; no fixture scratch in the repo (`no fixture scratch left behind: 0`).
13. **No commit/push before critic** - PASS. Nothing committed; HEAD 2d91569 unchanged.
14. **Scope discipline** - PASS. Only F-A, F-B, F-C, F-F touched, plus the comments that would otherwise contradict them. F-D (struct mirror) and F-E (`/tmp` state) are untouched and remain declared debt.
15. **Bounded waits / no new unbounded work** - PASS. No new sleeps or polls; the knob regressions (`010/090/08/000` named-rejected, `0` accepted with its own named bound failure, 10^31 clamped to 80 s, negative cap refused) re-verified unchanged.
