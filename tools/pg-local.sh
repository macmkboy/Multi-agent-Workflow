#!/usr/bin/env bash
# Canonical local PostgreSQL for this harness: Postgres 18.7 running inside the
# proot workspace via a file-backed SysV IPC shim (this container returns ENOSYS
# for shmget/semget and cannot create /dev/shm). Durable locations only - never
# /tmp, which gets wiped between sessions.
#
#   status  : is it up?
#   init    : build shim + initdb cluster (idempotent)
#   ensure  : init if needed, start if down, create scratch role/db  <- keepalive entry point
#   run     : run the postmaster in the foreground (use with a persistent background task)
#   stop    : stop the cluster
#   dsn     : print the standard scratch DSN
#   sql     : run SQL against the scratch database
#
# Standard scratch DSN: postgres://clinic@127.0.0.1:5433/clinic_test  (trust auth)
# Port 5432 belongs to the phone's Termux Postgres; test suites use 5433.

set -uo pipefail
ROOT=/workspace/.tools/sysvshm
PGDATA=/workspace/.local/pgdata
PGBIN=/usr/lib/postgresql/18/bin
PGPORT=5433
export LD_PRELOAD="$ROOT/shim.so"

port_alive() {
  python3 -c "import socket,sys
try:
    socket.create_connection(('127.0.0.1',$PGPORT),3).close()
except OSError:
    sys.exit(1)" 2>/dev/null
}

build_shim() {
  [ -f "$ROOT/shim.so" ] || gcc -shared -fPIC -O2 -o "$ROOT/shim.so" "$ROOT/shim.c"
}

init_cluster() {
  [ -f "$PGDATA/PG_VERSION" ] && return 0
  id pgtest >/dev/null 2>&1 || useradd -m -s /bin/bash pgtest
  mkdir -p "$PGDATA" && chown -R pgtest:pgtest "$PGDATA" && chmod 700 "$PGDATA"
  runuser -u pgtest -- "$PGBIN/initdb" -D "$PGDATA" -U pgtest --auth=trust --no-locale >/dev/null
}

ensure_db() {
  runuser -u pgtest -- "$PGBIN/psql" -h 127.0.0.1 -p "$PGPORT" -d postgres -tAc \
    "SELECT 1 FROM pg_roles WHERE rolname='clinic'" | grep -q 1 || \
    runuser -u pgtest -- "$PGBIN/psql" -h 127.0.0.1 -p "$PGPORT" -d postgres -c "CREATE ROLE clinic LOGIN;" >/dev/null
  runuser -u pgtest -- "$PGBIN/psql" -h 127.0.0.1 -p "$PGPORT" -d postgres -tAc \
    "SELECT 1 FROM pg_database WHERE datname='clinic_test'" | grep -q 1 || \
    runuser -u pgtest -- "$PGBIN/psql" -h 127.0.0.1 -p "$PGPORT" -d postgres -c "CREATE DATABASE clinic_test OWNER clinic;" >/dev/null
}

start_detached() {
  nohup setsid runuser -u pgtest -- "$PGBIN/postgres" -D "$PGDATA" -p "$PGPORT" \
    -c listen_addresses=127.0.0.1 -c dynamic_shared_memory_type=sysv \
    -c max_wal_senders=0 -c max_parallel_workers=0 -c shared_buffers=32MB \
    >> "$PGDATA/pg.log" 2>&1 &
  sleep 4
}

case "${1:-status}" in
  status)
    if port_alive; then echo "PG UP 127.0.0.1:$PGPORT"; else echo "PG DOWN 127.0.0.1:$PGPORT"; fi ;;
  init)
    build_shim && init_cluster && echo "INIT OK ($PGDATA)" ;;
  ensure)
    build_shim && init_cluster
    port_alive || start_detached
    if port_alive; then ensure_db; echo "PG UP 127.0.0.1:$PGPORT"; else echo "PG FAILED"; exit 1; fi ;;
  run)
    build_shim && init_cluster
    exec runuser -u pgtest -- "$PGBIN/postgres" -D "$PGDATA" -p "$PGPORT" \
      -c listen_addresses=127.0.0.1 -c dynamic_shared_memory_type=sysv \
      -c max_wal_senders=0 -c max_parallel_workers=0 -c shared_buffers=32MB ;;
  stop)
    runuser -u pgtest -- "$PGBIN/pg_ctl" -D "$PGDATA" stop -m fast ;;
  dsn)
    echo "postgres://clinic@127.0.0.1:$PGPORT/clinic_test" ;;
  sql)
    shift; runuser -u pgtest -- "$PGBIN/psql" -h 127.0.0.1 -p "$PGPORT" -d clinic_test -c "$*" ;;
  *)
    echo "usage: pg-local.sh {status|init|ensure|run|stop|dsn|sql}" ; exit 2 ;;
esac
