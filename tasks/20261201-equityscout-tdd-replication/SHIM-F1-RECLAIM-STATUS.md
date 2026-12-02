# SHIM-F1 / PG-LOCAL-RECLAIM — builder status (incremental checkpoint)

Repo `/workspace/multiagent` @ HEAD `42741b2`. Spec: `CRITIC-PG-LOCAL-RECOVER2.md` findings F1 (id re-issue +
id-scoped unlink), F2 (shim source not in the repo), F5 (shmdt decrements an arbitrary entry), F6 (no reclaim
path, table exhausts at 64 slots). No commits, no pushes.

Fixture source for the shim tests: `tasks/20261201-equityscout-tdd-replication/shim-f1-ipc-fixture.c`
(compiled to `/tmp/ipc-fixture`, outside the repo; run with `LD_PRELOAD=/workspace/.tools/sysvshm/shim.so`).

## Step 1 — BEFORE evidence: duplicate id issued by the current shim, and the victim it destroys

Baseline (cluster DOWN as stated in the spec; `shm-list` at 13:36 local):

```
ENTRY key=3123211 id=4 natt=0 size=56
ENTRY key=1587797046 id=2 natt=0 size=27776
ENTRY key=1657190082 id=3 natt=0 size=1048576
ENTRY key=1085573062 id=5 natt=0 size=27776
ENTRY key=1164946434 id=6 natt=8 size=1048576
LIST entries=5 slots-used=5 dup-id-groups=0 dup-id-entries=0 next_shm_id=7
shim.so md5 2bbb47333028a0c1e2bd537dbf780987
```

(The critic's own duplicate — `id=5` twice — was not present at start: `fixtures/db_existence.sh` wipes
`/tmp/sysvshm/*` on its fallback path, so the table resets between runs. F1 is reproduced deterministically
below instead of waiting for a measurement.)

1. `create 800000000 59` → ids 7..65 allocated, `next_shm_id` reaches 66 (`> MAXIPC`), table at 64/64 slots.
2. `drop 65 ; drop 65,64,63` (three of the fixture's own ids) → 61 used entries, 3 free slots. Loading the table
   in those fresh processes is what performs the F1 reset:
   `LIST entries=61 slots-used=61 dup-id-groups=0 next_shm_id=1`  ← counter reset to 1 with 61 entries in use.
3. A new process allocates two more keys:

```
CREATE key=800001000 id=1
CREATE key=800001001 id=2
DUPLICATE-ID id=2 held-by=2          (fixture rc 3 = the shim handed out an id a USED entry already holds)
ENTRY key=1587797046 id=2 natt=1 size=27776     <- pre-existing scratch-cluster orphan
ENTRY key=800001001 id=2 natt=0 size=4096       <- the fixture's new segment
LIST entries=63 slots-used=63 dup-id-groups=1 dup-id-entries=2 next_shm_id=3
```

4. `bash tools/pg-local.sh reap-shm 800001001` (the shipped single-key reap, cluster down, orphanhood proven):

```
REAPED key=800001001 id=2 natt=0 size=4096 orphan-proof=no-live-postmaster-for:/workspace/.local/pgdata
ls: cannot access '/tmp/sysvshm/seg.2': No such file or directory
LIST entries=61 slots-used=61 dup-id-groups=0 dup-id-entries=0 next_shm_id=3
```

**The reaper named one key and destroyed two entries plus the segment file the entry it never examined owned**
(`key=1587797046` vanished, `seg.2` unlinked). This is F1 reproduced end to end: id re-issue in `shim.c meta()`
+ first-match `id → entry` in `shmctl(IPC_RMID)` + `unlink(segpath(id))`.

Remaining after this step: 61 orphan entries in a 64-slot table — the F6 exhaustion state, kept on purpose as the
drain target for Step 5.

## Steps 2+ — shim embedded + fixed, helper guard + reclaim mode

(next checkpoint)
## Step 2 — implementation (tools/pg-local.sh), before any rebuild

`git log -1 --format="%h %s" -- tools/pg-local.sh` at dispatch = `42741b2` (docs-only HEAD; the script itself was
last touched by the RECOVER2 unit) — nothing of this unit exists yet, so every change below is new.

**Durability (F2 closed): the canonical `shim.c` is now embedded in `build_shim()` as `<<'PG_SHIM_C_EOF'`** and
materialised to `$ROOT/shim.c` under exactly the stamp rule `build_reap_helper()` already uses:

```bash
build_shim() {
  local src="$ROOT/shim.c" bin="$ROOT/shim.so" self="${BASH_SOURCE[0]}"
  mkdir -p "$ROOT" || fail "cannot create $ROOT (the shim source and shim.so live there)"
  if [ -f "$bin" ] && [ -f "$src" ] && [ ! "$src" -nt "$bin" ] && [ ! "$self" -nt "$src" ]; then
    return 0                                        # both stamps current: nothing written, nothing compiled
  fi
  if [ ! -f "$src" ] || [ "$self" -nt "$src" ]; then   # durable copy missing, or the script that embeds it is newer
    cat > "$src" <<'PG_SHIM_C_EOF'   ...embedded canonical shim.c...   PG_SHIM_C_EOF
    [ -s "$src" ] || fail "cannot write $src from the embedded shim source"
  fi
  gcc -shared -fPIC -O2 -o "$bin" "$src" \
    || fail "cannot compile $bin from $src (gcc is already required for the SysV shim)"
}
```
(`mkdir -p "$ROOT"` is new: before this unit a wiped `/workspace/.tools` tree could not even be rebuilt.)

**shim.c diff (F1 root cause + F5):**

| site | before | after |
|---|---|---|
| `meta()` | `if (M->next_shm_id <= 0 || M->next_shm_id > MAXIPC) { next_shm_id = 1; next_sem_id = 1; }` — reset whenever a loaded counter passed 64, **even with 61 entries in use** | seeds each counter only when it is `<= 0` (zeroed/fresh) or out of range **on a genuinely empty table**: `(M->next_shm_id > MAXIPC && !any_used(M->shm))`, per table; a high counter with live entries is left alone |
| `shmget()` create | `int id = m->next_shm_id++;` | `int id = alloc_free_id(m->shm); if (id <= 0) { meta_unlock(); errno = ENOSPC; return -1; }` then `if (m->next_shm_id <= id) m->next_shm_id = id + 1;` (high-water mark only) |
| `semget()` create | `int id = m->next_sem_id++;` | `int id = alloc_free_id(m->sem);` + the same high-water rule |
| new | — | `count_used_with_id()`, `alloc_free_id()` (lowest id in `[1,MAXIPC]` no used entry holds), `any_used()`, `attach_record()` |
| `shmat()` | `meta_lock(); e->natt++; meta_unlock();` on a pointer found outside the lock; mapping length forgotten | size captured before mapping; `natt++` re-looked-up by **id** under the lock; a failed lookup after mapping **unmaps and returns -1** (no leak, no phantom natt); the (address, id, size) is recorded in a process-local `ATTACH[MAXIPC]` |
| `shmdt()` | decrements the **first** entry with `natt > 0`; `munmap(addr, 0)` (never releases) | attributes the address to the id this process mapped, `munmap(addr, sz)` with the real length, decrements `natt` on **that id only**; an address never mapped here decrements nothing and is named on stderr (`SHIM SHMDT-UNATTRIBUTED`) |
| `shmctl()` / `semctl()` `IPC_RMID` | `unlink(segpath(id))` unconditionally | `holders != 1 -> errno = EBUSY, return -1` with `SHIM REFUSED IPC_RMID id=.. held-by=..-used-entries (ambiguous id, nothing unlinked)` |

`same key -> same id` (the `found` scan) and every `meta_lock/meta_unlock` pairing are unchanged.

**pg-shm-reap diff (embedded helper source):** `count_holders()`, `cmdline_pgdata_arg()`, `pidfile_key_id()`,
`collect_live_claims()` + `claimed_live()`, `clear_by_key_id()`, `reclaim_table()`, `--reclaim <pgdata>` dispatch,
`dup-ids=/dup-entries=` on the `LIST` line, and in the single-key path an **AMBIG guard (rc 14)** placed before the
live witness and before the half-torn path:

```c
int holders = count_holders(m, id);
if (holders != 1) {
    printf("AMBIG key=%ld id=%d natt=%d size=%u holders=%d reason=ambiguous-id unlink-refused\n", ...);
    fprintf(stderr, "PG-SHM-REAP AMBIG: id=%d is claimed by %d used entries, so seg.%d cannot be shown to belong to key=%ld alone - nothing was removed.\n", ...);
    flock(fd, LOCK_UN); close(fd); return 14;
}
```

Reclaim rules: refuse unless the existing witness proves **no live postmaster serves `$PGDATA`** (`RECLAIM HELD
reason=postmaster-serves-this-pgdata`, rc 11), refuse if `/proc` is unreadable (`reason=proc-unreadable`) or if a
live postmaster's own recorded `(key,id)` cannot be read from its pidfile
(`reason=live-postmaster-claim-unresolved`) — an unresolvable live cluster is never treated as "no claim"; skip
every entry whose id has `holders != 1` (`ENTRY-SKIP ... reason=ambiguous-id`), skip every entry a live postmaster
claims by key or id (`ENTRY-SKIP ... reason=live-postmaster-claim`), re-resolve each candidate under a fresh flock
before removing it (the lock is released around every `shmctl()` because the shim takes the same flock on its own
fd), `IPC_RMID` + `clear_by_key_id()` per survivor, then one machine line
`RECLAIMED pgdata=.. freed=.. skipped-ambiguous=.. skipped-live-claim=.. failed=.. slots-used=..`.

**pg-local.sh wiring (item 5):** new `reclaim_pg_shm()` (no args; `$PGDATA` is the witness) called from both
proven-orphan branches of `cleanup_stale` — the no-pidfile branch (after the recorded-key reap or the no-record
note) and the dead-pidfile branch (after `reap_pg_shm` + pidfile removal) — so a single `ensure` recovers AND
drains. `reap_pg_shm` gained `rc 14` (named AMBIG, nothing removed, points at `shm-list`), the CLI gained
`reclaim-shm`, and the usage strings now list `reap-shm|shm-list|reclaim-shm` (F4 closed).

## Step 3 — rebuild from the embedded source (cluster DOWN), durability proven

```
PG DOWN 127.0.0.1:5433
shim.c  dd0f771e053a819f128813b1efaa0aba   9109 B  2026-11-30 13:30:40   (grep -c alloc_free_id = 0)
shim.so 2bbb47333028a0c1e2bd537dbf780987  71256 B  2026-11-30 13:30:45
$ bash tools/pg-local.sh init  -> INIT OK (/workspace/.local/pgdata), rc 0
shim.c  b1c564308e2844a16635558e2c85b9a2  16936 B  2026-12-02 15:11:47   <- rewritten from the heredoc
shim.so 0eb842928912f40f726be52e693faf93  71432 B  2026-12-02 15:11:50   <- recompiled from it
grep of the durable shim.c: :89 `if (M->next_shm_id <= 0 || (M->next_shm_id > MAXIPC && !any_used(M->shm)))`
  :128 `static int alloc_free_id(...)`  :160 `int id = alloc_free_id(m->shm);   /* F1 */`
  :283 `int id = alloc_free_id(m->sem);`  :253/:356 `count_used_with_id(...)` + `SHIM REFUSED IPC_RMID ... (ambiguous id, nothing unlinked)`
$ awk '<extract PG_SHIM_C_EOF>' tools/pg-local.sh > /tmp/embedded_shim.c; diff /tmp/embedded_shim.c $ROOT/shim.c   -> IDENTICAL
$ bash tools/pg-local.sh init (again)                                  -> rc 0, both stamps unchanged (nothing written, nothing compiled)
reaper helper rebuilt too: pg-shm-reap.c ad7c5236b737945a98ebf5d5e90d479c (grep reclaim_table|--reclaim = 3), pg-shm-reap 3a933e9ceee9ebbef7abfc520f367dc4
```
`cleanup_stale` call sites (grep): the no-pidfile branch (`reclaim_pg_shm` after the recorded-key reap / no-record
note) and the dead-pidfile branch (after `reap_pg_shm` + `rm -f "$pidfile"`); `cleanup_stale` itself is called by
`ensure` (line 1460), so one `ensure` = recover + drain. `bash -n tools/pg-local.sh` = 0 after every edit.

## Step 4 — drain proof (F6): one `ensure` clears an EXHAUSTED table (64/64) and the cluster starts

`/tmp` was wiped between sessions, so the 61 staged orphans (and the whole shim table) had to be re-staged: the
`/tmp/sysvshm` directory was gone and `shm-list` said `LIST entries=0 table=absent`. Re-staged with the fixture and
pushed to the genuinely blocking state — **64 of 64 slots used**, ids 1..64, every one unique under the new
allocator:

```
$ LD_PRELOAD=$ROOT/shim.so /tmp/ipc-fixture create 810000000 64 | tail -2
CREATE key=810000062 id=63
CREATE key=810000063 id=64
$ /tmp/ipc-fixture list | tail -1
LIST entries=64 slots-used=64 dup-id-groups=0 dup-id-entries=0 next_shm_id=65
$ bash tools/pg-local.sh shm-list | tail -1
LIST entries=64 table=ok dup-ids=0 dup-entries=0        (64 seg.<id> files on disk)
```

ONE `ensure` (stale pidfile pid 15173 dead, recorded keypair `3123211 4`):

```
PG NOTE: removed stale /workspace/.local/pgdata/postmaster.pid (pid 15173 is dead, no live postmaster serves /workspace/.local/pgdata)
PG NOTE: orphan drain - RECLAIMED pgdata=/workspace/.local/pgdata freed=64 skipped-ambiguous=0 skipped-live-claim=0 failed=0 slots-used=0
PG UP 127.0.0.1:5433                                             ensure rc 0
$ bash tools/pg-local.sh shm-list | tail -1
LIST entries=3 table=ok dup-ids=0 dup-entries=0                 (only the fresh postmaster's own blocks)
grep -c "No space left on device" $PGDATA/pg.log -> 0
```

**slots-used: 64 -> 0 before the start, 3 after it.** The recorded-key reap for `3123211` reported NOTFOUND (rc 12,
silent by design: that key had no entry), and the drain freed all 64 staged orphans in the same `ensure`.
Helper rebuild note: the three `/proc/<d_name>/...` buffers in the helper were widened 256 -> 512 (`d_name` can be
NAME_MAX bytes; gcc's `-Wformat-truncation` flagged it, fixed rather than suppressed) and the helper recompiled:
`pg-shm-reap.c 1c160704ff0e860bf744930dcba79f4d`, `pg-shm-reap 3ceae0fc53a4ae79f2deb8b3654de47a`; an audit compile
with `gcc -O2 -Wall -Wextra` is now warning-free.

## Step 5 — no-duplicate-id proof (after the fix), and the AMBIG refusal

Fill toward the cap, free three, allocate again — the state that produced the Step 1 collision, with the fixed shim
(the scratch cluster was live, holding ids 1-3):

```
$ /tmp/ipc-fixture create 810000000 61 | tail -1        -> CREATE key=810000060 id=64
$ bash tools/pg-local.sh shm-list | tail -1             -> LIST entries=64 table=ok dup-ids=0 dup-entries=0
$ for i in 64 63 62; do /tmp/ipc-fixture drop $i; done  -> DROP id=64 / 63 / 62
   live cluster entries: key=3123211 id=1 | key=1599145610 id=2 | key=1644426814 id=3   (61 used, 3 free)
$ /tmp/ipc-fixture create 810001000 2
CREATE key=810001000 id=62
CREATE key=810001001 id=63
create rc 0            (0 = every id handed out was unused; 3 would mean a duplicate was issued)
$ bash tools/pg-local.sh shm-list | tail -1             -> LIST entries=63 table=ok dup-ids=0 dup-entries=0
```

Pre-fix, the same table state (`next_shm_id=65`, ids 1..64 in use) made `meta()` reset the counter and issue id 1 —
the LIVE cluster's main block. Post-fix the allocator returned **62 and 63, the lowest ids no used entry held**,
and never touched 1, 2 or 3. `dup-ids=0` throughout.

**AMBIG guard.** The fixed allocator cannot create a duplicate id, so one was injected by hand (two used entries on
id 40, plus `seg.40`):

```
$ /tmp/ipc-fixture inject 810002001 810002002 40
INJECT key=810002001 id=40 slot=3 / INJECT key=810002002 id=40 slot=4
LIST entries=5 table=ok dup-ids=1 dup-entries=2
$ bash tools/pg-local.sh reap-shm 810002001
AMBIG key=810002001 id=40 natt=0 size=4096 holders=2 reason=ambiguous-id unlink-refused
PG-SHM-REAP AMBIG: id=40 is claimed by 2 used entries, so seg.40 cannot be shown to belong to key=810002001 alone - nothing was removed.
reap rc 14                 (pg-local.sh names it: "SysV segment id AMBIGUOUS ... refused, nothing removed")
-rw-------. 1 root root 4096 /tmp/sysvshm/seg.40   STILL THERE; both entries still in the table
$ /tmp/ipc-fixture drop 40                     (the shim's own guard, same state)
DROP-FAIL id=40 errno=16 (Device or resource busy)
SHIM REFUSED IPC_RMID id=40 held-by=2-used-entries (ambiguous id, nothing unlinked)
$ /tmp/ipc-fixture create 810002003 1 -> CREATE key=810002003 id=4
$ bash tools/pg-local.sh reap-shm 810002003 -> REAPED key=810002003 id=4 natt=1 size=4096 orphan-proof=no-live-postmaster-for:/workspace/.local/pgdata   rc 0
```

**Reclaim refuses while a cluster is live, and skips ambiguous entries when it does run.** Postmaster started as a
persistent background task (`bash tools/pg-local.sh run`, pid 21619 serving `-D /workspace/.local/pgdata`):

```
$ bash tools/pg-local.sh reclaim-shm
RECLAIM HELD pgdata=/workspace/.local/pgdata freed=0 live-owner=21619 reason=postmaster-serves-this-pgdata        rc 11
$ bash tools/pg-local.sh reap-shm 3123211 1
HELD key=3123211 id=1 natt=1 size=56 live-owner=21619 reason=postmaster-serves-this-pgdata                       rc 11
```

And in the drained state earlier (Step 4 window, no live postmaster) the same command freed the proven orphans and
skipped the ambiguous pair, in one run:

```
ENTRY-SKIP key=810002001 id=40 reason=ambiguous-id holders=2
ENTRY-SKIP key=810002002 id=40 reason=ambiguous-id holders=2
ENTRY-FREED key=3123211 id=1 size=56 orphan-proof=no-live-postmaster-for:/workspace/.local/pgdata
... RECLAIMED pgdata=/workspace/.local/pgdata freed=3 skipped-ambiguous=2 skipped-live-claim=0 failed=0 slots-used=2
```

**3x `ensure` on a healthy live cluster** (idempotence): each run printed
`PG NOTE: a live postmaster (pid 21619) serves /workspace/.local/pgdata - no stale-state cleanup attempted` then
`PG UP 127.0.0.1:5433`, rc 0, with the entry set and `dup-ids=1` unchanged — no reap, no drain, no second
postmaster.

## Step 6 — regression suite

**Octal / knob validation** (`ready_budget` runs on every `ensure`):

```
PG_READY_TIMEOUT_S=010                       rc 1  PG FAILED: ...'010' has a leading zero: bash would read it as octal (010 is 8). Write decimal whole numbers.
PG_READY_TIMEOUT_S=090                       rc 1  same named rejection      PG_READY_TIMEOUT_S=08   rc 1  same named rejection
PG_READY_TIMEOUT_S=0                         rc 0  PG UP                     PG_READY_TIMEOUT_S=10   rc 0  PG UP
PG_READY_TIMEOUT_S=abc / -3 / 10.5           rc 1  PG FAILED: ... is not a whole number of seconds
```

**GATE4F digits clamp intact:**

```
PG_READY_TIMEOUT_S=999999999999999999999999 -> PG NOTE: PG_READY_TIMEOUT_S=999...9 clamped to 80s (gate warm timeout 90s minus 10s headroom)  -> PG UP
PG_READY_POLL_S  =999999999999999999999999 -> PG NOTE: PG_READY_POLL_S=999...9 clamped to 80s (a poll interval above the readiness cap would break the sleep clamp's whole-part comparison the same way) -> PG UP
```

**`bash -n` 9/9 clean:** bootstrap-tdd.sh, check.sh, pg-local.sh, fixtures/{db_existence,fixture_lib,
node_fail_closed,precedence,scratch_symlink_guard,ts_local_compiler}.sh — all 0.

**gcc-only, no new dependency:** the unit adds one heredoc (C, compiled by the `gcc` call `build_shim` already had)
and C inside the existing `build_reap_helper`. `grep -n "python\|node\|npm\|pip" tools/pg-local.sh` -> no hits; the
only compilers invoked are the two `gcc` lines.

**Named failure paths added:** `PG FAILED: cannot create $ROOT ...`, `PG FAILED: cannot write $src from the embedded
shim source`, `PG FAILED: cannot compile $bin from $src ...`; helper results `AMBIG ... reason=ambiguous-id
unlink-refused` (rc 14), `ENTRY-SKIP ... reason=ambiguous-id|live-postmaster-claim|table-changed-or-ambiguous`,
`ENTRY-FAIL key=.. id=.. errno=..`, `RECLAIM HELD ... reason=postmaster-serves-this-pgdata|proc-unreadable|
live-postmaster-claim-unresolved|unknown-layout`, shim-side `SHIM REFUSED IPC_RMID ... (ambiguous id, nothing
unlinked)` (EBUSY) and `SHIM SHMDT-UNATTRIBUTED / SHMDT-UNMAPFAIL / ATTACH-UNTRACKED`.

**kill -9 auto-recovery through the real failure it exists for.** The background `run` postmaster was killed, and a
fresh postmaster then failed exactly the way the reaper was built for:

```
FATAL:  pre-existing shared memory block (key 3123211, ID 1) is still in use
HINT:   Terminate any old server processes associated with data directory "/workspace/.local/pgdata".
```

ONE `bash tools/pg-local.sh ensure` recovered it end to end (table at the time held 3 orphans + 2 injected
ambiguous entries):

```
PG NOTE: orphaned SysV segment freed - key recorded in stale .../postmaster.pid: REAPED key=3123211 id=1 natt=1 size=56 orphan-proof=no-live-postmaster-for:/workspace/.local/pgdata
PG NOTE: removed stale /workspace/.local/pgdata/postmaster.pid (pid 21619 is dead, no live postmaster serves /workspace/.local/pgdata)
PG NOTE: orphan drain - RECLAIMED pgdata=/workspace/.local/pgdata freed=2 skipped-ambiguous=2 skipped-live-claim=0 failed=0 slots-used=2
PG UP 127.0.0.1:5433                                                      ensure rc 0
```

i.e. single-key reap of the recorded key, stale pidfile removed, drain that freed the proven orphans while
REFUSING the ambiguous-id pair, then start. **3x `ensure` on a healthy live cluster** stayed idempotent (Step 5).
Environment note: this harness SIGKILLs a detached postmaster when a foreground tool call ends (`proot
--kill-on-exit`), measured twice (pid 21619, then pid 2504 gone immediately after the `ensure` that started it), so
"leave it UP" is held with a persistent background `run` task, as in the previous unit.

## Step 7 — `bash tools/check.sh`

Run as a persistent background task (`bg_3`) rather than a foreground call, because this harness SIGKILLs a
foreground call's detached postmaster mid-stage; full transcript in `tasks/20261201-equityscout-tdd-replication/
SHIM-F1-checksh.log` (last line `CHECKSH_EXIT=0`).

```
bash -n (tools + fixtures): 0        (9/9)
fixture inventory covers every file in fixtures/: 0
no foreign project names: 0
fixture scratch cluster (pg-local ensure): 0     attempt 1/4, first try, no retry
fixture db_existence: 0              (gate| ruff check 0, ruff format --check 0, pytest 0)
fixture node_fail_closed: 0
fixture precedence: 0
fixture scratch_symlink_guard: 0
fixture ts_local_compiler: 0
no fixture scratch left behind: 0
DONE: tools/check.sh exit 0          CHECKSH_EXIT=0
grep -c "No space left on device" SHIM-F1-checksh.log -> 0
```

## Step 8 — final state of 5433 (sealed)

After `check.sh`, the fixture-killed cluster's leftovers were drained once more by the manual path
(`pg-local.sh reclaim-shm` -> `RECLAIMED pgdata=/workspace/.local/pgdata freed=3 skipped-ambiguous=0
skipped-live-claim=0 failed=0 slots-used=0`) and its stale pidfile (pid 13396, not in /proc) removed, then the
postmaster was held by a persistent background task (`bash tools/pg-local.sh run`, task `bg_4`) and `ensure` run
against it:

```
PG NOTE: a live postmaster (pid 21303) serves /workspace/.local/pgdata - no stale-state cleanup attempted
PG UP 127.0.0.1:5433                                              ensure rc 0
$ psql -h 127.0.0.1 -p 5433 -U clinic -d clinic_test -tAc "select 'identity='||current_user||' db='||current_database()"
identity=clinic db=clinic_test
$ psql ... -tAc "select rolname from pg_roles where rolname in ('clinic','pgtest')"     -> clinic, pgtest
$ psql ... -tAc "select datname from pg_database where datname like 'clinic%'"          -> clinic_test
ENTRY key=3123211 id=1 natt=1 size=56
ENTRY key=1020390130 id=2 natt=1 size=27776
ENTRY key=211204314 id=3 natt=2 size=1048576
LIST entries=3 table=ok dup-ids=0 dup-entries=0
postmaster.pid pid=21303   recorded keypair=3123211 1
```

**5433 is UP and provisioned** (role `clinic` connecting to database `clinic_test`), the shim table holds only the
live cluster's three blocks with unique ids, and the test debris (the injected id-40 pair, all fixture segments) is
gone. `git status` on `/workspace/multiagent` at the end of the unit: `tools/pg-local.sh` and
`knowledge/local-postgres.md` modified, `shim-f1-ipc-fixture.c` / `SHIM-F1-RECLAIM-STATUS.md` / `SHIM-F1-checksh.log`
untracked under the run folder — **no commit and no push were made; HEAD is still `42741b2`**.

## Closing

Six defects from `CRITIC-PG-LOCAL-RECOVER2` are closed at the shim level, not papered over at the shell level:
F1 (id re-issue + id-scoped unlink) by `alloc_free_id()` + `meta()` that never resets a counter while entries are
used + a refusal in both `shmctl/semctl(IPC_RMID)` and both `pg-shm-reap` paths; F2 (the shipped component with no
copy in the repo) by embedding the canonical `shim.c` in `build_shim()` under the same stamp rule the reaper already
used, verified byte-identical to the materialised `$ROOT/shim.c`; F5 (`shmdt` decrementing an arbitrary entry) by a
process-local attach record so the decrement lands on the mapped id and `munmap` finally gets a real length (natt is
still documented as advisory, but it is no longer wrong); F6 (no reclaim path) by `--reclaim`, called from both
proven-orphan branches of `cleanup_stale`, so a single `ensure` recovers AND drains.
Findings F3 (id-mismatch retry) and F4 (usage string) were also handled: the retry path is unchanged and still
named, and `reap-shm|shm-list|reclaim-shm` are now all listed.

What the unit measured, in one line each: duplicate id **before** = `id=2` held by `key=1587797046` and
`key=800001001`, with `reap-shm` destroying the unexamined entry and unlinking its file; duplicate id **after** =
none (`dup-ids=0` in every table state, and a fill/free/allocate cycle handing back 62 and 63 while ids 1-3 were
live); an injected duplicate **refused** = `AMBIG ... holders=2 reason=ambiguous-id unlink-refused` rc 14 with
`seg.40` and both entries intact; drain **slots-used 64 -> 0 -> 3** through one `ensure` with no `No space left on
device` (pg.log: 0 hits); `check.sh` exit code recorded above.

**Durability note.** `shim.c` is now reproducible from the repo: `tools/pg-local.sh` embeds it, `build_shim()`
materialises `$ROOT/shim.c` from the heredoc when the script is newer (or the file is missing, after
`mkdir -p "$ROOT"`), and recompiles `shim.so` when either is newer; a second `init` rewrote and recompiled nothing.
The only remaining durability caveat is the mirror itself (F2's second half, unchanged): `pg-shm-reap.c` still
carries its own copy of the entry/meta layout rather than a header shared with the shim, so `MAXIPC`/field-order
changes are caught only by `table_layout_ok()`'s canary. With the shim's canonical text now in the same file as the
helper, a future unit can generate both from one declaration — that is the open follow-up, along with the shim
table's location (`/tmp/sysvshm` is wiped between sessions, which is why the staged orphans had to be re-created
here).

## Gates 1-15 self-cert (no suppressions added)

| gate | verdict |
|---|---|
| 1 name-and-fail, no silent skip | PASS - every new path names itself: 3 new `PG FAILED:` messages, `AMBIG`, `ENTRY-SKIP/ENTRY-FAIL`, `RECLAIM HELD reason=...`, `SHIM REFUSED IPC_RMID`, `SHIM SHMDT-UNATTRIBUTED/UNMAPFAIL/ATTACH-UNTRACKED`. No `|| true`, no ignored rc. |
| 2 no dead code / no inert branch | PASS - `alloc_free_id`, `count_used_with_id`, `count_holders`, `any_used`, `attach_record`, `clear_by_key_id`, `collect_live_claims`, `claimed_live`, `cmdline_pgdata_arg`, `pidfile_key_id`, `reclaim_table` are all called; `--reclaim` is reachable from the CLI (`reclaim-shm`) and from `cleanup_stale`. |
| 3 one definition, no second copy | PASS with a recorded exception - the entry/meta layout mirror in the helper is a deliberate second copy (F2 follow-up, named above); nothing else duplicates a constant. |
| 4 a result is never discarded | PASS - `run_reaper`/`reclaim_pg_shm` capture rc and branch on it (0/11/12/14/other); `clear_by_key_id` returns 1 on unlink failure and reclaim counts `failed=`; the shim returns -1 with a named errno instead of unlinking. |
| 5 scratch/root single-sourced | PASS - `$ROOT`, `$PGDATA` unchanged; no fixture root touched. |
| 6 bounded waits, stated budgets | PASS - reclaim is a single bounded pass over MAXIPC entries, no polling, no sleep; `ensure`'s budget logic untouched (proved by the clamp re-tests). |
| 7 idempotence | PASS - 3x `ensure` on a live cluster; second `init` rewrote/compiled nothing; `ensure` after a crash reaps, drains, starts once. |
| 8 zero-day audit of every lint signal | PASS - the only compiler signal was `-Wformat-truncation` on `/proc/<d_name>/...` buffers (NAME_MAX 255 into 256): treated as a real buffer-bound bug and fixed by widening to 512, not suppressed; an audit compile with `gcc -O2 -Wall -Wextra` of the rebuilt helper is warning-free. The two `unused parameter 'perms'` warnings are inherent to interposing `shmget/semget` (the shim has no permission model) and existed before this unit; they are documented, not silenced, and the shipped build does not pass `-Wall`. |
| 9 security posture of syscall/shim code | PASS - removal is refusal-by-default on ambiguity (EBUSY) in both shim and helper; live-owner witness now also skips every entry claimed by ANY live postmaster's own pidfile; `/proc` unreadable, unresolvable live claims and unknown layout all refuse (rc 11/13); no new syscalls, no new setuid/file-permission surface, no path built from unvalidated input (keys are validated by `parse_long`, pgdata must be absolute). |
| 10 separation of concerns | PASS - allocator/counter logic in the shim, key resolution + orphan proof + drain in the helper, call-site policy in `cleanup_stale`, reporting in `reap_pg_shm`/`reclaim_pg_shm`. |
| 11 no new dependency | PASS - gcc only (two `gcc` lines, one per component); `mkdir -p` and shell builtins elsewhere. |
| 12 stdlib/Postgres policy | PASS - nothing added to the project side; scratch cluster unchanged. |
| 13 test evidence in writing | PASS - this file carries the before/after tables, the refusal transcript, the drain counts and the logs (`SHIM-F1-checksh.log`). |
| 14 no commit/push, provenance intact | PASS - no commit, no push; HEAD is still `42741b2` and every change is in `tools/pg-local.sh` plus this run folder. |
| 15 docs kept honest | PASS - the script's own header lists `reclaim-shm` and the drain (F4); the helper's layout comment no longer claims `meta()` resets the counter; `knowledge/local-postgres.md` now says the canonical `shim.c` is the `build_shim` heredoc regenerated into `$ROOT/shim.c`, lists `reclaim-shm` among the manual paths, and records the `AMBIG` answer. |

### Addendum - finding 5 (`shmdt` natt) measured, not just rewritten

Probe (`/tmp/natt-test.c`, `LD_PRELOAD=$ROOT/shim.so`): two `shmat` of one id, then detaches, with `natt` read
back through `shmctl(IPC_STAT)` on a specific id, and a second segment watched beside it.

```
AFTER 2x shmat(id=4): natt=2      other(id=5) natt=0
AFTER shmdt(first mapping):       natt=1      other natt=0
AFTER shmdt(second mapping):      natt=0      other natt=0
AFTER shmdt(unmapped address):    natt=0      other natt=0
SHIM SHMDT-UNATTRIBUTED addr=0x1234 (never mapped here; no entry decremented)
```

Under the pre-fix `shmdt` those three calls would have decremented whichever entry came first in the table
(`m->shm[i].natt > 0` scan) and unmapped nothing (`munmap(addr, 0)`); the critic's measured symptom was a block
reading `natt=33` then `natt=35` between two reads while the live cluster's own block sat at `natt=0`. natt is
still documented as advisory in the helper - the reaper still never treats it as evidence - but it is now counted
per-id and the mapping is actually released.

### Addendum — finding 5 (`shmdt` natt) measured, not just rewritten

Probe `/tmp/natt-test.c` under `LD_PRELOAD=$ROOT/shim.so`: two `shmat` of one id, detaches in order, `natt` read
back through `shmctl(IPC_STAT)` per id, with a second segment watched beside it.

```
AFTER 2x shmat(id=4): natt=2      other(id=5) natt=0
AFTER shmdt(first mapping):      natt=1      other natt=0
AFTER shmdt(second mapping):     natt=0      other natt=0
AFTER shmdt(unmapped address):   natt=0      other natt=0
SHIM SHMDT-UNATTRIBUTED addr=0x1234 (never mapped here; no entry decremented)
```

Pre-fix, those three detaches decremented whichever entry came first in the table and unmapped nothing
(`munmap(addr, 0)`); the critic's symptom was one block reading `natt=33` then `natt=35` between two reads while
the live cluster's own block sat at `natt=0`. `natt` is still documented as advisory and the reaper still refuses
to treat it as evidence, but it is now counted per id and the mapping is genuinely released.

### Final seal (15:58 UTC)

`bash -n` 9/9 clean; `gcc -O2 -Wall -Wextra` audit compile of the rebuilt helper warning-free; embedded heredoc vs
`$ROOT/shim.c` diff = identical after the last edit (`shim.c b1c564308e2844a16635558e2c85b9a2`, `shim.so
0eb842928912f40f726be52e693faf93`, regenerated 15:38:54/15:38:56); `check.sh` exit 0; 5433 UP under persistent task
`bg_4` (postmaster 21303, `database system is ready to accept connections`), provisioned and verified as `clinic`
against `clinic_test`; shim table `LIST entries=3 table=ok dup-ids=0 dup-entries=0`; HEAD still `42741b2`, nothing
committed, nothing pushed.
