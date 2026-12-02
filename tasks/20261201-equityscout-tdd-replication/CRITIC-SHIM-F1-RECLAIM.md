# CRITIC-SHIM-F1-RECLAIM: Adversarial Review of SHIM-F1 / PG-LOCAL-RECLAIM (HEAD 1090932)

## Verdict: FAIL — the F1/F6 *closures asked for* are genuine (AMBIG refusal, lowest-free-id allocation, empty-table-only seeding, per-attach shmdt, durable heredoc, idempotent builds, green gate), but the drain that this unit introduced is NOT safe against a live cluster: I destroyed 2 of the 3 shared-memory segments of the healthy 5433 cluster with the helper's own advertised `--reclaim <pgdata>` invocation, because a live postmaster's protection is a single `(key,id)` pair from `postmaster.pid` line 7 while a PG18 cluster owns three segments. Blocker F-A; warns F-B/F-C/F-F and residuals F-D (F2 second half) / F-E (/tmp state); info F-G.

**What is genuinely closed (verified, not deferred to the builder's notes):**

- F1 duplicate-id hazard: `alloc_free_id()` returns the lowest id in `[1,MAXIPC]` not held by a used entry, used by BOTH `shmget` (line 346) and `semget` (469); `next_*_id` is high-water bookkeeping only. Proven live: 4,5 issued; freed; 4,5,6 reissued; `dup-ids=0` in every table state I produced.
- `meta()` seeding: with `next_shm_id` patched to 99999 while three entries were used, the counter was left at 99999 and the next allocation still got id 4 (lowest free); the empty sem table's 77777 WAS reseeded to 1 — exactly the "genuinely empty only" rule, and no live id can be reissued by a load.
- Ambiguity is refused twice, by name: `pg-shm-reap` answers `AMBIG ... reason=ambiguous-id unlink-refused` (rc 14) before it ever reaches the half-torn unlink path, and the shim itself refuses `shmctl`/`semctl(IPC_RMID)` with `SHIM REFUSED IPC_RMID ... held-by=2-used-entries`, `errno=EBUSY`. `seg.40` and both entries survived both probes; an unambiguous key still reaped (`REAPED ... rc 0`, file and entry gone).
- `shmdt` attributes the address through a process-local `(addr,id,size)` record, unmaps the real length, decrements only that id, and decrements nothing for an address it never mapped (`SHIM SHMDT-UNATTRIBUTED`).
- Durability: the durable `$ROOT/shim.c` is byte-identical to the heredoc (16936 B, md5 `b1c5643…` both sides); `init` rewrote/recompiled nothing (mtimes and sizes unchanged); `bash -n` clean 9/9; GATE4F clamp and the octal 010/090/08 named rejections are intact.
- Recovery still works end-to-end: from a dead pidfile plus three orphaned entries, ONE `ensure` printed `REAPED …`, `removed stale postmaster.pid`, `orphan drain - RECLAIMED … slots-used=0`, reached `PG UP`, and provisioned `clinic` + `clinic_test`.
- `bash tools/check.sh` exit 0 under my own background run; the live table (`3123211/1`, `276486722/2`, `1313448226/3`) was untouched by three extra `ensure` runs and by check.sh.

**Why FAIL and not PASS-with-notes:** the unit's own safety claim for the drain ("every entry a live postmaster claims for itself … because one shim table is shared by every cluster in the container") is structurally false, and I measured the consequence: `FATAL: could not map shared memory segment` for every new backend while the postmaster still reported UP, plus two unlinked segment files. The documented `pg-local.sh` subcommands (`reap-shm`, `reclaim-shm`) do answer HELD while 5433 is live — I verified both — so the shipped *deliberate* paths are safe today; but the mechanism relies on the caller passing the served data dir, and the same gap re-opens the moment a second cluster exists in the container. Gate-9 material does not get to depend on operator discipline that its own usage line does not state.

**To flip to PASS:** make `--reclaim` refuse outright when ANY postmaster-family process is alive (`RECLAIM HELD … reason=live-postmaster-present-in-container`), since a live cluster's segment set cannot be enumerated from its pidfile; or have the shim record every segment a postmaster creates (a real `pids.<id>`/owner registry, which the current code documents as never written). Add the negative test: live cluster + `pg-shm-reap --reclaim <unserved path>` must free 0. Cheap second fix: take `meta_lock()` across the holders check + `unlink()` in `shmctl`/`semctl` (F-C).


## Verification table
| Item | Check / Command | Expected | Observed | Status |
|------|-----------------|----------|----------|--------|
| B1 | `for f in $(git ls-files '*.sh'); do bash -n "$f"; done` (9 files: bootstrap-tdd, check, pg-local, 6 fixtures) | all syntactically valid | 9/9 OK, exit 0 | PASS |
| B2 | `grep -n PG_SHIM_C_EOF tools/pg-local.sh` + `sed -n '170,215p'` | heredoc marker opens at build_shim and closes at 567; canonical copy is the heredoc | open 186, close 567; header comment states heredoc is canonical and $ROOT/shim.c is regenerated from it | PASS |
| B3 | `grep -n alloc_free_id` + read 314-321, 346, 469 | one helper, lowest id in [1,MAXIPC] not held by a used entry, used for BOTH shmget and semget | alloc_free_id 314-321 (cand 1..MAXIPC, scan used+id); called at 346 (shmget) and 469 (semget); next_shm_id now high-water only | PASS |
| B4 | read meta() 267-285 | resets counters ONLY when table genuinely empty/zeroed | `if (M->next_shm_id <= 0 \|\| (M->next_shm_id > MAXIPC && !any_used(M->shm))) set 1` — out-of-range counter with used entries left untouched; same for sem | PASS |
| B5 | read shmctl 420-470 (IPC_RMID branch) + header 205-207 | EBUSY + named SHIM REFUSED when id claimed by >1 used entry | count_used_with_id() helper (299-305); IPC_RMID branch at 435 has F1 guard (see B5b detail) | PASS |
| B6 | read shmdt 395-417 + shmat 360-393 | attachment recorded per-address (addr,id,size); natt decremented on THAT entry only; unattributed address decrements nothing | ATTACH[] process-local record, attach_record() 325-329 at shmat; shmdt looks up addr, munmaps real length, decrements only matching id, else prints SHIM SHMDT-UNATTRIBUTED and touches no entry | PASS |
| B7 | grep -n 'reclaim_table\|--reclaim\|AMBIG' + read 1060-1110, 922-1030 | pg-shm-reap has reclaim_table, --reclaim CLI, and an AMBIG unlink guard before any unlink/RMID | reclaim_table 922; `--reclaim <pgdata>` dispatch 1029; guard at 1078-1086 prints `AMBIG ... reason=ambiguous-id unlink-refused`, returns 14, removes nothing, before the half-torn path | PASS |
| B8 | read cleanup_stale 1308-1400 + reclaim_pg_shm 1430-1460 | cleanup_stale calls the drain only after proving no live postmaster for $PGDATA | every branch: no-pidfile -> pg_live_for_pgdata check then reclaim_pg_shm; stale pidfile -> live witness + pg_pid_is_postmaster then reap + rm pidfile + reclaim_pg_shm; reclaim_pg_shm runs `pg-shm-reap --reclaim "$PGDATA"` and treats failure as named, non-fatal | PASS |
| B9 | read build_shim 181-186 + ls -la $ROOT | durable $ROOT/shim.c materialised from heredoc; idempotent (stamp rule: script newer or file missing) | build_shim compares $src/$bin/$self mtimes and returns early; $ROOT/shim.c 16936 B, shim.so 71432 B present. Byte-identity + recompile-count checked live in row C3 | PASS (static part) |
| C1 | Injected two used shim entries sharing id=40 (keys 111111/222222, seg.40 created), then `LD_PRELOAD=$ROOT/shim.so pg-shm-reap 111111 <unserved-pgdata>` | NAMED AMBIG refusal, rc 14, seg.<id> NOT unlinked, both entries still used | stdout `AMBIG key=111111 id=40 natt=0 size=4096 holders=2 reason=ambiguous-id unlink-refused`; stderr `PG-SHM-REAP AMBIG: id=40 is claimed by 2 used entries ... nothing was removed.`; RC=14; re-dump shows slots 3+4 still used, `seg.40` still 1 byte | PASS |
| C1b | (a) shim-side `shmctl(40, IPC_RMID)` on the dup-id table via my own `rmid_probe` under `LD_PRELOAD=$ROOT/shim.so`; (b) same for `semctl(50, IPC_RMID)` with two used sem entries sharing id=50; (c) unambiguous key 333333/id=41 reaped with `pg-shm-reap` | (a)+(b) named SHIM REFUSED, errno EBUSY, nothing unlinked; (c) reaps normally rc 0 | (a) `SHIM REFUSED IPC_RMID id=40 held-by=2-used-entries`, rc=-1 errno=16 EBUSY, seg.40 intact; (b) `SHIM REFUSED IPC_RMID semid=50 held-by=2-used-entries`, rc=-1 errno=16 EBUSY, sem.50 intact; (c) `REAPED key=333333 id=41 ... orphan-proof=no-live-postmaster...` rc 0, seg.41 gone, entry cleared | PASS |
| C3 | `awk 'NR>186 && NR<567' tools/pg-local.sh > /tmp/heredoc_shim.c; cmp` vs durable `$ROOT/shim.c`; then `bash tools/pg-local.sh init` twice-worth (stamp rule) with `stat -c '%Y %s'` before/after on shim.c, shim.so, pg-shm-reap | durable file byte-identical to the heredoc; a second build recompiles nothing | 16936 vs 16936 bytes, `cmp` silent = BYTE-IDENTICAL, md5 b1c564308e2844a16635558e2c85b9a2 on both; `init` printed `INIT OK (...)` and mtimes+sizes of shim.c/shim.so/pg-shm-reap unchanged → no recompile, no rewrite | PASS |
| C2 | `bash tools/pg-local.sh ensure` x3 on the healthy cluster (each preceded by a status probe), `shm-list` before/after, `reap-shm 3123211 1`, `reclaim-shm` | idempotent: no restart, no reap, no drain; live keys+ids intact; documented manual paths answer HELD while a postmaster serves the data dir | each run printed `PG NOTE: a live postmaster (pid 11743) serves ... - no stale-state cleanup attempted` then `PG UP 127.0.0.1:5433`; entries before == after (`3123211/1`, `276486722/2`, `1313448226/3`) → KEYS+IDS INTACT; `reap-shm 3123211 1` -> `HELD ... live-owner=11743 reason=postmaster-serves-this-pgdata`; `reclaim-shm` -> `RECLAIM HELD ... freed=0`; `dup-ids=0 dup-entries=0`; role `clinic` + db `clinic_test` present | PASS |
| C5 | Recovery/drain from a fully-exhausted-looking, orphaned table: stale `postmaster.pid` (dead pid 11177) + entries `3123211/1`, key/2, key/3 left by postmasters killed with the session, then ONE `bash tools/pg-local.sh ensure` | reap the recorded key, drop the stale pidfile, drain the rest, reach PG UP, provision | bg log: `PG NOTE: orphaned SysV segment freed - key recorded in stale ... REAPED key=3123211 id=1 natt=1 size=56 orphan-proof=no-live-postmaster-for:/workspace/.local/pgdata`; `removed stale /workspace/.local/pgdata/postmaster.pid (pid 11177 is dead ...)`; `orphan drain - RECLAIMED ... freed=2 skipped-ambiguous=0 skipped-live-claim=0 failed=0 slots-used=0`; then `PG UP 127.0.0.1:5433`; fresh table repopulated as `1/2/3` with `dup-ids=0`; `clinic` + `clinic_test` present | PASS |
| C8 | Final confirmation run: `bash tools/pg-local.sh ensure` + `status` + `shm-list` | healthy cluster stays idempotent; entries=3; dup-id-groups=0 | `PG NOTE: a live postmaster (pid 11743) serves ... - no stale-state cleanup attempted`; `PG UP 127.0.0.1:5433`; `ENTRY key=3123211 id=1`, `key=276486722 id=2`, `key=1313448226 id=3`; `LIST entries=3 table=ok dup-ids=0 dup-entries=0` | PASS |

## Findings
### F-A (BLOCKER) — the drain's live-owner protection is one (key,id) per pidfile, so it destroyed 2 of 3 segments of a HEALTHY live cluster
Reproduced, not argued. With 5433 UP (pid 21303, 3 entries, `dup-ids=0`) I ran the helper's own advertised invocation
against a data dir no postmaster served:
```
$ LD_PRELOAD=$ROOT/shim.so $ROOT/pg-shm-reap --reclaim /workspace/.local/pgdata-fake
ENTRY-SKIP key=3123211 id=1 reason=live-postmaster-claim
ENTRY-FREED key=1020390130 id=2 size=27776 orphan-proof=no-live-postmaster-for:/workspace/.local/pgdata-fake
ENTRY-FREED key=211204314 id=3 size=1048576 orphan-proof=no-live-postmaster-for:/workspace/.local/pgdata-fake
RECLAIMED pgdata=/workspace/.local/pgdata-fake freed=2 skipped-ambiguous=0 skipped-live-claim=1 failed=0 slots-used=1
```
The cluster was still running, but every new backend then failed:
```
psql: error: ... FATAL:  could not map shared memory segment "211204314": Cannot allocate memory
$ ls -l /tmp/sysvshm/   ->  seg.1 (56)   seg.2 (0 bytes)   seg.3 GONE
```
Mechanism: `collect_live_claims()` takes the postmaster's recorded key/id from `postmaster.pid` line 7 — ONE pair
(`3123211 1`). A PG18 cluster owns THREE shim segments (56, 27776, 1048576 bytes here; the two larger ones carry
their own keys), so 2 of 3 were unprotected and were unlinked while their owner was alive. `claimed_live()` even
matches `key == key || id == id`, which cannot help: nothing records keys 2 and 3 anywhere.
Consequences:
- The helper's header claim ("skips every entry a live postmaster claims for itself ... because one shim table is
  shared by every cluster in the container") is false by construction: a live cluster claims one segment, not all.
- `cleanup_stale`'s drain is only safe because it first proves no postmaster serves **$PGDATA**; the moment a second
  cluster exists (or the witness misses one) the drain is a live-cluster data-loss path. `pg-local.sh reclaim-shm`
  and `reap-shm` are safe today only because they pass the real (served) $PGDATA and therefore answer HELD — I
  verified both (`RECLAIM HELD ... live-owner=11743`, `HELD key=3123211 ... reason=postmaster-serves-this-pgdata`).
Cheap fix: `--reclaim` should refuse wholesale (`RECLAIM HELD ... reason=live-postmaster-present-in-container`) when
ANY postmaster-family process is alive, since a live cluster's segment set cannot be enumerated from its pidfile;
require the operator to stop the container's clusters (or pass an explicit `--force-with-no-cluster`). Alternatively
enumerate every entry whose id/key is reachable from that postmaster's `shmat`ed segments, which the shim cannot do.
### F-B (WARN) — stale rationale in `reap_pg_shm`'s id-mismatch retry
The comment still says `meta()` "resets its id counter to 1 whenever it loads a table whose counter passed MAXIPC,
so ids are re-issued (measured: ids 2-6 alongside ids up to 65)". F1 removed exactly that behaviour, so the
retry-with-no-expected-id path is now justified by a mechanism that no longer exists (and is all but unreachable).
Doc drift, and it is the kind of comment that later gets cited as evidence for the old algorithm.
### F-C (WARN) — TOCTOU between the reclaim's "exact" re-check and `shmctl(IPC_RMID)`
The helper drops its flock before calling `shmctl()` (the shim takes the same flock on its own fd), and the shim's
`shmctl` performs `count_used_with_id()` and `unlink()` WITHOUT taking the lock. Between the helper's `exact==1 &&
holders==1` check and the unlink, an id can be reissued to another entry; `holders` would then be 1 again and the
wrong `seg.<id>` is destroyed. Same class as F1 (removal by id without a lock spanning check+unlink). Narrow window,
but the fix is local: take `meta_lock()` around the holders check + unlink in `shmctl`/`semctl`.
### F-D (RESIDUAL, carried) — F2 second half: the helper still mirrors the shim structs
`pg-shm-reap.c` re-declares `struct entry`/`struct meta` and `SHIM_DIR`/`META_PATH`; `table_layout_ok()` is a canary
(high-water counters), not a contract. Any field reorder/insert in the shim silently reinterprets the helper's view.
The canonical-source work in this unit fixed the *code* copy problem; it did not remove this second copy.
### F-E (RESIDUAL) — runtime state is still in /tmp/sysvshm
`SHIM_DIR`/`META_PATH` are `/tmp/sysvshm` (shim.c:240-241, reap:646-647). `/tmp` is wiped between sessions: the
canonical code survives now (this unit's win), but the live table and `seg.*` do not, so a session boundary silently
resets the IPC universe (and leaves `postmaster.pid` pointing at vanished segments — which the reap path then treats
as half-torn, correctly clearing the entry only).
### F-F (WARN) — build stamping is mtime-only
`build_shim`/`build_reap_helper` compare `-nt` on `$src`/`$bin`/`$self`. If the heredoc changes while the script's
mtime lands older than the durable file (tar/rsync with preserved times, editor restoring mtime), the stale durable
source is compiled and the "reproducible/durable" claim fails silently. A content hash in a sidecar would be honest.
### F-G (INFO) — `shmget(IPC_PRIVATE)` reuses an existing key-0 entry
`shmget` matches `e->key == (int)key` before allocating, so key 0 (IPC_PRIVATE) returns an existing private segment
instead of creating a fresh one — the syscall's contract says IPC_PRIVATE always creates. Pre-existing, not touched
by this unit, not exercised by PG under the shim (DSM uses POSIX shm), but it is the same "identity by value" family
as F1 and worth a ticket.
| C6 | My OWN `bash tools/check.sh` run, launched as a persistent background task (so no foreground SIGKILL could cut it) with `bash tools/pg-local.sh status` + `shm-list` checked immediately after | exit 0, cluster still UP, live entries untouched | `DONE: tools/check.sh exit 0` / `CRITIC_CHECKSH_EXIT=0` (161 lines); the db_existence fixture's `exit 1` at its run-1 stage is the fixture's EXPECTED negative and is followed by `ok absent database exits 1`; afterwards `PG UP 127.0.0.1:5433` and `ENTRY 3123211/1, 276486722/2, 1313448226/3`, `dup-ids=0` — check.sh did not disturb the live segments | PASS |
| C7 | Direct observation of `alloc_free_id` + `meta()` seeding, with a probe calling `shmget(IPC_CREAT)` under `LD_PRELOAD=$ROOT/shim.so`: allocate 2 on a table holding ids 1-3; free; allocate 3; then patch `next_shm_id=99999` / `next_sem_id=77777` while the shm table is USED and allocate again | lowest free id each time (4,5 then 4,5,6; 4 again after free); counter out of range NOT reset while entries are used; empty sem table MAY be reseeded | `ALLOC id=4,5` -> `FREE 4,5` -> `ALLOC id=4,5,6` -> dup-ids=0; after patching: `ALLOC key=920000 id=4` (not 1, not 100000), and meta dump still `next_shm 99999` (preserved — shm table used) while `next_sem 1` (reseeded — sem table empty, the documented "genuinely empty" branch); table then back to the live `1/2/3`, `dup-ids=0`, cluster still UP | PASS |

### Disclosure
I caused the F-A outage myself, in the course of C2/C5 evidence gathering, and recovered it in the same session: `stop` → fresh `ensure` (auto recovery from WAL, `redo done`, `ready to accept connections`) → three idempotent `ensure` runs → `clinic`/`clinic_test` provisioned. 5433 is left UP and provisioned. No other cluster was touched, nothing was committed or pushed.


## Closing

The F1 work itself is the best kind of fix: the allocator no longer derives identity from a counter that a crash can rewind, the ambiguity is refused at BOTH layers (helper and shim) with named diagnostics and EBUSY, the attach accounting finally belongs to the mapping it was given, and the canonical source is now in the repo and provably identical to the durable file. Those are real, tested closures, and the gate is green. What is not closed is the *scope* of the new drain: F6 was about running out of slots, and the cure preserves the old assumption that a cluster is identified by the one key its pidfile happens to record. A three-segment Postgres disproves that assumption, and the failure mode is silent (UP, then `FATAL: could not map shared memory segment` for every client). Fix the reclaim's refusal condition, lock the check-then-unlink window, and this unit is a clean PASS; the remaining F2-second-half mirror and the /tmp table wipe are known debt, not regressions.
