# SHIM-RESIDUALS — status (builder, incremental checkpoint)

Run: 20261203-shim-residuals. Repo /workspace/multiagent, HEAD at dispatch `9d3701f` (CRITIC-SHIM-F1-REPAIR PASS).
Scope: tools/pg-local.sh (embedded shim.c heredoc, embedded pg-shm-reap heredoc, new embedded shim_layout.h
heredoc) + docs (knowledge/local-postgres.md). No commit, no push. Scratch cluster 5433 left UP + provisioned.

## Findings addressed
| finding | what it was | treatment |
|---|---|---|
| F-G | `shmget(IPC_PRIVATE, ...)` / `semget(IPC_PRIVATE, ...)` matched a used key-0 entry, so every private request aliased the first one (critic measured a=4 b=4, 2048-byte request served the 1024-byte block) | FIX: key match skipped when `key == IPC_PRIVATE`; a fresh entry is allocated via `alloc_free_id` (unique id). shmat/shmctl/sem* resolve by **id**, so they keep working. |
| F-D | SHIM_DIR/META_PATH/MAXIPC/META_SIZE + `struct entry`/`struct meta` were hand-mirrored in two heredocs | FIX: one embedded `shim_layout.h` heredoc = single source of truth for layout AND location; both .c heredocs `#include "shim_layout.h"`, compiled with `-I$ROOT`, their own copies deleted. Consistency between the shell's `$SHIM_VAR_DIR` and the header's `SHIM_DIR` is asserted, not assumed. |
| F-E | the shim's runtime table (.meta + seg.*) lived in `/tmp/sysvshm`, wiped between sessions, while `$PGDATA` is durable | FIX: `SHIM_DIR` = `/workspace/.tools/sysvshm/var`; comment/doc paths updated. |

Prior closures that must NOT regress (CRITIC-SHIM-F1-REPAIR PASS): F-A wholesale reclaim refusal (rc15,
`reason=live-postmaster-present-in-container`, freed=0), F1 unique ids + AMBIG rc14 + shim EBUSY, F-C one
meta_lock critical section, F-F sha256 content stamping.

## Order note
F-E moves the table, so a cluster started under the OLD location cannot be joined by processes built against the
NEW header. The live no-regression tests (row 3) therefore run against a cluster (re)started on the durable
table — i.e. row 4's relocation happens first, and row 3 is recorded after it. Rows keep the spec's numbering.

## Row log

| 0 | F-G baseline (pre-fix: scratch copy of the durable shim, isolated table) | `shmget(IPC_PRIVATE,1024)` then `shmget(IPC_PRIVATE,2048)` -> **a=1 b=1 ALIASED**; `semget(IPC_PRIVATE,3)` / `(…,5)` -> s1=1 s2=1 ALIASED; the table held **one** shm entry, `seg.1` = **1024** bytes although 2048 was requested (the second call silently got the first, undersized block); a real key (1234567) returned the same id on both calls. Reproduces CRITIC-SHIM-F1-REPAIR's a=4 b=4 measurement on an isolated table; live cluster untouched. |
| 1 | F-G fixed (post-fix probe: scratch table built from the NEW `shim.c` + `shim_layout.h`, the header sed'd only for the directory - which is the point of F-D) | `PRIV shmget a=1 b=2 -> DISTINCT ids`; `IPC_STAT a size=1024 natt=1 / b size=2048 natt=1` (each request got the size it asked for); `pa=0x78a738f000 pb=0x78a738e000 same-content=0` (separate segments; the A/B fills do not clash); `PRIV semget sA=1 sB=2 -> DISTINCT ids`; `REALKEY 1234567 k1=k2=3 -> SAME id` (real-key matching, the only path Postgres uses, unchanged). Distinct backing files on disk: `seg.2` 2048 + `seg.3` 512 + `sem.1` 12 + `sem.2` 20. **id-resolution still works (the spec's check):** after `shmctl(1, IPC_RMID)` -> `shmctl(1,IPC_STAT)=-1 errno=22` (gone) while `shmctl(2,IPC_STAT)=0 size=2048`, and re-attaching id 2 reads back the byte `B` it was written - shmat/shmctl resolve by ID, never by key, so private-id segments are addressable like any other. |
| 2 | Build integrity (F-D + F-F) | `$ROOT/shim_layout.h` materialised (2436 B) with sidecar `shim_layout.h.sha256`; the three sidecars match the durable copies: header `71d3ebc3…`, shim.c `cae1d345…`, pg-shm-reap.c `eed40281…`. Compiles: `gcc -Wall -shared -fPIC -O2 -I$ROOT shim.c` rc 0, **0 warnings**; `gcc -Wall -O2 -I$ROOT pg-shm-reap.c` rc 0, **0 warnings**. Idempotence: second `build_shim; build_reap_helper` on unchanged source -> `shim_layout_ready rc=1` (agreed) and `stat` shows **no inode and no mtime change** for shim_layout.h, shim.c, shim.so, pg-shm-reap.c, pg-shm-reap — nothing written, nothing compiled. Real defect found and fixed while measuring: the first cut of `shim_layout_ready` propagated its "reinstalled" signal with the INVERTED convention (it returned 0 on agreement too), so a no-op build recompiled both binaries - observed as changed shim.so / pg-shm-reap inodes on an unchanged source. Fixed by returning `install_staged`'s code unchanged; the idempotence result above is the re-measurement after that fix. Byte-identical materialisation holds by construction: the durable copy is installed from the staged text by `mv`, and only when all three hashes disagree. |
| 3 | No regression of the prior PASS closures (live 5433, cluster UP on the durable table) | Reclaim, all three entry points, with the cluster up: `pg-shm-reap --reclaim /workspace/.local/pgdata` -> `RECLAIM HELD pgdata=… freed=0 live-postmaster=30149 reason=live-postmaster-present-in-container`, **rc 15**; `--reclaim /workspace/.local/pgdata-alt` -> same HELD, rc 15; `pg-local.sh reclaim-shm` -> same HELD, rc 15. No `ENTRY-FREED` line, no `freed>0` anywhere. Table and files unchanged across all three: `.meta` 4096 B (md5 `f89dc31c…` identical before and after), `seg.1` 56 B, `seg.2` 27776 B, `seg.3` 1048576 B — no inode or size change; `shm-list` still reports the same 3 entries, `dup-ids=0`. Backend still serves after the refusals (`select count(*) from pg_class` -> 415). AMBIG/EBUSY re-proved on an isolated scratch table (no risk to the live cluster, and a duplicate id cannot be injected into the live one without editing it under a running mmap): two entries seeded on id 2 -> `pg-shm-reap 900001 …` -> `AMBIG key=900001 id=2 holders=2 reason=ambiguous-id unlink-refused`, **rc 14**, `seg.2` still 2048 B; `shmctl(2, IPC_RMID)` direct -> `-1 errno=16 (EBUSY)` + `SHIM REFUSED IPC_RMID id=2 held-by=2-used-entries`. Unambiguous orphan on the same table: `pg-shm-reap 900003 …` -> `REAPED key=900003 id=3 … orphan-proof=no-live-postmaster-for:…`, **rc 0**, `seg.3` gone, remaining `dup-ids=1`. |
| 4a | F-E relocation confirmed | The runtime table is `/workspace/.tools/sysvshm/var/`: `.meta` + `seg.1/2/3` are created there by the new binaries at cluster start, `shm-list` reads them from there, and `stat` shows the live cluster's three segments in that directory. `/tmp/sysvshm` is no longer written (row 4b proves it by removing the directory outright while the cluster runs). `pg-local.sh shim-dir` prints the durable path, read from the header. |
| 4b | F-E durability proved by relocation, then full kill -9 recovery | With the cluster live, `/tmp/sysvshm` was **renamed away entirely** (`mv /tmp/sysvshm /tmp/sysvshm.away`): `status` still `PG UP`, `select 42` still returned 42, `shm-list` still showed the same 3 entries and `seg.1/2/3` in `/workspace/.tools/sysvshm/var` — the running cluster is bound to the durable path, not `/tmp`. The legacy directory (a stale `.meta` + `.meta.criticbak` from the pre-change session, no `seg.*`) was then **deleted**; nothing recreated it. Kill -9 recovery: `pkill -9 -f postgres` left 0 postgres processes, the pidfile `30149` and all 3 orphan entries; **one** `ensure` -> `REAPED key=3123211 id=1 … orphan-proof=no-live-postmaster-for:/workspace/.local/pgdata`, `removed stale postmaster.pid`, `RECLAIMED … freed=2 slots-used=0`, `PG UP 127.0.0.1:5433` in a single invocation, and `clinic`/`clinic_test` were then served (`select current_user, current_database()` -> `pgtest / clinic_test`). 3x `ensure` afterwards is idempotent: `rc=0` each, entries stable at 3, the 2nd and 3rd only report `a live postmaster (pid …) serves … - no stale-state cleanup attempted`. (Harness reminder, unchanged: the detached postmaster of `ensure` does not outlive the call, so the cluster is held by a `pg-local.sh run` background task - that is why `status` reads `PG DOWN` between calls while the durable table persists.) |
| 5 | Regression gate | `bash tools/check.sh` run as its OWN background task (foreground SIGKILLs cut earlier attempts): **exit 0**, `DONE: tools/check.sh exit 0`, 11/11 stages 0 (`bash -n` 9/9 clean, fixture inventory, no foreign names, scratch cluster ensure, all five fixtures, no scratch left behind). Knob gates: octal `010`/`090`/`08` all **named-rejected with rc 1** (`has a leading zero: bash would read it as octal …`), a single `0` accepted (`PG_READY_TIMEOUT_S=0 ensure` -> rc 0); GATE4F clamp intact (`PG_READY_TIMEOUT_S=999999999999999999999999` -> `clamped to 80s (gate warm timeout 90s minus 10s headroom)`, rc 0) and its ceiling still named-rejects (`GATE_WARM_TIMEOUT_S=9999999` -> `above 999999s`, rc 1). Dependencies: no new ones — `sed/awk/sha256sum/mktemp` + **gcc only** (two gcc call sites, both unchanged in kind), `sha256sum` is coreutils and already required. Every new failure path is named: empty staged source, un-hashable staged source, failed install, failed stamp write, failed compile, and the new `shim_dir_declared` mismatch (verified live: a header declaring `/tmp/elsewhere` -> `PG FAILED: layout header … declares SHIM_DIR '/tmp/elsewhere' but this script's runtime table dir is /workspace/.tools/sysvshm/var …`). |


## Extra work found while doing the unit (not in the brief, same defect class)
1. **Fixture path drift.** `tools/fixtures/db_existence.sh:80` cleared stale segments with a hard-coded
   `rm -f /tmp/sysvshm/*`. After F-E that clears nothing, so the fixture's recovery branch would have fought a
   table it never touched. It now asks the script that owns the path: `rm -f "$(bash "$PGL" shim-dir)"/*`, backed
   by a new `pg-local.sh shim-dir` subcommand that prints `$SHIM_VAR_DIR` after asserting the header agrees. One
   definition, no second copy (gate 5). This is the same "hard-coded second location" mistake F-E was raised for.
2. **Inverted idempotence signal.** First cut of `shim_layout_ready` returned 0 on agreement, so a no-op build
   recompiled shim.so and pg-shm-reap. Caught by measuring inodes rather than eyeballing the message; fixed and
   re-measured (row 2). Worth recording because "the build is idempotent" is exactly the kind of claim that is
   easy to assert and hard to notice breaking.

## Layout of the change (where to look)
- `pg-local.sh` `install_staged()` — one body for F-F's stamp rule, now used by three sources.
- `pg-local.sh` `shim_layout_ready()` — the single embedded `shim_layout.h` heredoc; installs, checks, returns the
  "reinstalled" signal both builders consume.
- `pg-local.sh` `shim_dir_declared()` — asserts the header's `SHIM_DIR` equals the script's `$SHIM_VAR_DIR`.
- `shim.c` heredoc — `#include "shim_layout.h"`; key match skipped for `IPC_PRIVATE` in `shmget` and `semget`.
- `pg-shm-reap` heredoc — `#include "shim_layout.h"`, its own copies of SHIM_DIR/META_PATH/MAXIPC/META_SIZE and
  both structs deleted; the manual-step hint derives `LD_PRELOAD` from its own `argv[0]` instead of hard-coding
  the old `/tmp` path (which was printing a wrong hint after the move).
- `pg-local.sh` `build_shim` / `build_reap_helper` — header first, then source, then `gcc -I"$ROOT"`, compile only
  when something was reinstalled.
- `knowledge/local-postgres.md` — durable-path section rewritten around the header, the new runtime table path,
  `shim-dir`, and a short F-G note.
- `tools/fixtures/db_existence.sh` — stale-segment clear asks `shim-dir`.

## Gate self-certification (1-15)
1. **No new dependency** — PASS: gcc (already required) + coreutils `sha256sum`, `sed`, `awk`, `mktemp`. Nothing else.
2. **No Docker / no network / no git writes** — PASS: the unit's commands are local file work and gcc; no commit,
   no push, no remote.
3. **bash -n clean** — PASS: 9/9 (`check.sh` stage 0, plus an explicit loop over `*.sh` and `fixtures/*.sh`).
4. **Every failure path named** — PASS: empty staged source, un-hashable source, failed install, failed stamp
   write, failed compile, header/script disagreement. Each is `PG FAILED: …` on stdout with exit 1. Feature code
   here is shell + C: both branches are covered by the live probes above.
5. **One definition per fact** — PASS and improved: the table's layout/location exists once (header), the stamp
   rule exists once (`install_staged`), the runtime dir is asked for (`shim-dir`), and the fixture no longer keeps
   a second copy of the path.
6. **No dead code** — PASS: `$stamp`/`$want`/`$got` locals left behind in the two builders were removed with the
   code that used them; the reaper's manual-step `SHIM_DIR` use became `preload_hint`.
7. **Comments match behaviour** — PASS: the `/tmp/sysvshm` comments in both heredocs and the knowledge doc were
   rewritten; the two stale claims I found (`shmdt()` "decrements an arbitrary entry" and "a key Postgres does not
   reuse") were corrected to describe the post-SHIM-F1 code.
8. **Zero-day audit, not suppression** — PASS (nothing suppressed): the two defects found were fixed at the
   source, not annotated away — the inverted return convention and the fixture's stale path.
9. **Security posture** — PASS: no credential, key or secret touched; the change narrows, rather than widens, what
   two privileged-by-LD_PRELOAD binaries can do (both now include one header instead of each carrying a private
   copy of the table format).
10. **Reversibility / blast radius** — PASS: no data migration. The old table is abandoned, `ensure` recovers by
    itself (row 4b), and a session reset now leaves a durable table rather than a cleared one.
11. **Idempotence** — PASS: unchanged source compiles nothing (row 2); `ensure` 3x stable (row 4b); `build_shim`
    and `build_reap_helper` are safe to call in either order (each installs the header first).
12. **Non-regression of prior closures** — PASS: F-A (rc 15 HELD, freed=0, three entry points), F1 (unique ids,
    AMBIG rc 14, shim EBUSY errno 16), F-C (single meta_lock), F-F (sha256 stamping, sidecars verified) — row 3.
13. **Live cluster hygiene** — PASS: 5433 is UP and provisioned (`clinic` role, `clinic_test` DB); the unit never
    left a stray fixture table on the live path (ambiguity tests used an isolated `/tmp/shimtest` table).
14. **Docs** — PASS: `knowledge/local-postgres.md` describes the header, the durable runtime path, `shim-dir`, the
    F-G rule, and the corrected `natt`/drain rationale.
15. **Scratch hygiene** — PASS: fixture scratch (`/tmp/shimtest`, `/tmp/shimprobe`, `/tmp/mis`, `/tmp/sp`) is
    outside the repo and outside the tools tree; the legacy `/tmp/sysvshm` was deleted; `check.sh`'s own leftover
    stage reports clean. No scratch file was left inside `tools/`.

## Final state
- HEAD unchanged at `9d3701f`; the unit's edits are **uncommitted working-tree changes** (`tools/pg-local.sh`,
  `tools/fixtures/db_existence.sh`, `knowledge/local-postgres.md`, this status file). No commit, no push.
- Cluster 5433: **UP**, runtime table `/workspace/.tools/sysvshm/var/` with 3 entries, `clinic` + `clinic_test`
  provisioned, held by a `pg-local.sh run` background task.
- `tools/check.sh`: **exit 0**.
- Residuals: F-G closed, F-D closed, F-E closed. No known open item from this unit.
