#!/bin/bash
# LSB container entrypoint (debug-friendly version)
# - Waits for the database
# - Starts each LSB process in its own restart loop, so a crash in one
#   does not kill the others. This makes it possible to see what each
#   one ACTUALLY hits in isolation.

set -uo pipefail

cd /srv/lsb

# ---- Wait for MariaDB ------------------------------------------------------
echo "[init] waiting for database at ${DB_HOST}:${DB_PORT}..."
for i in $(seq 1 60); do
    if nc -z "${DB_HOST}" "${DB_PORT}"; then
        echo "[init] database reachable"
        break
    fi
    sleep 2
done

# ---- Independent restart loops per process ---------------------------------
# Each binary gets its own subshell that restarts it on exit with backoff.
# We track PIDs of the LOOPS, not the binaries, so we can clean up on TERM.
declare -A LOOP_PIDS=()

run_loop() {
    local name="$1"
    local logfile="log/${name#xi_}.log"
    while true; do
        echo "[loop:$name] starting (log: $logfile)"
        # Capture stderr to a sibling .stderr file so heap-corruption / glibc
        # diagnostics aren't lost — the binaries' --log option only writes
        # their internal logger output, not stderr.
        "./${name}" --log "${logfile}" 2>>"log/${name#xi_}.stderr"
        local rc=$?
        echo "[loop:$name] exited with code $rc — restarting in 5s"
        sleep 5
    done
}

# xi_world is the ZMQ hub — start it first, give it 3s to bind, then others.
run_loop xi_world &
LOOP_PIDS[world]=$!
sleep 3

run_loop xi_connect &
LOOP_PIDS[connect]=$!

run_loop xi_search &
LOOP_PIDS[search]=$!

run_loop xi_map &
LOOP_PIDS[map]=$!

echo "[init] all processes launched in restart loops"
echo "[init] tail log/<name>.log and log/<name>.stderr for diagnostics"

# ---- Clean shutdown on TERM/INT --------------------------------------------
shutdown() {
    echo "[lsb] shutdown signal received — killing loops and children"
    for k in "${!LOOP_PIDS[@]}"; do
        kill -- -"${LOOP_PIDS[$k]}" 2>/dev/null || kill "${LOOP_PIDS[$k]}" 2>/dev/null || true
    done
    pkill -f '^\./xi_' 2>/dev/null || true
    wait
    exit 0
}
trap shutdown TERM INT

wait
