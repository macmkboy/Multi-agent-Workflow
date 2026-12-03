# CRITIC — SHIM-F1-REPAIR blind adversarial re-review

Scope: `tools/pg-local.sh` (embedded `shim.c` heredoc + embedded `pg-shm-reap` + `cleanup_stale`/`reclaim_pg_shm`), at current HEAD = `caa5e51` ("SHIM-F1-REPAIR - reclaim refuses wholesale whenever any postmaster is alive ...").

Gate: 8/9 (syscall-level). Reviewer: blind (SHIM-F1-REPAIR-STATUS.md deliberately not read).

Verdict: **PASS** — F-A is genuinely closed; F-B, F-C and F-F are closed. Residuals F-D/F-E/F-G remain, none blocking.

## Verification table

| # | Check | Method | Result |
|---|-------|--------|--------|
| 1 | F-A blocker: reclaim vs LIVE 5433 (3 segments) | `LD_PRELOAD=shim.so pg-shm-reap --reclaim /workspace/.local/pgdata` with cluster UP | **PASS** — `RECLAIM HELD ... freed=0 live-postmaster=3552 reason=live-postmaster-present-in-container`, rc=15. No ENTRY-FREED line at all: refusal happens before the table is opened. |
| 2 | F-A: table untouched by the refusal | `pg-shm-reap --list` before vs after | **PASS** — identical both times: key=3123211 id=1 natt=1 size=56; key=1828585118 id=2 natt=1 size=27776; key=1465257214 id=3 natt=2 size=1048576. `LIST entries=3 table=ok dup-ids=0`. |
| 3 | F-A: no segment file unlinked | table entry count + absence of ENTRY-FREED/RMIDFAIL/cleared diagnostics | **PASS** — 3/3 entries still `used`, zero removal diagnostics emitted. The prior FAIL destroyed 2 of 3 segments; that path is structurally unreachable now (rows 4–5). |
| 4 | F-A: a second/other pgdata argument cannot talk past the guard | `--reclaim /workspace/.local/pgdata-alt` while 5433 is up | **PASS** — same wholesale HELD, rc=15. The guard never consults the `pgdata` argument, so it cannot be steered. |
| 5 | F-A: CLI path refuses too, not just the raw helper | `bash tools/pg-local.sh reclaim-shm` | **PASS** — `RECLAIM HELD ... reason=live-postmaster-present-in-container`, rc=15. |
| 6 | F-A: cluster still healthy after every refusal | `bash tools/pg-local.sh status` + `sql "select 1"` | **PASS** — `PG UP 127.0.0.1:5433`; `select 1` returned a row, rc=0. |
| 7 | F-A: refusal is a hard early return, not a per-entry filter | source read of `reclaim_table()` around `postmaster_present_anywhere()` | **PASS** — `any_pg = postmaster_present_anywhere(); if (any_pg != 0) { printf("RECLAIM HELD ..."); return 15; }` sits before the meta fd is opened / candidates collected. `-1` (unreadable /proc) also refuses. Fail-closed. |
| 8 | F-A re-proof at final state, all three entry points, one session | reclaim `$PGDATA`, reclaim `pgdata-alt`, `reclaim-shm`, then `--list` and a backend query | **PASS** — HELD/15 ×3 against pid 12125; table 3 entries before and after; 3 `seg.*` files still on disk; `serving as clinic`. |
| 9 | F-C: IPC_RMID is one critical section | source read, `shmctl` IPC_RMID branch | **PASS** — `meta_lock()` then lookup → `count_used_with_id()` → `unlink()` → `e->used=0; memset` → `meta_unlock()`. Single lock, released on every exit path (no `e`, holders!=1, normal). No nesting. |
| 10 | F-C: semctl IPC_RMID same discipline | source read, `semctl` IPC_RMID branch | **PASS** — identical ordering on the sem table; `SHIM REFUSED IPC_RMID semid=... held-by=...` then EBUSY. |
| 11 | F-C: unlink failure named, entry still cleared | source read | **PASS** — `SHIM IPC_RMID UNLINKFAIL id=%d %s (entry cleared, segment file left behind)`; slot not leaked. |
| 12 | F-C: no deadlock between reaper and shim | source read of both flock users + live cluster under repeated load | **PASS** — reaper does `LOCK_UN` before every `shmctl()`; shim takes one lock per call. Cluster served queries throughout, no hang. |
| 13 | F-C: AMBIG (rc14) still refuses, segment intact | hand-patched `.meta` so a second entry also holds id=1; `pg-shm-reap 999001 <pgdata>` | **PASS** — `AMBIG ... holders=2 reason=ambiguous-id unlink-refused`, rc=14, `/tmp/sysvshm/seg.1` still present (56 bytes). |
| 14 | F-C: id-mismatch (rc11) / shim EBUSY still hold | source read of both layers | **PASS** — reaper `reason=id-mismatch expected-id=` and `reason=table-changed` → 11; shim `holders != 1` → EBUSY + named line. |
| 15 | F-B: stale "meta() re-issues ids" rationale gone | `grep` of shim.c comments | **PASS** — comment now states ids are ALLOCATED (`alloc_free_id`, lowest unused) and names the old counter-reset rule as the source of duplicate id 2. |
| 16 | F-F: sha256 sidecars exist and match | `sha256sum` vs `shim.c.sha256` / `pg-shm-reap.c.sha256` | **PASS** — `75a29f2b...` and `88320d4a...` both match the on-disk sources exactly. |
| 17 | F-F: embedded heredocs byte-identical to durable copies | extracted both heredocs, `diff` | **PASS** — embedded shim.c (409 lines) == disk shim.c; embedded pg-shm-reap.c (617 lines) == disk. |
| 18 | F-F: unchanged source compiles nothing | sandbox ROOT: build twice, compare `shim.so` mtime + md5 | **PASS** — second build left mtime at 1796275752 and an identical md5. |
| 19 | F-F: edit to the durable copy forces a rebuild | append a comment to sandbox `shim.c`, rebuild | **PASS** — mtime advanced, durable copy restored from the heredoc (edit gone, stamp back to `75a29f2b`). |
| 20 | F-F: edit to the embedded heredoc forces a rebuild | edit heredoc comment, rebuild | **PASS** — durable copy regenerated with the edit, stamp → `f29591ca...`, binary recompiled (1796275793→1796275831). |
| 21 | F-F: corrupted sidecar forces a rebuild | overwrite `shim.c.sha256` with `deadbeef` | **PASS** — stamp restored to the correct hash on next build. |
| 22 | F-F: sha256sum + gcc only, no new dependency | `content_hash()` impl + build path | **PASS** — plain coreutils `sha256sum` and `gcc`. |
| 23 | `bash -n` clean | every tracked `*.sh` + `tools/*.sh` | **PASS** — 9/9 `ok`. |
| 24 | Octal knobs named-rejected, single `0` valid | `ready_budget` with HEADROOM=010/090/08/0/0.5/60 | **PASS** — `010`,`090`,`08` fail with the named leading-zero message; `0` accepted (cap 60); `0.5` rejected as non-whole; `60` clamps to 30. |
| 25 | GATE4F clamp intact for absurd magnitudes | `PG_READY_TIMEOUT_S=1e21`, `PG_READY_POLL_S=12345`, `GATE_WARM_TIMEOUT_S=1000000` | **PASS** — timeout+poll announced-clamped to 80 s; warm timeout above `PG_KNOB_MAX` named-rejected. No bash overflow. |
| 26 | Drain: refuses with a live cluster, frees with zero postgres | `stop`, `kill -9` all postgres, then `--reclaim` | **PASS** — cluster up: HELD/15. Zero postgres + 3 real crash orphans: `ENTRY-FREED ×3`, `freed=3 slots-used=0`, rc=0, no ENOSPC. |
| 27 | Drain: `kill -9` auto-recovery, single `ensure` | `kill -9` postmaster + children, one `ensure` | **PASS** — named stale-pidfile removal, orphan drain, `PG UP`, clinic/clinic_test both present (`1|1`). |
| 28 | Idempotency: 3× `ensure` | three consecutive `ensure` | **PASS** — `rc=0` and `PG UP` each time; `entries=3 dup-ids=0`. |
| 29 | Gate-9: no unsafe string/memory primitives | `grep` for strcpy/strcat/sprintf/gets/alloca | **PASS** — none. All paths via `snprintf` into sized buffers. |
| 30 | Gate-9: table mirror cannot overrun the real file | `8 + 64*sizeof(entry)*2` = 2056 vs `META_SIZE` 4096 vs actual `.meta` | **PASS** — 2056 bytes of struct inside a 4096-byte mapping; `.meta` is 4096 bytes. ~2 KiB slack. |
| 31 | Gate-9: `table_layout_ok` fail-closed | source read + live table | **PASS** — rejects zeroed header, non-positive ids, zero sizes → rc13 HELD, nothing freed. |
| 32 | `tools/check.sh` | background task `bg_19`, full output captured | **PASS** — `DONE: tools/check.sh exit 0` (`CHECK_SH_EXIT=0`). |

## Findings

### F-A is genuinely closed — the prior blocker

The old drain selected candidates per entry and protected only the `(key, id)` pair named by
`$PGDATA/postmaster.pid`. A live cluster owns three segments while its pidfile records one, so the
other two looked like orphans and were unlinked. That is fixed by removing the per-entry guess
entirely: `reclaim_table()` calls `postmaster_present_anywhere()` first, and any non-zero answer
(>0 a process, <0 unreadable `/proc`) returns before the meta file is even opened. The `pgdata`
argument is deliberately never consulted, so it cannot be used to steer the guard.

Verified live, three ways, at the start and again at the end of the campaign: `--reclaim $PGDATA`,
`--reclaim` with a *different* pgdata path, and the `reclaim-shm` CLI. All three returned
`RECLAIM HELD ... freed=0 ... reason=live-postmaster-present-in-container` with rc 15. Table 3/3
entries before and after, 3 `seg.*` files still on disk, and a fresh backend still authenticated as
`clinic` on `clinic_test`. The failure mode the prior review reproduced is not reachable now: there
is no code path from a live cluster to an `ENTRY-FREED` line.

Defence in depth is genuinely second-layer, not redundant: `collect_live_claims()` still builds the
per-pidfile key/id table and `claimed_live()` still skips those entries, and an *unresolved* claim
(fewer pidfiles than claimants, or a pidfile that cannot be parsed) also refuses wholesale with
`reason=live-postmaster-claim-unresolved`. Both layers fail closed.

### F-C is closed

`shmctl(IPC_RMID)` and `semctl(IPC_RMID)` each take `meta_lock()` once, then do entry lookup →
`count_used_with_id()` → `unlink()` → `e->used = 0; memset` → `meta_unlock()`. The check and the
unlink are in the same critical section, so an id released by another process cannot be re-issued
into `seg.<id>` between them. Every exit path unlocks exactly once; there is no nesting, and the
reap helper drops its own `flock` before it calls `shmctl`, so the two never hold the inode
simultaneously. Empirically: the live cluster served queries through every reclaim attempt with no
stall.

The refusal layers survive intact. I planted a duplicate id by hand-patching `.meta` and the reaper
answered `AMBIG ... holders=2 reason=ambiguous-id unlink-refused`, rc 14, with `seg.1` still on
disk. `id-mismatch` (11), `table-changed` (11), `not found` (12), `STATFAIL` (13) and the shim's own
`SHIM REFUSED ... held-by=N-used-entries` + EBUSY are all still present. Unlink failure is named
(`SHIM IPC_RMID UNLINKFAIL ... entry cleared, segment file left behind`) and does not leak the slot.

### F-B and F-F are closed

The shim header comment no longer claims `meta()` re-issues ids; it states `alloc_free_id()` returns
the lowest unclaimed id and names the old counter-reset rule as the cause of the measured duplicate
id 2.

Stamping is content-based end to end. `content_hash()` is plain `sha256sum`; both sidecars match
their sources byte for byte; both embedded heredocs are byte-identical to the durable copies, which
makes the "canonical copy is the heredoc" claim true rather than aspirational. In a sandboxed ROOT I
confirmed all four directions: unchanged source → no write, no compile, identical binary; durable
copy edited → restored from the heredoc and rebuilt; heredoc edited → durable copy regenerated and
rebuilt with a new stamp; sidecar corrupted → stamp repaired on next build. Nothing consults mtime.

`bash -n` is clean 9/9, the build needs only `gcc` + coreutils, octal knobs `010`/`090`/`08` are
named-rejected while a single `0` is accepted, and the GATE4F clamp still announces and applies
without any bash integer overflow (10^21 → 80 s, poll 12345 → 80 s, `GATE_WARM_TIMEOUT_S=1000000`
rejected against `PG_KNOB_MAX`).

### Drain safety confirmed

With zero postgres processes and three genuine orphans left by `kill -9`, the drain freed all three,
reported `slots-used=0`, and exited 0 with no `No space left on device`. With a live postmaster it
refuses wholesale. That is the correct scope: the bulk drain belongs to the pre-start moment, and
`cleanup_stale` already only reaches it after proving no live witness serves `$PGDATA`.

`kill -9` auto-recovery works from a single `ensure`: named stale-pidfile removal, orphan drain,
`PG UP`, and both `clinic` and `clinic_test` present. Three consecutive `ensure` calls are idempotent
(`rc=0`, `PG UP`, no duplicate entries).

### Residuals (not blocking)

- **F-D (layout mirror, second half).** The reaper still duplicates the shim's `entry`/`meta` layout
  by hand. It is now validated rather than trusted: `8 + 64*16*2 = 2056` bytes of struct inside a
  4096-byte `META_SIZE` mapping (confirmed 4096 on disk), and `table_layout_ok()` rejects zeroed
  headers, non-positive ids and zero sizes before anything is freed. A future field reorder would
  still need both copies edited together; the runtime check catches the corruption case, not the
  semantic drift case.
- **F-E (`/tmp` state wipe).** `SHIM_DIR` is still `/tmp/sysvshm`. A `/tmp` wipe while `$PGDATA`
  survives in `/workspace` leaves a cluster whose segments are gone; the next start recovers only
  because `ensure` re-drains and re-creates. The asymmetry between durable `PGDATA` and volatile
  shim state is unchanged and is inherent to the design.
- **F-G (IPC_PRIVATE key 0).** Confirmed real by direct probe: two `shmget(IPC_PRIVATE, ...)` calls
  return the same id (`a=4 b=4`) and the second silently aliases the first's segment, so a 2048-byte
  request gets the 1024-byte block. Unreachable from Postgres, which always supplies a real key, but
  it is a latent aliasing hole for any other client of the shim. Worth a one-line note in the shim
  header rather than a fix in this unit.
- **Reviewer artifact, not a defect.** Restoring `.meta` with `cp` while the cluster was live
  truncated the file under the running `mmap` and killed the postmaster. That is my own doing, not a
  behaviour the unit exercises (no code path in `pg-local.sh` or the reaper writes `.meta` that way);
  recovery via a single `ensure` was clean. Noted only so the next reviewer does not repeat it.
- **Harness artifact.** This container runs each tool call under `proot --kill-on-exit`, so a
  detached `start_detached` postmaster dies when the originating call returns. The cluster has to be
  held by a persistent background task (`pg-local.sh run`) to stay up across calls. Pre-existing
  harness behaviour, unrelated to this unit; `ensure` still recovers correctly from it.

## Closing

F-A is closed by construction rather than by narrowing: the drain no longer tries to distinguish an
orphan from a live cluster's unrecorded segments, because from outside the cluster that distinction
cannot be made. It refuses while any postgres-family process runs, and that refusal happens before
the table is opened. I could not make a live three-segment cluster lose a segment through any of the
three entry points, and the cluster served queries throughout. F-C's single-lock IPC_RMID, F-B's
corrected rationale and F-F's content-based stamping all verify as described. `tools/check.sh` exits
0 and `bash -n` is clean 9/9. Remaining residuals are F-D's hand-mirrored layout, F-E's `/tmp`
volatility and F-G's IPC_PRIVATE aliasing; none of them reopens the data-loss path this unit was
raised for.
