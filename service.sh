#!/system/bin/sh
# PocketLink v2.2.11 boot service (gentle on HyperOS / SystemUI).

MODDIR="${0%/*}"
. "${MODDIR}/tools/common.sh"

LOG="${STATE_DIR}/bridge.log"
ensure_state_dir

# Bounded boot-completed wait (max 120s instead of infinite loop)
waited=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$waited" -lt 120 ]; do
    sleep 2
    waited=$((waited + 2))
done
# Settle window so SystemUI finishes initializing before launching daemons
sleep 20

# Apply Termux Doze whitelist ONLY if user enabled it
if ( [ -f "${STATE_DIR}/keepalive_termux" ] || [ -f "${STATE_DIR}/keepalive_mcp" ] ) && [ -x "${MODDIR}/tools/keepalive.sh" ]; then
    sh "${MODDIR}/tools/keepalive.sh" apply >/dev/null 2>&1
    pl_log "$LOG" "termux keepalive applied"
fi

launch_bg() {
    local script="$1"
    if command -v setsid >/dev/null 2>&1; then
        setsid sh "$script" </dev/null >/dev/null 2>&1 &
    else
        sh "$script" </dev/null >/dev/null 2>&1 &
    fi
}

if [ -x "${MODDIR}/tools/sshd_guard.sh" ]; then
    launch_bg "${MODDIR}/tools/sshd_guard.sh"
    pl_log "$LOG" "sshd_guard launched"
fi

if [ -x "${MODDIR}/tools/net_watcher.sh" ]; then
    launch_bg "${MODDIR}/tools/net_watcher.sh"
    pl_log "$LOG" "net_watcher launched"
fi
