# PG-LOCAL-RECOVER2 — repair status (live log, written incrementally)

Unit: PG-LOCAL-RECOVER2 · started 2026-12-02T04:37Z
HEAD at dispatch: `b883c71` (docs commit recording the critic FAIL of PG-LOCAL-RECOVER)
Code under repair: `tools/pg-local.sh` as shipped at `ac87517` (663 lines) + `knowledge/local-postgres.md`
No commits, no pushes (standing directive). Cluster 5433 left UP + provisioned at the end.

## Intake of CRITIC-PG-LOCAL-RECOVER.md

| # | Finding | Critic class | My action | Where it lands |
|---|---------|--------------|-----------|----------------|
| 1 | Reaper removes a segment at `natt == 0` with no live-owner witness (`live_owner_present()` gated behind `natt != 0`); the live cluster's own recorded key sits at `natt=0` because shim `shmdt()` decrements an arbitrary entry | BLOCKER | FIX | `tools/pg-local.sh` embedded `pg-shm-reap.c` `main()`: the witness is consulted for EVERY candidate, `natt` reported only |
| 2 | "Computed IPCKey when the pidfile is gone" is inert (computed 36548486, PG records 3123211) and the docs claim it works | BLOCKER | FIX, option (a)-real: no derived key at all — the key is READ FROM what PG records (pidfile line 7, both tokens) and persisted durably by `record_shm_key` so a lost pidfile still leaves a real recorded key; `computed_pg_shm_key` deleted; docs corrected | `tools/pg-local.sh` (function deleted, `cleanup_stale` rewritten), `knowledge/local-postgres.md` |
| 3 | Documented first witness `/tmp/sysvshm/pids.<id>` is dead code (shim writes no `pids`) | BLOCKER | FIX by deletion: the witness and its claim are removed; the only claimed witness is the real `/proc` scan | `tools/pg-local.sh` embedded C (`live_owner_present`, header comment) |
| 4 | Size net (`want_bytes`) never armed by any call site — dead code with a safety claim | WARN | FIX by deletion, with the measured reason (the recorded key's own segment is 56 bytes; per-start sizes vary, so no expected size exists) | embedded C (parameter dropped), shell call sites |
| 5 | Live-owner scan is harness-wide by `comm`, not scoped to `-D $PGDATA` | WARN | FIX: scan requires `comm` postgres-family AND cmdline `-D` + `$PGDATA` | embedded C (new `comm_is_postgres` + `cmdline_serves_pgdata`) |
| 6 | `struct entry`/`struct meta`/`MAXIPC`/`META_SIZE`/`SHIM_DIR` duplicated between `shim.c` and the helper; shim dir hard-coded twice | WARN | ESCALATE (out of this unit's stated edit scope — the repair limits edits to `pg-local.sh` + its embedded helper, and shim.c only for a `pids` witness that finding 3 lets me delete instead). Recorded as a follow-up in Addendum, not silently dropped | Addendum |

## Measured facts before editing (evidence, not inference)

- Shim table read directly (`/tmp/sysvshm/.meta`, 4096 B, `<ii` + 64×`<iiIhh` shm + 64× sem):
  `shm[1] key=3123211 id=61 size=56 natt=0` — this is the key+id written on line 7 of the live `postmaster.pid`
  (`  3123211        61`), i.e. **the live cluster's own recorded key sits at `natt=0`** (critic C1b confirmed independently).
  `shm[20] key=1840379244 id=65 size=1048576 natt=30` — an entry of the same live cluster carries the drifted `natt=30`,
  which is what `shmdt()` decrements instead (shim.c:126-131 scans for the first entry with `natt > 0`).
- Sizes seen for this cluster across starts: pairs `size=27776` / `size=1048576` per start, plus the 56-byte segment
  PG reuses for its recorded key. No single predictable "expected size" for the recorded key exists.
- Key derivation check (mine, independent of the critic's): djb2 family over `/workspace/.local/pgdata`
  with init ∈ {0,1,131,5381,131071} × multiplier ∈ {5,17,31,33,131,65599,16777619} (32-bit and 64-bit, `((h<<5)-h)` and
  `((h<<5)+h)` forms) × folds {none, `-0x80000000` if top bit, `-0x40000000` if bit 40, while-subtract, mod 0x7FFFFFFF,
  mod 0x40000000, int32-abs} → **zero matches for 3123211**. Confirms finding 2's brute force: the recorded key is not a
  path hash the script can re-derive. Blocker 2 is therefore answered from PG's own record, not from a hash.
- Live postmaster cmdline (`/proc/15976/cmdline`) keeps `-D /workspace/.local/pgdata` as separate tokens; its
  children (`io worker`, `checkpointer`, `walwriter`, …) retitle to `postgres: …` and carry no `-D`. So a
  `-D $PGDATA` cmdline witness identifies exactly the postmaster that owns the block — the scoping finding 5 asks for.
- `pg.log` contains no `shmget(key=…)` detail line for any start, so the key cannot be recovered from the log.

## What changed in tools/pg-local.sh (diff summary, not a re-shipped listing)

Embedded `pg-shm-reap.c`:
- `main()` signature is now `pg-shm-reap <key> <pgdata> [expected_seg_id]` (`<pgdata>` required, absolute-path
  validated) plus a read-only `--list` mode. `DEFAULT_BYTES` and the whole `want_bytes` equality check are gone
  (finding 4: no call site ever armed it, and no predictable size exists).
- `live_owner_present(pgdata)` is called for EVERY candidate, before any removal, whatever `natt` reads. `natt`
  is only reported now. Live owner found or `/proc` unreadable → `HELD … reason=postmaster-serves-this-pgdata |
  proc-unreadable`, rc 11. The no-pidfile branch can no longer skip this (finding 1 + finding 2's hazard).
- The scan is scoped: `comm_is_postgres()` AND `cmdline_serves_pgdata()` (`-D` token + the data-dir path in the
  cmdline). The harness-wide comm-only assumption is deleted with the comment that leaned on it (finding 5).
- The `pids.<id>` witness is deleted, not faked (finding 3), together with `pid_alive()` which only it used.
- Added: entry re-read after the witness (`reason=table-changed` → HELD) and recorded-id agreement
  (`reason=id-mismatch` → HELD).
- `RMIDFAIL` now prints a manual step that exists: `LD_PRELOAD=… %s <key> <pgdata> [id]` using the helper's own
  argv[0], instead of the fictional `pg-local shim free <id>`.
- `table_layout_ok()` replaces the `next_shm_id <= MAXIPC` canary. Measured reason: `shim.c meta()` resets
  `next_shm_id` to 1 whenever it loads a table whose counter passed MAXIPC, so ids are re-issued and an id above
  the counter is normal (ids 2-6 coexisting with ids up to 65). The old canary would flag a healthy table.

Shell side:
- `computed_pg_shm_key()` DELETED (finding 2, option: no derived key). Replaced by `SHM_KEY_RECORD`
  (`$ROOT/pg-shm-keys`, durable `<key> <segment-id> <utc>`) written by `record_shm_key()` from postmaster.pid
  line 7 on every `cleanup_stale` and after every successful `ensure`; `recorded_shm_key()` reads the newest pair.
- `cleanup_stale`: records first; the no-pidfile branch now runs `pg_live_for_pgdata` BEFORE any reap; if a
  recorded pair exists it reaps with it, otherwise it says plainly that the key is unknown and gives the manual
  commands. The stale-pidfile branch passes both recorded tokens.
- `reap_pg_shm <key> <label> [segid]` via `run_reaper`: an `id-mismatch` HELD triggers exactly one retry of the
  same key with no expected id (documented: shim id re-issue after its counter reset), and the orphanhood proof
  is unchanged by that retry. rc 1 no longer blind-retries the helper; it names the real manual command.
- `build_reap_helper` recompiles when the binary is missing, when the durable source is older than the binary, or
  when this script is newer than the durable source, and rewrites the durable source from the heredoc in that
  case. (A stale 05:23 binary proved this was needed: the first fix run compiled an out-of-date `.c`.)
- New subcommands `reap-shm <key> [segment-id]` and `shm-list`, plus their header lines.

## Proof log

- **Blocker 1, load-bearing:** synthetic entry `key=777000001 id=1000 natt=0 size=4096` injected into
  `/tmp/sysvshm/.meta` (slot 21, `seg.1000` created) WHILE the real postmaster (pid 15976) served
  `/workspace/.local/pgdata`. `bash tools/pg-local.sh reap-shm 777000001 1000` →
  `HELD key=777000001 id=1000 natt=0 size=4096 live-owner=15976 reason=postmaster-serves-this-pgdata`, rc 11;
  `shm-list` still shows the entry and `seg.1000` still exists. Under the shipped code the same entry would have
  been removed with no witness consulted at all.
- **Same entry, genuine orphan:** after `kill -9` of pid 15976 (no live owner, no postgres-family process left),
  `reap-shm 777000001 1000` → `REAPED key=777000001 id=1000 natt=0 size=4096
  orphan-proof=no-live-postmaster-for:/workspace/.local/pgdata`, entry gone, `seg.1000` unlinked. So `natt==0`
  no longer blocks a legitimate reap either - the proof decides, not the counter.
- **Recorded-id net armed:** `reap-shm 3123211 999` (recorded key, wrong id, no live postmaster) →
  `HELD … reason=id-mismatch expected-id=999`, rc 11, entry `id=61` untouched.
- **kill -9 auto-recovery, single `ensure`:** `REAPED key=3123211 id=61 natt=0 size=56 orphan-proof=…` →
  `removed stale postmaster.pid (pid 15976 is dead, no live postmaster serves …)` → `PG UP 127.0.0.1:5433`,
  rc 0, 15.6 s, no manual step.
- **Idempotency:** 3× `ensure` on a healthy live cluster → `PG NOTE: a live postmaster (pid 7441) serves
  /workspace/.local/pgdata - no stale-state cleanup attempted` each time, `PG UP` each time,
  entries 27 → 27, `postmaster.pid` mtime identical (1796189937 both), record file did not grow (5 lines before
  and after - the dedup compares key+id, not the timestamp).
- **Recorded-id net, end-to-end:** after a `pg_ctl stop` that left a stale pidfile, `ensure` reaped
  `REAPED key=3123211 id=7 natt=0 size=56` - the id matched the current entry (7), so the net is armed and does
  not obstruct a legitimate reap.
- **Blocker 2 honest paths, both exercised:**
  (a) no pidfile + live postmaster → `PG NOTE: no postmaster.pid, but a live postmaster (pid …) serves … -
  nothing reaped` (the live check now runs in this branch, where the shipped code skipped it);
  (b) no pidfile + no live postmaster + record hidden → `PG NOTE: no postmaster.pid and no record in
  /workspace/.tools/sysvshm/pg-shm-keys - the SysV key PostgreSQL used for /workspace/.local/pgdata is unknown,
  so no orphan can be identified automatically … 'shm-list' … 'reap-shm <key> <segment-id>'`, rc 0, cluster then
  started normally. No claim of a computed key survives anywhere in the file (`grep computed_pg_shm_key` = 0 hits).
- **Knobs:** `PG_READY_TIMEOUT_S=010 / 090 / 08` and `PG_READY_HEADROOM_S=090` all named-rejected with the octal
  message, rc 1; a single `0` is accepted (`PG_READY_TIMEOUT_S=0` on a live cluster → `PG UP`, rc 0; on a down
  cluster it names itself: `never opened its listen socket within 0s`).
- **bash -n:** 8/8 shell files clean (pg-local.sh, bootstrap-tdd.sh, check.sh, fixtures/{db_existence,fixture_lib,
  node_fail_closed,precedence,ts_local_compiler}.sh).
- **The exact scenario the critic could not run destructively, run here (finding 1's B4 hazard, final state):**
  with the scratch cluster UP and served by postmaster pid 15906, the live `postmaster.pid` line 7 reads
  `3123211 16` and the shim entry `key=3123211 id=16 natt=0 size=56` exists - the shipped code's condition for
  removing it with no witness at all. `bash tools/pg-local.sh reap-shm 3123211` (invoked directly, bypassing
  `ensure`'s own pre-check) → `HELD key=3123211 id=16 natt=0 size=56 live-owner=15906
  reason=postmaster-serves-this-pgdata`, rc 11; the entry is still in `shm-list` and `status` still says
  `PG UP 127.0.0.1:5433`. The durable record's newest line (`3123211 16`) agrees with the live pidfile, so the
  recording path is current.
- **Helper build hygiene proved:** after editing the heredoc, `build_reap_helper` rewrote
  `/workspace/.tools/sysvshm/pg-shm-reap.c` from the script and recompiled (source and binary both 05:29,
  `grep -c table_layout_ok` = 4 in the durable source). Before that fix the 05:25 binary had been compiled from
  the 05:23 source - the exact silent divergence the new stamp rule prevents.

## REVIEW-INTAKE

| Finding (CRITIC-PG-LOCAL-RECOVER.md) | Class | Action | Evidence / where |
|---|---|---|---|
| 1 natt==0 removal without live-owner proof; no-pidfile branch skips the shell's own live check | BLOCKER | FIX (accepted) | helper `main()` witness always runs; shell `cleanup_stale` runs `pg_live_for_pgdata` in the no-pidfile branch; synthetic proof above |
| 2 inert computed-IPCKey path + docs claiming it works | BLOCKER | FIX (accepted, option (b)+record): derived key deleted, pidfile-recorded key persisted, docs corrected | `computed_pg_shm_key` deleted; `record_shm_key`/`recorded_shm_key`; `knowledge/local-postgres.md` updated; honest-path messages above |
| 3 documented `pids.<id>` witness is dead code | BLOCKER | FIX (accepted, by deletion - the honest half of the choice) | `pids` reads and `pid_alive()` deleted; the only claimed witness is the `/proc` `-D $PGDATA` scan; sole remaining "pids" mention is the note that the claim was deleted |
| 4 size net never armed / misleading size-safety claim | WARN | FIX (accepted, by deletion with measured reason) | `expected_bytes`/`DEFAULT_BYTES` removed; measured: the recorded key's own entry is 56 bytes while per-start entries are 27776/1048576 - no expected size exists |
| 5 harness-wide comm-only live scan | WARN | FIX (accepted) | `comm_is_postgres` AND `cmdline_serves_pgdata`; live test shows `live-owner=15976` only for the postmaster whose cmdline carries `-D /workspace/.local/pgdata` |
| 6 meta-layout mirror duplicated with shim.c; SHIM_DIR hard-coded twice | WARN | **ESCALATE (out of this unit's edit scope)** - the repair scopes edits to `tools/pg-local.sh` + its embedded helper (and shim.c only for a `pids` witness that finding 3 lets me delete instead). A shared `shim_layout.h` would mean changing `shim.c` and rebuilding `shim.so` under a live cluster: a separate unit. Mitigated in this unit only by strengthening the run-time validation (`table_layout_ok`). Recorded here, not silently dropped | This table + follow-up list |

### New open items found while repairing (recorded, not fixed here)

1. **shim.c id re-issue** (`meta()` resets `next_shm_id` to 1 once it passes MAXIPC): ids can then duplicate
   across entries (measured: `key=3134520 id=5` and `key=1136277246 id=5` in the same table), and `shmat`/`shmctl`
   look up by id, first match wins. Belongs to `shim.c`, not `pg-local.sh`. The reaper is immune (it looks up by
   key and only verifies the entry's own id), and `reap_pg_shm` names the drift and retries once with no expected
   id. Follow-up unit for the shim.
2. **shim.c `shmdt()` decrements an arbitrary entry's natt** (shim.c:126-131) - the root cause of finding 1's
   `natt==0` live-cluster state. Handled by refusing to trust natt; the shim bug itself remains a follow-up.
3. **Residual window after `kill -9`:** the postmaster's children (checkpointer, io workers…) can outlive it for
   about a second, and the `-D $PGDATA` witness only sees the postmaster. Unlinking the segment file while a
   lingering child still maps it is harmless (the inode survives until the last mapping closes) and the reaper
   never unmaps anything; recorded as an accepted, named residual rather than papered over.

## Gate 1-15 self-cert (diff: `tools/pg-local.sh` shell + its embedded C helper + `knowledge/local-postgres.md`)

- **1 pass** - each behaviour is proven by its own command (synthetic HELD, orphan REAPED, id-mismatch HELD,
  recovery, idempotency, knobs); no test asserts across unrelated concerns.
- **2 pass** - guard clauses and early returns in `main()`/`cleanup_stale`/`reap_pg_shm`; nesting stays ≤3.
- **3 pass** - `reap_pg_shm` 3 args (key, label, seg-id), `run_reaper` 2, `cmdline_serves_pgdata` 2,
  `live_owner_present` 1, `table_layout_ok` 1; nothing gained a 4th.
- **4 pass** - every I/O boundary names itself: `open`/`mmap`/`flock` → STATFAIL rc 13; `shmctl(IPC_RMID)` →
  RMIDFAIL + copy-pasteable manual step; `open` failure for the record file is tolerated, not silent; every shell
  rc (0/11/12/1/other) has a named branch; `read_pid_line`/`is_whole_number` guard malformed pidfiles.
- **5 pass-with-record** - no new duplication and no new hard-coded path (the record file hangs off `$ROOT`);
  the pre-existing meta-layout mirror is finding 6, escalated above rather than cloned further.
- **6 N/A** - no UI/backend layering in a shell tool.
- **7 justified** - shell + C styled to match the file; `bash -n` 8/8 clean; no shell linter exists in this repo to run.
- **8 pass** - nothing suppressed. Two claims were deleted instead of quieted (computed key, `pids.<id>`), and the
  one relaxed check (`next_shm_id <= MAXIPC`) was relaxed only against a measured healthy table.
- **9 pass** - security read of my own diff: the reaper still touches only a key named on its command line,
  refuses without positive orphanhood proof, holds the shim's flock while reading the table, reads only `/proc`
  and its own data dir, and the new `--list` mode is read-only (`O_RDONLY`, `PROT_READ`).
- **10 N/A** - no commits, no pushes by this unit (orchestrator owns git).
- **11 N/A** - no cache involved; the one durable record (`pg-shm-keys`) is an append-only log deduplicated
  against its newest pair, not a cache.
- **12 pass** - idempotency re-verified (3× ensure: nothing reaped, table and pidfile unchanged) and repeated
  `record_shm_key` calls do not grow the record.
- **13 N/A** - no user-facing string normalisation in scope.
- **14 justified** - the helper's argument list changed (`<key> <pgdata> [seg-id]`) and two subcommands were added;
  both are internal to this harness tool, documented in the file header and in `knowledge/local-postgres.md`. No
  dependency or version pin touched; no external contract changed.
- **15 N/A** - the diff touches no TypeScript unit or tsconfig; the repo's `tsc --noEmit` fixture
  (`tools/fixtures/ts_local_compiler.sh`) runs inside `tools/check.sh`, whose exit code is recorded below.

## tools/check.sh (run once, whole gate)

`bash tools/check.sh` → **exit 0** (`DONE: tools/check.sh exit 0`), log kept at
`tasks/20261201-equityscout-tdd-replication/PG-LOCAL-RECOVER2-checksh.log`. Warm scratch stage:
`attempt 1/4: timeout 90s bash pg-local.sh ensure` → the repaired pre-flight met a stale pidfile left by the
previous invocation's detached postmaster and self-healed it:
`REAPED key=3123211 id=13 natt=0 size=56 orphan-proof=no-live-postmaster-for:/workspace/.local/pgdata` →
`removed stale postmaster.pid (pid 8998 is dead, no live postmaster serves …)` → `PG UP` ×2 →
`confirmed UP via pg-local.sh status` → `fixture scratch cluster (pg-local ensure): 0`.
Fixtures db_existence / node_fail_closed / precedence / ts_local_compiler all 0, `no fixture scratch left
behind: 0`, `no foreign project names: 0`.

## Done-Gate evidence (the TDD gate is the phase record of the unit this repairs)

- Unit type: repair of a tooling unit (no new product behaviour). Its Green proof is the reaper's two-sided
  behaviour under the *changed* rule plus the unbroken Keep-Working list; the repo's `tools/check.sh` is the
  harness-level gate and it is green (exit 0, above).
- Red→Green of the blocker: the shipped code removed the synthetic `natt==0` segment with no witness consulted
  (critic B4/B5, mechanism-level); after this repair the identical synthetic entry against the identical live
  cluster answers `HELD … live-owner=15976 reason=postmaster-serves-this-pgdata`, rc 11, entry and `seg.1000`
  untouched, and the same entry once genuinely orphaned is `REAPED … orphan-proof=…`. Both halves measured on
  this host in this unit.
- Keep-Working list re-run after the fix, all green: kill -9 auto-recovery in one `ensure` (reap + stale-pid
  removal + restart + accepting + provisioned, 15.6 s); idempotency 3× (27 entries → 27, pidfile mtime
  unchanged, `PG UP` ×3); octal `010`/`090`/`08` named-rejected and single `0` accepted; GATE4F digits clamp
  untouched (no change to `digits_exceed`/`ready_budget`); `bash -n` 8/8; gcc-only (no new dependency, helper
  recompiled from the same embedded source); every failure path names itself (STATFAIL / NOTFOUND / HELD /
  RMIDFAIL / PG FAILED with the manual command).
- Scratch cluster left as required: 5433 UP and provisioned (`clinic` / `clinic_test`) - held up by a persistent
  `pg-local.sh run` background task, verified with `status` and `sql` in the closing step.
- Git state: **no commits, no pushes.** `git status` shows `M tools/pg-local.sh`, `M knowledge/local-postgres.md`
  and the untracked `PG-LOCAL-RECOVER2-STATUS.md` + `PG-LOCAL-RECOVER2-checksh.log`. Diff: 325 insertions,
  144 deletions across the two files.

## Closing

PG-LOCAL-RECOVER2 repairs all three blockers of CRITIC-PG-LOCAL-RECOVER and both warns inside the unit's stated
edit scope. (1) The reaper no longer infers orphanhood from `natt`: `live_owner_present()` - now scoped to
`comm` postgres-family AND a `-D $PGDATA` cmdline (warn 5) - is consulted for every candidate before any
`shmctl(IPC_RMID)`, in the no-pidfile branch too, and unreadable `/proc` is treated as "no proof", not as "free".
Proven both ways with a synthetic `natt=0` entry while pid 15976 served the data dir (HELD, nothing removed) and
the same entry after a real `kill -9` (REAPED, recovered end-to-end). (2) The inert computed-IPCKey path is
deleted, not decorated: nothing derives a key any more; the key and segment id PostgreSQL records on
`postmaster.pid` line 7 are copied into a durable record on every pre-flight and every successful `ensure`, and
when neither the pidfile nor that record exists the script says so and hands over `shm-list` / `reap-shm`. The
false claim in `knowledge/local-postgres.md` is rewritten to match the code. (3) The `pids.<id>` witness is
deleted rather than faked, together with `pid_alive()`, and the docs now claim only the witness that exists.
Warn 4's never-armed size net was removed with the measured reason it could never have been armed (the recorded
key's own segment is 56 bytes while per-start segments are 27776/1048576). Warn 6 (meta-layout duplication) is
ESCALATE, recorded in REVIEW-INTAKE with the reason (it needs a `shim.c` change and a `shim.so` rebuild under a
live cluster, outside this unit's edit scope) and mitigated only by stronger run-time validation. Two further
shim-side defects found while repairing are recorded as follow-ups, not fixed here: `shmdt()` decrementing an
arbitrary entry's `natt` (the root cause of the whole natt problem) and `meta()` re-issuing segment ids after
resetting its counter (measured duplicate id 5 across two entries). `tools/check.sh` ran green end-to-end at exit
0, including self-healing a stale pidfile with the repaired pre-flight, and 5433 is left UP and provisioned.
