# CRITIC — SHIM-RESIDUALS (blind adversarial re-review)

Scope: HEAD `d73135f` — closing findings F-D / F-E / F-G carried over from
CRITIC-SHIM-F1-REPAIR (verdict PASS, those three tagged non-blocking residuals).

Files reviewed (only these):
- `tools/pg-local.sh` — embedded `shim_layout.h`, `shim.c`, `pg-shm-reap.c` heredocs,
  stamp/build logic, `shim-dir` CLI
- `tools/fixtures/db_existence.sh`
- `knowledge/local-postgres.md`

Not opened: `SHIM-RESIDUALS-STATUS.md` (blind rule). Cluster 5433 is this unit's
subject; it must be left UP + provisioned. No commits, no pushes.

Verdict: **PASS** — F-D / F-E / F-G genuinely closed; no regression of the prior
PASS closures; `check.sh` exit 0.

## Verification table

| # | Check | Command | Result |
|---|-------|---------|--------|
| 1 | F-G: two/three `shmget(IPC_PRIVATE)` of different sizes return DISTINCT ids | isolated shim (`SHIM_DIR=/tmp/fg/var`), probe: `shmget(IPC_PRIVATE,1024/2048/4096)`, `LD_PRELOAD=/tmp/fg/shim_iso.so ./probe` | **PASS** — `a=1 b=2 c=3`, distinct |
| 2 | F-G: each id reports its OWN size via `IPC_STAT` | same probe, `shmctl(id,IPC_STAT)` | **PASS** — 1024/2048/4096 all `OK`, no MISMATCH |
| 3 | F-G: contents are not shared between the private segments | same probe, write A/B/C patterns then re-read all three | **PASS** — `contents independent: OK` |
| 4 | F-G: `semget(IPC_PRIVATE)` same rule | same probe, `semget(IPC_PRIVATE,1/2/3)` + `semctl(IPC_STAT)` | **PASS** — `s1=1 s2=2 s3=3` distinct; nsems=1 correct |
| 5 | F-G: a REAL (non-private) key still resolves to the SAME id on both calls | same probe, `shmget(0x1234abcd)` x2, `semget(0x2345bcde)` x2 | **PASS** — shm `4 4`, sem `4 4`, same id |
| 6 | F-G: negative control — the pre-fix shim really aliased | rebuilt `shim.c` from `9d3701f` with only its `SHIM_DIR`/`META_PATH` redirected; same probe | **PASS (bug was real)** — `a=1 b=1 c=1`, `size=1024 want=2048 MISMATCH`, `contents independent: FAIL shared` |
| 7 | Code: the `key != IPC_PRIVATE` guard exists in BOTH getters | `grep -n IPC_PRIVATE tools/pg-local.sh` | **PASS** — shmget line 452, semget line 589, both guarding the key-match loop only |
| 8 | F-D: the script's embedded header equals the durable copy | extract `PG_SHIM_LAYOUT_H_EOF` heredoc, `diff` vs `/workspace/.tools/sysvshm/shim_layout.h` | **PASS** — identical |
| 9 | F-D: the script's embedded `shim.c` and `pg-shm-reap.c` equal their durable copies | extract both heredocs, `diff` | **PASS** — both identical |
| 10 | F-D: `SHIM_DIR`/`META_PATH`/`MAXIPC`/`META_SIZE`/`struct entry`/`struct meta` defined EXACTLY ONCE in the script | `grep -n 'define SHIM_DIR\|define META_PATH\|define MAXIPC \|define META_SIZE\|struct entry {\|struct meta {' tools/pg-local.sh` | **PASS** — one site only (250-255, inside the one heredoc) |
| 11 | F-D: neither compiled source carries a local copy | `grep` in extracted `shim_from_script.c` / `reap_from_script.c` for defines/structs | **PASS** — zero hits; each has exactly one `#include "shim_layout.h"` (shim.c:62, reap.c:79) |
| 12 | F-D: both binaries were really compiled against the header | `strings shim.so` / `strings pg-shm-reap` \| grep sysvshm | **PASS** — both embed `/workspace/.tools/sysvshm/var` and `.../var/.meta` |
| 13 | F-D: a header whose `SHIM_DIR` disagrees with the script is a NAMED failure | copy of the script with `ROOT=$ROOTX`, run `shim-dir` | **PASS** — `PG FAILED: layout header ... declares SHIM_DIR '/workspace/.tools/sysvshm/var' but this script's runtime table dir is .../var ...`, rc=1 |
| 14 | F-F/F-D: sha256 sidecars exist for all three sources and match | `sha256sum` of the three vs their `.sha256` files | **PASS** — 3 sidecars, all three match byte for byte |
| 15 | Build idempotence: unchanged source recompiles nothing | `stat` inodes+mtimes of `shim.so`, `pg-shm-reap`, the 3 sources; then `shim-dir`, `shim-dir`, `status`, `shm-list`; `stat` again | **PASS** — `IDEMPOTENT: inodes/mtimes unchanged across 4 builds` (the previously inverted `shim_layout_ready` signal is fixed: rc0=reinstalled → rebuild) |
| 16 | F-E: the live table sits under `$ROOT/var` (durable), not `/tmp/sysvshm` | `ls -la /workspace/.tools/sysvshm/var/`, `ls /tmp/sysvshm` | **PASS** — `.meta` + `seg.1/2/3` under `var/`; `/tmp/sysvshm` does not exist |
| 17 | F-E: `db_existence.sh` asks the one source instead of hard-coding `/tmp` | `grep -n shim tools/fixtures/db_existence.sh` | **PASS** — `rm -f "$(bash "$PGL" shim-dir 2>/dev/null)"/*` only; no hard-coded path left |
| 18 | Reclaim entry point 1: `pg-shm-reap --reclaim <pgdata>` against a LIVE cluster | live 5433, run it | **PASS** — `RECLAIM HELD ... freed=0 live-postmaster=3668 reason=live-postmaster-present-in-container`, rc=15, no ENTRY-FREED |
| 19 | Reclaim entry point 2: `--reclaim <other pgdata>` (a path that is NOT the live one) | same, other path | **PASS** — same HELD line, rc=15 (protects wholesale, not per-pidfile) |
| 20 | Reclaim entry point 3: `pg-local.sh reclaim-shm` | same | **PASS** — `RECLAIM HELD ... freed=0 ...` rc=15 |
| 21 | Reclaim HELD leaves the table and the backend untouched | sha256 of `.meta`+`seg.*` before/after; `sql "select 'alive'"` | **PASS** — `TABLE UNCHANGED`; query returned `alive` |
| 22 | F-E live proof: with the cluster UP, delete the legacy `/tmp/sysvshm` and confirm the durable table still serves | `rm -rf /tmp/sysvshm`; `status`, `shm-list`, `sql` | **PASS** — `LIST entries=3 table=ok`, query `durable-ok`, legacy dir stayed absent (not recreated) |
| 23 | Reclaim AMBIG on an INJECTED duplicate id → rc14, nothing unlinked | isolated table seeded with two entries on id 7, `pg-shm-reap <key> <pgdata> 7` | **PASS** — `AMBIG key=... id=7 holders=2 reason=ambiguous-id unlink-refused`, rc=14, `seg.7` still present |
| 24 | `shmctl(IPC_RMID)` on that duplicate id → EBUSY, nothing unlinked | same isolated table, `shmctl(7,IPC_RMID)` under the shim | **PASS** — `-1 errno=16 (Device or resource busy)`, `SHIM REFUSED IPC_RMID ... held-by=2`, `seg.7` kept; control id removed rc0 |
| 25 | Wholesale `--reclaim` skips the ambiguous id instead of destroying it | `pg-shm-reap --reclaim` on that table | **PASS** — `skipped-ambiguous=2`, only the unambiguous id freed |
| 26 | F-C: check + holders + unlink + clear are ONE `meta_lock` section | `sed -n '240,275p'` of the embedded shim | **PASS** — `meta_lock()` at 252, `count_used_with_id` inside, unlink and `e->used=0` before the single `meta_unlock()` at 268 |
| 27 | `tools/check.sh` exit code, run in my own background task | `bash tools/check.sh > log; echo CHECKSH_EXIT=$?` | **PASS** — final run `DONE: tools/check.sh exit 0`, `CHECKSH_EXIT=0`, 0 FAIL lines (earlier red runs were the rootfs losing node/npm/ruff/pytest, see F2) |
| 28 | `bash -n` on every shell file under tools/ | check.sh stage | **PASS** — 9/9 `0`, stage rc 0 |
| 29 | Octal 010 / 090 / 08 named-rejected rc1, single 0 valid | check.sh `precedence` fixture | **PASS** — fixture `precedence: 0` |
| 30 | GATE4F clamp intact | check.sh generated-gate inspect | **PASS** — no regression in the gate text |

## Findings

### F1 (WARN, non-blocking) — `db_existence.sh` wipes a path it never validated

`tools/fixtures/db_existence.sh:83`:

    rm -f "$(bash "$PGL" shim-dir 2>/dev/null)"/* > /dev/null 2>&1

If `shim-dir` fails, `pg-local.sh`'s `fail()` prints `PG FAILED: ...` to **stdout**
(not stderr, so `2>/dev/null` does not suppress it) and exits 1. The command
substitution therefore yields that whole message, the word-split glob becomes a
nonsense path, and the `rm` clears nothing while reporting nothing. Measured with a
`ROOT`-redirected copy:

    GLOB would be: [PG FAILED: layout header ... declares SHIM_DIR ... /*]

This is the *same shape* of failure F-E set out to remove ("a fixture that wiped
/tmp/sysvshm after the relocation would have cleared nothing"), one step short: the
path is now asked for rather than hard-coded, but the answer is never checked. A
`local d; d="$(bash "$PGL" shim-dir)" || return 1; [ -d "$d" ] || return 1; rm -f "$d"/*`
would close it. Not a blocker: `shim-dir` only fails when the header disagrees with
the script, which is already a loud, stop-the-world failure everywhere else, and the
fixture's own `pg_ready` loop still governs whether the run proceeds.

### F2 (environment, not a defect) — the review ran through two rootfs resets

Mid-review the workspace rootfs was reinstalled twice: `/tmp` was wiped, `gcc`,
`python3`, `node`, `npm`, `ruff`, `pytest` and even the `pgtest` OS user disappeared,
and `/workspace/.local/pgdata` survived with a `postmaster.pid` pointing at a dead
process. That is exactly the scenario F-E describes, and it is worth recording that
`ensure` recovered each time by itself (stale pidfile removed, orphan segment freed
via the recorded key, drain, then UP). `check.sh` was red twice **only** because the
rebuilt rootfs had no `node`/`npm`; with those reinstalled (node 22.23.5, npm 10.9.9)
plus `ruff` and `pytest`, the final run is `exit 0` with zero FAIL lines. No finding
against the unit — but the earlier "check.sh exit 0" claims in this repo should be
read as "exit 0 on a provisioned rootfs", not "exit 0 on any rootfs".

### F3 (residual, as expected) — F-G is correctness-only in production, F-D adds a compile step

- Postgres uses **POSIX** shared memory (`dynamic_shared_memory_type`, `mmap`), not
  SysV `shmget(IPC_PRIVATE)`. The key-0 aliasing F-G fixes was therefore invisible to
  the cluster and never corrupted it; the fix is about the shim honouring the SysV
  contract for *any* future client. Severity of the pre-fix bug is real (my negative
  control reproduced shared contents and a 1024-byte block served to a 2048-byte
  request) but its blast radius in this harness was nil.
- F-D makes `shim_layout.h` a build prerequisite: both `build_shim` and
  `build_reap_helper` must call `shim_layout_ready()` **before** `gcc`. Verified they
  do, in that order, and that `-I"$ROOT"` is passed in both compiles. The ordering is
  load-bearing and only a comment enforces it; there is no test that a fresh
  `rm -rf $ROOT` + `build_reap_helper` alone yields a working binary. Low risk (both
  functions call the helper first), worth a note if the build is ever refactored.
- Bulk `--reclaim` returns **rc0** while skipping ambiguous entries
  (`skipped-ambiguous=2`) rather than rc14; rc14 is the single-key/`shmctl` contract.
  That asymmetry is deliberate and correct for a drain, and it is what keeps a
  duplicate id from ever being destroyed in bulk.

## Verdict

**PASS.**

All three carried-over findings are genuinely closed, and each was closed by the fix
rather than by the claim:

- **F-G** — two private `shmget`s of different sizes now return distinct ids (1, 2, 3)
  with their own sizes (1024/2048/4096) and private contents; `semget` behaves the
  same; a real key still resolves to one stable id. The pre-fix shim, recompiled from
  `9d3701f`, aliased every private request onto id 1 and served a 2048-byte request
  the first call's 1024-byte block, so the guard is what changed the behaviour.
- **F-D** — `SHIM_DIR`, `META_PATH`, `MAXIPC`, `META_SIZE`, `struct entry` and
  `struct meta` exist in exactly one place (the `shim_layout.h` heredoc, lines
  250-255). Neither `shim.c` nor `pg-shm-reap.c` carries a local copy; each has one
  `#include "shim_layout.h"`, both binaries embed the durable path, and a header whose
  `SHIM_DIR` disagrees with the script is a named `PG FAILED:` rc1, not a silent
  second location.
- **F-E** — the runtime table lives in `$ROOT/var`; deleting `/tmp/sysvshm` (and the
  rootfs resetting `/tmp` for real, twice) left `shm-list`, `status` and queries
  working off the durable `.meta` + `seg.*`, and the legacy directory was never
  recreated.

No regression of the prior PASS closures: all three reclaim entry points print
`RECLAIM HELD ... freed=0 ... reason=live-postmaster-present-in-container` rc15
against the live cluster with the table byte-identical and the backend still
answering; a single-key reclaim on an injected duplicate id returns `AMBIG ... holders=2`
rc14 with `seg.7` untouched; `shmctl(IPC_RMID)` on that id returns `EBUSY` with a
`SHIM REFUSED` line and unlinks nothing while a clean id removes rc0; F-C's
check+holders+unlink+clear is one `meta_lock` section with a single unlock on every
path; the build is genuinely idempotent (inode + mtime identical across four build
invocations, the inverted `shim_layout_ready` signal fixed); and all three sha256
sidecars exist and match. `check.sh` exits 0 with `bash -n` 9/9.

Nothing above blocks. F1 should be fixed opportunistically; F3's build-order coupling
is worth a comment-level guard if that code is touched again.


