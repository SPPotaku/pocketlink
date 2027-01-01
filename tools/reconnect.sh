#!/system/bin/sh
# PocketLink v2.2.11 full non-blocking reconnect helper with lock & post-reconnect verification.

MODDIR="$(dirname "$(dirname "$(realpath "$0")")")"
. "${MODDIR}/tools/common.sh"

LOG="${STATE_DIR}/bridge.log"
LOCK="${STATE_DIR}/reconnect.lock"
STATUS_FILE="${STATE_DIR}/reconnect.status"
ensure_state_dir

if ! mkdir "$LOCK" 2>/dev/null; then
    # Clear stale lock older than 60s so a crashed run never blocks reconnect forever
    now_s="$(date +%s 2>/dev/null || echo 0)"
    lk_s="$(stat -c %Y "$LOCK" 2>/dev/null || echo 0)"
    if [ "$now_s" -gt 0 ] && [ "$lk_s" -gt 0 ] && [ $((now_s - lk_s)) -gt 60 ]; then
        rmdir "$LOCK" 2>/dev/null || true
        mkdir "$LOCK" 2>/dev/null || { echo "RECONNECT_ALREADY_RUNNING"; exit 0; }
    else
        echo "RECONNECT_ALREADY_RUNNING"
        exit 0
    fi
fi
trap 'rmdir "$LOCK" 2>/dev/null || true' EXIT INT TERM

echo "running" > "$STATUS_FILE"
pl_log "$LOG" "reconnect.sh started (pid=$$)"

# 1) Stop stale/ghost net_watcher.sh gracefully (TERM -> 1s -> KILL)
for pdir in /proc/[0-9]*; do
    pid="${pdir#/proc/}"
    [ -r "$pdir/cmdline" ] || continue
    c="$(tr '\0' ' ' < "$pdir/cmdline" 2>/dev/null)"
    case "$c" in
        *pocketlink/tools/net_watcher.sh*) kill -TERM "$pid" 2>/dev/null || true ;;
    esac
done
sleep 2
for pdir in /proc/[0-9]*; do
    pid="${pdir#/proc/}"
    [ -r "$pdir/cmdline" ] || continue
    c="$(tr '\0' ' ' < "$pdir/cmdline" 2>/dev/null)"
    case "$c" in
        *pocketlink/tools/net_watcher.sh*) kill -9 "$pid" 2>/dev/null || true ;;
    esac
done
rm -f "${STATE_DIR}/net_watcher.pid"

# 2) Cleanly stop & start tailscaled (SIGTERM poll 5s -> SIGKILL fallback -> start)
load_ts_env
if command -v tailscaled.service >/dev/null 2>&1; then
    TPID="$(pidof tailscaled 2>/dev/null)"
    if [ -n "$TPID" ]; then
        kill -TERM $TPID 2>/dev/null
        i=0
        while [ "$i" -lt 5 ]; do
            sleep 1; i=$((i + 1))
            [ -z "$(pidof tailscaled 2>/dev/null)" ] && break
        done
        TPID="$(pidof tailscaled 2>/dev/null)"
        [ -n "$TPID" ] && kill -9 $TPID 2>/dev/null && sleep 1
    fi
    pl_log "$LOG" "reconnect step 2: calling tailscaled.service start"
    tailscaled.service start >> "$LOG" 2>&1
    pl_log "$LOG" "reconnect step 2 done (rc=$?)"
fi

# 3) Relaunch fresh net_watcher & ensure sshd_guard is running
if command -v setsid >/dev/null 2>&1; then
    setsid sh "${MODDIR}/tools/net_watcher.sh" </dev/null >/dev/null 2>&1 &
    setsid sh "${MODDIR}/tools/sshd_guard.sh" </dev/null >/dev/null 2>&1 &
else
    sh "${MODDIR}/tools/net_watcher.sh" </dev/null >/dev/null 2>&1 &
    sh "${MODDIR}/tools/sshd_guard.sh" </dev/null >/dev/null 2>&1 &
fi
pl_log "$LOG" "reconnect step 3: relaunching watchers & sshd"
sh "${MODDIR}/tools/sshd_guard.sh" once >> "$LOG" 2>&1

# 4) Verify Tailscale recovery (poll up to 20s)
TS_BIN="$(find_ts_bin 2>/dev/null || echo '')"
ok=0
j=0
while [ "$j" -lt 10 ]; do
    sleep 2
    j=$((j + 1))
    if [ -n "$TS_BIN" ] && timeout 3 "$TS_BIN" status --json 2>/dev/null | grep -qE '"BackendState"[[:space:]]*:[[:space:]]*"Running"'; then
        ok=1
        break
    fi
done

if [ "$ok" -eq 1 ]; then
    # Extra data-plane verification ping against preferred_peer or first online peer
    ping_target=""
    if [ -s "${STATE_DIR}/preferred_peer" ]; then
        ping_target="$(tr -d '[:space:]' < "${STATE_DIR}/preferred_peer")"
    elif [ -x "$PY" ] && [ -n "$TS_BIN" ]; then
        ping_target="$(timeout 3 "$TS_BIN" status --json 2>/dev/null | LD_LIBRARY_PATH="${PREFIX}/lib" "$PY" -c 'import json,sys; d=json.loads(sys.stdin.read()); ps=[p for p in (d.get("Peer") or {}).values() if p.get("Online")]; ips=[next((x for x in (p.get("TailscaleIPs") or []) if "." in x),"") for p in ps]; print(next((i for i in ips if i),""))' 2>/dev/null || true)"
    fi
    if [ -n "$ping_target" ] && [ -n "$TS_BIN" ]; then
        ping_ok=0
        pk=1
        while [ "$pk" -le 3 ]; do
            if timeout 7 "$TS_BIN" ping --c=2 --timeout=5s "$ping_target" 2>&1 | grep -qi "pong"; then
                ping_ok=1
                break
            fi
            [ "$pk" -lt 3 ] && sleep 4
            pk=$((pk + 1))
        done
        if [ "$ping_ok" -eq 1 ]; then
            echo "ok" > "$STATUS_FILE"
            pl_log "$LOG" "reconnect.sh verified OK (pong from ${ping_target}, try=${pk}/3)"
        else
            echo "ok_degraded" > "$STATUS_FILE"
            pl_log "$LOG" "reconnect.sh Running, data-plane ping to ${ping_target} did not pong after 3 tries"
        fi
    else
        echo "ok" > "$STATUS_FILE"
        pl_log "$LOG" "reconnect.sh verified OK (control plane Running, no online peer to ping)"
    fi
else
    echo "failed" > "$STATUS_FILE"
    pl_log "$LOG" "reconnect.sh finished but tailscaled not Running after 20s"
fi
