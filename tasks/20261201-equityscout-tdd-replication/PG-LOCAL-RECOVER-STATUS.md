# PG-LOCAL-RECOVER (backlog 3) — status (incremental)

Run id: 20261201-equityscout-tdd-replication. HEAD verified before editing: `1fd878b`
(`docs(runs): TOOLS-GATE4F critic PASS(warns) ...`). No commit, no push in this unit.

## Step 0 — diagnosis read from disk (done 2026-12-02 02:47)

Files read: `CRITIC-TOOLS-GATE4F.md`, `TOOLS-GATE4R-STATUS.md:359` (the prior session's note that the cluster was
"unrecoverable this session: orphaned SysV shm, repeated signal-9"), `knowledge/local-postgres.md`,
`/workspace/.tools/sysvshm/shim.c`, `tools/pg-local.sh`, `tools/check.sh` warm stage.
`/workspace/.local/pgdata` and `pg.log` no longer exist (the earlier crash loop destroyed the cluster dir), so the
symptoms are taken from the critic/session notes: stale `postmaster.pid`, "orphaned SysV shared-memory block key
859730 ID 26 is still in use", `ipcrm` unimplemented.

Mechanism verified on this host (probe compiled with gcc, run with and without the shim):

| syscall | no LD_PRELOAD | with `LD_PRELOAD=$ROOT/shim.so` |
|---|---|---|
| `shmget` | `-1 errno 38 ENOSYS` | `24` — a **stale segment left by a previous crashed postmaster**, `errno 17 EEXIST` |
| `semget` | `-1 errno 38 ENOSYS` | `1` ok |
| `shmctl(IPC_STAT)` | `-1 errno 38 ENOSYS` | `0`, `nattch 0` |
| `shmctl(IPC_RMID)` | `-1 errno 38 ENOSYS` | `0` — removed `seg.24`, and the probe's own id-1 segment |

Conclusions that drive the fix:
1. The real kernel SysV IPC is ENOSYS here, which is exactly why `ipcrm` does not work: `ipcrm` only calls
   `shmctl`, and unpatched `shmctl` fails. `ipcs -m` (a proc reader, not a syscall) prints the *kernel* table,
   which is always empty — the orphaned blocks live in the **shim's virtual table** (`/tmp/sysvshm/.meta` +
   `seg.<id>` files). So the orphan must be freed **through the shim**, i.e. `shmctl(IPC_RMID)` under
   `LD_PRELOAD=$ROOT/shim.so`. `python3 -ctypes shmget` returns -1 unpatched, so ctypes adds nothing the gcc
   helper does not already do.
2. An orphan is dangerous in two ways: (a) the stale `postmaster.pid` makes a fresh postmaster refuse to start;
   (b) `shmget` for PGDATA's key returns the **stale segment** (`/tmp/sysvshm/seg.<id>`, still carrying the
   dead postmaster's shared state), and `shmat` maps `MAP_FIXED_NOREPLACE` at the previous address — a
   "is still in use" / corrupted-shared-memory startup failure. `ensure` must reap that segment first.
3. The shim has no key lookup API (`shmget` creates, `shmctl`/`shmat` need an id), but its meta table is a
   plain flock-protected file written by the harness's own `shim.c`. A tiny gcc helper can mirror that layout to
   find `$PGDATA`'s key, read `natt` under the lock, and call `shmctl(IPC_RMID)` (through the shim) for
   `natt == 0` only.
4. PGDATA's SysV key is Postgres's `IPCKey` hash of the data-directory path; `pg_ctl start` computes it on the
   fly (`PGSharedMemoryPrepare`), so after a crash that wiped `postmaster.pid` the key is not recorded anywhere.
   `ensure` therefore reaps the key recorded in the stale pid file **and** the deterministically computed one —
   both are `$PGDATA`'s own keys; nothing else in the meta table is touched.
5. `ipcrm`-free mechanism chosen: **gcc helper** (`shmctl(IPC_RMID)` via the shim). Chosen over python3 ctypes
   because ctypes needs the same `LD_PRELOAD` anyway, needs the meta table read to find the id, and its ctypes
   `shmctl` vararg (`union semun` / buf pointer) adds surface for no gain. The script already compiles a shim
   with gcc, so no new dependency.

## Plan (unit scope)

- Group A: `ensure` pre-flight `cleanup_stale` in `tools/pg-local.sh` + the gcc reap helper built next to the
  shim. Idempotent, `$PGDATA`-scoped, never acts while a live postmaster serves `$PGDATA`.
- Group B (critic warn, optional): NAMED rejection of leading-zero octal knob values in `ready_budget`.
- Verification on the real 5433 cluster: `ensure` UP → `kill -9` postmaster → `ensure` auto-recovers (stale pid
  + orphan segment gone, role/db provisioned, no manual step) → `tools/check.sh` end-to-end. 5433 left UP and
  provisioned.

## Steps done

- [x] Step 0: diagnosis + mechanism probe (above).

## Step 1 — reap helper built and unit-verified (gcc, via the shim)

`tools/pg-shm-reap.c` (embedded heredoc in `build_reap_helper`, durable copy at
`/workspace/.tools/sysvshm/pg-shm-reap.c` + binary `pg-shm-reap`). Unit results:
- live-attached segment, process named `postgres`: `HELD key=... natt=1 live-owner=1` rc 11 (never removed) ✔
- foreign key absent from the table: `NOTFOUND` rc 12 ✔
- run WITHOUT `LD_PRELOAD`: `RMIDFAIL ... errno=38 ENOSYS` + printed MANUAL STEP ✔ (proves why ipcrm fails)
- orphan `natt=0` of a non-$PGDATA key touched ONLY when explicitly named ✔

Key empirical facts captured while building it:
1. The shim's `natt` is NEVER decremented when an attaching process dies (no exit hook) — a SIGKILLed
   postmaster's own attach survives as a stale count; the shim's `pids.<id>` files exist for semaphores only.
2. `/proc/<pid>/maps` under proot does NOT expose the shim's segment mappings → a maps-based live-owner
   witness is impossible; the helper's live-owner witness is `pids.<id>` liveness + a postgres-family
   `/proc/<pid>/comm` scan, and unreadable `/proc` means HELD (absence of a witness is never orphanhood).
3. proot exposes `/proc/<pid>/cmdline` inconsistently (NUL-separated via `cat`, newline-joined via `tr`), and
   `pgrep`/comm are reliable → bash witnesses use `comm` (postgres|postmaster) + a normalised `-D $PGDATA`
   cmdline check, never a raw full-argv string match.
4. `kill -0` semantics: bash reports dead PIDs with **"No such process"** (capital N) and rc 1; case patterns
   must be `*No\ such\ process*` with the `/proc/<pid>` absence double-witness. A quoted bracket class
   (`"[Nn]o..."`) is literal text in a case pattern — does NOT match; an UNQUOTED bracket class with spaces
   is a syntax error. Fixed during testing.
5. PG18 `postmaster.pid` line 7 records `"<ipc-key> <dsm-segment-id>"` and the file carries a trailing `ready`
   marker → parse the FIRST token of line 7. Recorded key here: 3123211. The computed IPCKey(djb2 of PGDATA)
   for `/workspace/.local/pgdata` is 36548486 — it does NOT equal either line-7 key nor the live main-block
   key; `pg_ctl start`'s fingerprint allocation uses 3123211, and the postmaster's main block got a different
   key (329363034 pre-crash). Consequence proven end-to-end: reaping the pidfile-recorded key + the computed
   key is sufficient to recover — a fresh postmaster does not collide with the dead main-block orphan
   (it starts clean; the orphan leaks but never blocks). The reaper therefore stays strictly $PGDATA-keyed
   (recorded + computed); it never touches foreign keys.

## Step 2 — real-cluster crash → auto-recover on 5433

Sequence on the live scratch cluster (fresh initdb + persistent `run` task, postgres 18.7, pid 31018, UP):
1. `ensure` while LIVE → `PG NOTE: a live postmaster ... no stale-state cleanup attempted`-equivalent fast
   path, `PG UP`, provisioning verified (`SELECT current_user, current_database()` → clinic_test).
2. The postmaster was unclean-killed (exit 137 from a concurrent resource-heavy job — exactly the SIGKILL
   class this unit recovers from). Aftermath on disk: stale `postmaster.pid` (pid 31018, key line `3123211 41`),
   orphaned segments in the shim table, PG DOWN.
3. `timeout 90 bash tools/pg-local.sh ensure` (no manual step) printed:
   - `PG NOTE: orphaned SysV segment freed - key recorded in stale ...pid: REAPED key=3123211 id=41 natt=0 size=56`
   - `PG NOTE: orphaned SysV segment freed - computed key ...: REAPED key=36548486 id=44 natt=0 size=1`
   - `PG NOTE: removed stale postmaster.pid (pid 31018 is dead, no live postmaster serves ...)`
   - `PG UP 127.0.0.1:5433`, rc 0.
4. Fresh start then allocates new segments (fingerprint key 3123211 reused via new id 45; new main-block id 47
   natt=5). Recovery needed NO manual ipcrm and NO human intervention. ✔ (One caveat: the transient detached
   postmaster ensure itself starts does not survive the tool-call boundary — documented harness behaviour —
   so the final "leave 5433 UP" state is held by the persistent `run` background task, per knowledge/local-postgres.md.)

## Step 3 — optional octal-knob guard (CRITIC-TOOLS-GATE4F finding 3)

`is_decimal_whole` rejects leading-zero values before any evaluation, as NAMED failures:
- `PG_READY_TIMEOUT_S=010 ensure` -> `PG FAILED: ... has a leading zero: bash would read it as octal (010 is 8). Write decimal whole numbers.`
- `PG_READY_HEADROOM_S=090 ensure` -> named failure (090 is 72, 08/09 is an error) ✔
- single `0` remains valid (`PG_READY_TIMEOUT_S=0 status` -> PG UP) ✔
`ready_budget` guards all three whole knobs plus the whole part of `PG_READY_POLL_S`.

## Step 4 — tools/check.sh end-to-end (5433 UP at the time of the run)

`bash tools/check.sh` -> **exit 0, DONE**, twice. Warm stage first attempt:
`attempt 1/4: ... ensure` -> `PG NOTE: a live postmaster (pid 16357) serves ... - no stale-state cleanup
attempted` -> `PG UP 127.0.0.1:5433` -> `confirmed UP via pg-local.sh status`. All stages green: bash -n 8/8,
fixture inventory, no foreign names, warm scratch, all four fixtures, no scratch left behind. The stage that
was "FAIL (unverified)" in CRITIC-TOOLS-GATE4F (cluster-dependent) is now green end-to-end.

## Final on-disk state

- `tools/pg-local.sh`: +420/-2 lines, uncommitted (this unit does not commit/push). `bash -n` clean on all 8
  shell files. `git diff --stat`: `1 file changed, 420 insertions(+), 2 deletions(-)`.
- New durable helper (outside the repo, next to shim.c): `/workspace/.tools/sysvshm/pg-shm-reap.c` +
  compiled `pg-shm-reap` (the script recreates and compiles both idempotently if the tree is wiped).
- 5433: **UP and provisioned** (persistent `run` background task; role `clinic`, db `clinic_test`,
  `SELECT ... AS ok` -> 'still provisioned'). Backup of the pre-unit shim table kept at
  `/workspace/.local/backup-sysvshm-20261202/` (untouched foreign orphans seg.5/seg.7 preserved).
- Unit scope honored: no commit, no push, subcommands status|init|ensure|run|stop|dsn|sql all intact
  (ensure exercised, status/run/stop/ssql paths used during verification).

## Gate self-cert (gates 1-15)

1. No new package/port/image: N/A-new — helper is compiled with the gcc already required for shim.so; no
   dependency added; port 5433 unchanged.
2. Stdlib-first / dependency policy: PASS — bash + one small C helper using only libc; python3 only used for
   diagnostics, not in the shipped path.
3. No secrets/PII: PASS — no credentials touched.
4. Data/API surface: PASS (justified) — touches only $PGDATA's own pidfile and $PGDATA's own SysV keys
   (recorded + computed); refuses (named) on foreign pidfiles, HELDs live-owned segments, and never removes
   anything on witness failure.
5. Syntax/build: PASS — `bash -n` 8/8 clean; helper compiles with `-Wall` warning-free.
6. No UI/app-code impact: N/A — harness tooling only.
7. Config/auth: N/A — no auth surface; knobs validated stricter than before (octal now named-rejected).
8. Zero-day audit before suppression: PASS — no suppression added; every failure path is NAMED (PG FAILED:
   with the exact manual step). During testing three real defects were found and fixed, not papered over:
   lowercase case-pattern vs bash's "No such process", quoted bracket class being literal in case patterns,
   PG18 pid line-7 two-token key layout.
9. Network witness: PASS — readiness witness unchanged (`pg_isready` accepting); no `ss`; no new endpoint.
10. Async/blocking: justified — cleanup is a handful of bounded /proc reads and one gcc-compiled helper call;
    no new unbounded wait; ensure's readiness bound untouched.
11. Caching: N/A.
12. Idempotency: PASS — cleanup runs on every ensure; live postmaster -> explicit no-op note; no-pidfile ->
    computed-key reap attempt only; repeated ensures proven (fast path + "no stale-state cleanup attempted").
13. Unicode/strings: N/A — fixed ASCII messages.
14. Versioning: justified — harness script; behavior change documented in this file and in
    knowledge/local-postgres.md; ensure's output gains three named PG NOTE lines, consumers unchanged
    (check.sh matches on "PG UP").
15. TS compiler: N/A — nearest real check `bash -n` over all 8 shell files, exit 0.

## Builder closing paragraph

TOOLS-GATE4R warn 3 (cluster unrecoverable: orphaned SysV shm) and CRITIC-TOOLS-GATE4F finding 3 (octal knobs)
are closed, and the cluster-dependent stages that CRITIC-TOOLS-GATE4F marked FAIL(unverified) are now green on
the real 5433. `ensure` gained an idempotent pre-flight: it proves orphanhood from /proc witnesses (dead pid +
no live `postgres -D $PGDATA`), frees ONLY $PGDATA's own orphaned SysV segments (recorded pid-file key + the
deterministically computed IPCKey) through the harness shim via a 150-line gcc helper implementing
`shmctl(IPC_RMID)` — the syscall `ipcrm` needs and proot denies — and refuses, with a named message and the
exact manual step, whenever ownership cannot be disproven. Verified on the real cluster: after an unclean
SIGKILL of the postmaster, one `ensure` cleared the stale pidfile, reaped the orphan segments, restarted,
waited to accepting, and provisioned role `clinic` / db `clinic_test` with zero manual intervention;
`tools/check.sh` then ran end-to-end exit 0, twice. 5433 left UP and provisioned. Nothing committed, nothing pushed.
