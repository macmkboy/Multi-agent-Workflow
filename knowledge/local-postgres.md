# Local PostgreSQL for testing (this device)

Local Postgres works **out-of-the-box** in the workspace, through a file-backed
SysV IPC shim. It is started **on demand** and stopped when the task is done —
never kept running, because this device has limited memory (no keepalive job,
no watchdog loop; both were tried and deliberately removed).

## Why a shim is needed
The proot container exports no SysV IPC: `shmget`, `semget` and friends return
errno 38 `ENOSYS`, and `/dev/shm` is not creatable. A bare `initdb` therefore
fails. `LD_PRELOAD` of the shim closes the gap. Environment tooling only, never
project code.

Verified: `shmget ret=-1 errno=38 (Function not implemented)` unpatched; with the
shim, cross-process shm + semaphore acquisition work.

## Durable paths (never /tmp — it is wiped between sessions)
Everything the shim needs to survive a session is under `/workspace/.tools/sysvshm`, and the LAYOUT AND LOCATION
of the shared table are declared in exactly one place: `shim_layout.h`, whose canonical copy is the heredoc inside
`pg-local.sh`'s `shim_layout_ready()`. `shim.c` and `pg-shm-reap.c` both `#include` it and are compiled with
`-I/workspace/.tools/sysvshm`, so the two programs cannot describe the same table two different ways (they used
to, and that hand-mirroring was the finding F-D removed).

- layout: `/workspace/.tools/sysvshm/shim_layout.h` — `SHIM_DIR`, `META_PATH`, `MAXIPC`, `META_SIZE`, and
  `struct entry` / `struct meta` (the on-disk shape of `.meta`). Materialised from its heredoc under the same
  content-stamp rule as the two sources, with a `shim_layout.h.sha256` sidecar, and always installed BEFORE
  anything is compiled. A header that has to be reinstalled recompiles both binaries; an unchanged one compiles
  nothing. `pg-local.sh shim-dir` prints the runtime directory (derived from the header) for anything that needs
  to clear stale segments.
- shim: `/workspace/.tools/sysvshm/shim.c` → `shim.so` (gcc `-shared -fPIC -O2 -I.`). The canonical copy of
  `shim.c` is the heredoc inside `pg-local.sh`'s `build_shim` (SHIM-F1). The build is stamped by CONTENT, not by
  mtime: a `shim.c.sha256` sidecar records the hash the shipped binary was built from, and the staged heredoc,
  the durable copy and that sidecar must all agree — otherwise the durable copy is replaced from the heredoc and
  `shim.so` is recompiled. An edit to either copy forces a rebuild; an unchanged source compiles nothing.
- crash-recovery helper: `/workspace/.tools/sysvshm/pg-shm-reap.c` → `pg-shm-reap` (the `shmctl(IPC_RMID)`
  replacement for `ipcrm`, which cannot work here because the kernel shm syscalls are ENOSYS; built by
  `pg-local.sh`'s `build_reap_helper` on demand, stamped the same way via `pg-shm-reap.c.sha256`)
- **runtime table: `/workspace/.tools/sysvshm/var/`** — `.meta` plus `seg.<id>` and `sem.<id>`. This is what
  finding F-E moved: it used to be `/tmp/sysvshm`, which a session reset wipes while `$PGDATA` survives, leaving
  a live data dir whose segments are gone. Nothing in the tools tree writes `/tmp/sysvshm` any more.
- cluster data: `/workspace/.local/pgdata`
- control script: `/workspace/multiagent/tools/pg-local.sh`

## Crash recovery (PG-LOCAL-RECOVER, repaired by PG-LOCAL-RECOVER2)
`ensure` runs an idempotent pre-flight before its wait/provision flow. If the previous postmaster was
unclean-killed, it removes the stale `postmaster.pid` (only when the recorded pid is dead AND no live
`postgres -D $PGDATA` exists) and frees the orphaned SysV segment of **$PGDATA's own recorded key only**.

Which key that is, stated plainly: PostgreSQL records it on line 7 of `postmaster.pid`
(`<key> <segment-id>`, measured `3123211 61`), and `pg-local.sh` copies that pair into
`/workspace/.tools/sysvshm/pg-shm-keys` on every pre-flight and after every successful `ensure`. **There is no
computed key.** The data-dir path does not encode the key deterministically - a djb2-family search over
`/workspace/.local/pgdata` (init 0/1/131/5381/131071 × mult 5/17/31/33/131/65599/16777619 × 32- and 64-bit folds)
never produced the recorded `3123211` - so the earlier "computed IPCKey for the pidfile-less case" fallback was
deleted rather than kept as a claim that never matched. If the pidfile is gone, cleanup uses the copy in
`pg-shm-keys`; if that is gone too, no key is known, `ensure` says exactly that, and the manual commands are
handed over.

Removal requires PROOF of orphanhood, never a counter reading: the reaper always consults the live-owner witness
(a postgres-family process whose cmdline carries `-D <pgdata>`) before `shmctl(IPC_RMID)`, including the
no-pidfile case, and holds the shim's flock while it does. `natt` is reported but is not evidence - the shim
never decrements it when an attacher dies (there is no exit hook; SHIM-F1 made `shmdt()` attribute its own
mapping, but a process that is simply killed still leaves its count behind), so a live cluster's own
recorded key normally sits at `natt=0`. Unproven means HELD: nothing is removed. After a SIGKILLed postmaster
this was verified end-to-end: one `ensure` reaped the orphan by its recorded key+id, cleared the pidfile,
restarted, reached accepting, and provisioned `clinic`/`clinic_test` with no manual step. A leaked main-block
segment of a key Postgres does not reuse does not block startup on its own - but it does eat one of the shim's
64 slots, which is a different outage (see the drain below).

## `IPC_PRIVATE` means "a new segment" (SHIM-RESIDUALS F-G)
`shmget(IPC_PRIVATE, …)` and `semget(IPC_PRIVATE, …)` always allocate a fresh entry with a fresh unique id; they
never match an existing key-0 entry. Key 0 is a perfectly legal stored key, so before this fix every private
request aliased the first one (measured: 1024 then 2048 bytes both returned id 1, and the second got the first,
undersized block). Postgres never passes `IPC_PRIVATE`, which is why the hole was invisible to it. Lookup by key
happens only at get-time - `shmat`, `shmdt`, `shmctl` and `semctl` resolve objects by ID - so the private
segments behave exactly like the keyed ones.

## The orphan drain (SHIM-F1 / finding 6; scope corrected by CRITIC-SHIM-F1-RECLAIM F-A)

A killed postmaster leaves **every** segment it owned in the shim's table (measured: 56/64 slots, 20.5 MiB of
`natt=0` orphans), and a full table refuses the next start with "No space left on device". `ensure` drains it
after the single-key recovery; `pg-local.sh reclaim-shm` does the same by hand.

**The drain refuses wholesale while any Postgres runs.** A live cluster owns many segments - the PG18 scratch
cluster has three (main block, buffer floor, WAL I/O index) - while `postmaster.pid` line 7 records exactly ONE
`(key, id)`, and the shim keeps no per-process registry, so a live cluster's full segment set is not enumerable
from outside. Protecting only the recorded pairs is what destroyed 2 of 3 segments of a healthy cluster in
CRITIC-SHIM-F1-RECLAIM: the postmaster stays UP and every later backend dies with
`FATAL: could not map shared memory segment`. So the drain's first check is "does any postgres-family process run
in this container"; if one does it answers `RECLAIM HELD ... reason=live-postmaster-present-in-container`,
`freed=0`, exit **15**, having freed nothing. Helper exit codes: `0` drained, `11` HELD (`/proc` unreadable, or a
live cluster's recorded claim unreadable), `13` table layout not ours, `15` HELD (a cluster is up), `1` a named
per-entry failure. `reap-shm` stays key-scoped with its own live-owner proof (`11` HELD, `14` AMBIG). There is
deliberately no `--force` variant of the drain: the refusal is the point of the finding.

Manual paths, all safe against a live cluster: `pg-local.sh shm-list` (read-only dump of the shim's segment
table, including a `dup-ids=` count), `pg-local.sh reap-shm <key> [segment-id]`, which applies the same proof and
answers HELD (or `AMBIG` when an id is claimed by more than one entry) instead of
removing anything, `pg-local.sh reclaim-shm`, which refuses outright while a cluster is up, and
`pg-local.sh shim-dir`, which prints the runtime table directory (read from `shim_layout.h`) for anything that has
to clear stale segments - never hard-code that path a second time.

## Using it
```bash
bash /workspace/multiagent/tools/pg-local.sh status   # PG UP (pg_isready: accepting) / PG STARTING (listens, not accepting) / PG DOWN
bash /workspace/multiagent/tools/pg-local.sh ensure   # init if needed + start if down + wait until ACCEPTING + create role/db
                                                      # a failed provision is a named failure, never "PG UP"
bash /workspace/multiagent/tools/pg-local.sh run      # postmaster in foreground (use as a persistent background task)
bash /workspace/multiagent/tools/pg-local.sh stop     # stop when the unit is finished
bash /workspace/multiagent/tools/pg-local.sh dsn      # postgres://clinic@127.0.0.1:5433/clinic_test
bash /workspace/multiagent/tools/pg-local.sh shim-dir # /workspace/.tools/sysvshm/var (the runtime table directory)
bash /workspace/multiagent/tools/pg-local.sh sql "SELECT 1;"
```
- Postgres refuses uid 0, so everything runs as `pgtest` via `runuser`, with
  `LD_PRELOAD=/workspace/.tools/sysvshm/shim.so`.
- **A detached start does not survive here.** `pg-local.sh ensure` (and plain
  `pg_ctl start`) launch a postmaster that dies when the shell invocation ends.
  For anything that must stay up across tool calls, start it as a persistent
  background task with `pg-local.sh run`. `ensure` is still correct for
  one-shot work inside a single invocation (build + init + start + create role/db).
- Port **5433**: the phone's Termux Postgres owns 5432 and the workspace shares
  the phone's loopback, so the shim cluster takes its own port.
- Postmaster flags that work: `-p 5433 -c listen_addresses=127.0.0.1
  -c dynamic_shared_memory_type=sysv -c max_wal_senders=0
  -c max_parallel_workers=0 -c shared_buffers=32MB`.
  `max_wal_senders=0` also stops the logical replication launcher being
  SIGKILLed. PG 18 rejects `dynamic_shared_memory_type=none` (valid: posix, sysv, mmap).

## Liveness probe: `pg_isready` (installed)
`pg_isready` **is** present in this workspace — `postgresql-client-common` ships
`/usr/bin/pg_isready`, and `postgresql-client-18` ships
`/usr/lib/postgresql/18/bin/pg_isready`. It asks a server whether it is accepting
connections; exit codes: `0` accepting, `1` rejecting, `2` no response,
`3` unable to determine.
```bash
pg_isready -h 127.0.0.1 -p 5433 -U clinic -d clinic_test   # -> accepting connections, exit 0
```
Prefer it over spawning Python in done-gate scripts; a stdlib socket check is an
acceptable fallback. Do **not** use `ss` as a witness — it is unreliable for
listeners on this device.

## The readiness bound governs sleeping only
`ensure`'s `PG_READY_TIMEOUT_S` (60 default; anything above the cap is announced-clamped to 80 s = gate
warm 90 - 10 headroom, absurd magnitudes included) bounds the SLEEPING inside the readiness polls only.
Total wall time = bound + probe cost (each `python3` port probe measures ~0.8 s), so a bounded wait can
finish a couple of seconds past the bound; the 10 s headroom exists to absorb that probe cost. The bound
is not a hard wall-clock guarantee (TOOLS-GATE4F, CRITIC-TOOLS-GATE4R warn 4).

## Test discipline
Disposable scratch database only; reset schema per run (`TRUNCATE ... RESTART
IDENTITY`); test configuration must reject a production/Neon URL outright.
