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
- shim: `/workspace/.tools/sysvshm/shim.c` → `shim.so` (gcc `-shared -fPIC -O2`)
- crash-recovery helper: `/workspace/.tools/sysvshm/pg-shm-reap.c` → `pg-shm-reap` (the `shmctl(IPC_RMID)`
  replacement for `ipcrm`, which cannot work here because the kernel shm syscalls are ENOSYS; built by
  `pg-local.sh`'s `build_reap_helper` on demand)
- cluster data: `/workspace/.local/pgdata`
- control script: `/workspace/multiagent/tools/pg-local.sh`

## Crash recovery (PG-LOCAL-RECOVER)
`ensure` runs an idempotent pre-flight before its wait/provision flow. If the previous postmaster was
unclean-killed, it removes the stale `postmaster.pid` (only when the recorded pid is dead AND no live
`postgres -D $PGDATA` exists) and frees the orphaned SysV segment(s) of **$PGDATA's own keys only** — the key
recorded on line 7 of the pidfile (PG18 records `"<key> <dsm-id>"` there) and the deterministically computed
IPCKey of the data-dir path (needed when the pidfile itself is gone). Freeing goes through the shim
(`LD_PRELOAD`), since `ipcrm` is unimplemented here. A segment owned by a live process (the shim's natt is
never decremented when an attacher dies, so natt alone is not evidence) is HELD, never removed; if the orphan
cannot be freed, `ensure` names the exact manual command. After a SIGKILLed postmaster this was verified
end-to-end: one `ensure` cleared the pidfile, reaped the orphan, restarted, reached accepting, and provisioned
`clinic`/`clinic_test` with no manual step. A leaked main-block segment of a key Postgres does not reuse does
not block startup and is deliberately left alone (the reaper is strictly $PGDATA-keyed).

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
