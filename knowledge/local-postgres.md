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
- shim: `/workspace/.tools/sysvshm/shim.c` → `shim.so` (gcc `-shared -fPIC -O2`). The canonical copy of
  `shim.c` is the heredoc inside `pg-local.sh`'s `build_shim` (SHIM-F1): the durable file is regenerated from it
  when the script is newer or the file is missing, and `shim.so` is recompiled whenever it lags either.
- crash-recovery helper: `/workspace/.tools/sysvshm/pg-shm-reap.c` → `pg-shm-reap` (the `shmctl(IPC_RMID)`
  replacement for `ipcrm`, which cannot work here because the kernel shm syscalls are ENOSYS; built by
  `pg-local.sh`'s `build_reap_helper` on demand)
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
never decrements it when an attacher dies, and `shmdt()` decrements an arbitrary entry, so a live cluster's own
recorded key normally sits at `natt=0`. Unproven means HELD: nothing is removed. After a SIGKILLed postmaster
this was verified end-to-end: one `ensure` reaped the orphan by its recorded key+id, cleared the pidfile,
restarted, reached accepting, and provisioned `clinic`/`clinic_test` with no manual step. A leaked main-block
segment of a key Postgres does not reuse does not block startup and is deliberately left alone (the reaper is
strictly key-scoped, and its live-owner scan is scoped to this data dir).

Manual paths, all three safe against a live cluster: `pg-local.sh shm-list` (read-only dump of the shim's segment
table, including a `dup-ids=` count), `pg-local.sh reap-shm <key> [segment-id]`, which applies the same proof and
answers HELD (or `AMBIG` when an id is claimed by more than one entry) instead of
removing anything.

## Using it
```bash
bash /workspace/multiagent/tools/pg-local.sh status   # PG UP (pg_isready: accepting) / PG STARTING (listens, not accepting) / PG DOWN
bash /workspace/multiagent/tools/pg-local.sh ensure   # init if needed + start if down + wait until ACCEPTING + create role/db
                                                      # a failed provision is a named failure, never "PG UP"
bash /workspace/multiagent/tools/pg-local.sh run      # postmaster in foreground (use as a persistent background task)
bash /workspace/multiagent/tools/pg-local.sh stop     # stop when the unit is finished
bash /workspace/multiagent/tools/pg-local.sh dsn      # postgres://clinic@127.0.0.1:5433/clinic_test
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
