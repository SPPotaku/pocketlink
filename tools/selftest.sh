#!/system/bin/sh
# PocketLink v2.2.10 on-device acceptance self-test.
MODDIR="$(dirname "$(dirname "$(realpath "$0")")")"
. "${MODDIR}/tools/common.sh"

load_ts_env
TS_BIN="$(find_ts_bin 2>/dev/null || echo '')"
TS_BACKEND=""
TS_IP_VAL=""
TS_RELAY=""
if [ -n "$TS_BIN" ]; then
    TS_JSON="$(timeout 3 "$TS_BIN" status --json 2>/dev/null || true)"
    if [ -n "$TS_JSON" ]; then
        pl="$(parse_ts_status_json "$TS_JSON" | head -n 1)"
        TS_BACKEND="$(printf '%s' "$pl" | cut -d'|' -f1)"
        TS_IP_VAL="$(printf '%s' "$pl" | cut -d'|' -f2)"
        TS_RELAY="$(printf '%s' "$pl" | cut -d'|' -f3)"
    fi
fi
[ -z "$TS_IP_VAL" ] && TS_IP_VAL="$(get_ts_ip)"

echo "=== PocketLink v2.2.10 Self-Test ==="
echo "Date: $(date '+%F %T')"
echo "SELinux: $(getenforce 2>/dev/null || echo unknown)"
echo "Android API: $(getprop ro.build.version.sdk 2>/dev/null)"
echo "Termux SSH binary: $([ -x "$SSHD" ] && echo OK || echo MISSING)"
echo "authorized_keys: $([ -s "${HOME_DIR}/.ssh/authorized_keys" ] && echo OK || echo MISSING)"
echo "Port 8022 listening: $(is_port_8022_listening && echo OK || echo FAIL)"
echo "SSH-2.0 banner: $(check_ssh_banner && echo OK || echo FAIL)"
echo "sshd_guard running: $(is_pid_running "${STATE_DIR}/sshd_guard.pid" "sshd_guard.sh" >/dev/null 2>&1 && echo OK || echo FAIL)"
echo "net_watcher running: $(is_pid_running "${STATE_DIR}/net_watcher.pid" "net_watcher.sh" >/dev/null 2>&1 && echo OK || echo FAIL)"
echo "Tailscale module: $([ -d /data/adb/modules/magisk-tailscaled ] && echo OK || echo MISSING)"
echo "Tailscale bin: ${TS_BIN:-MISSING}"
echo "Tailscale BackendState: ${TS_BACKEND:-UNKNOWN}"
echo "Tailscale IP: ${TS_IP_VAL:-NONE} (relay=${TS_RELAY:-direct})"
echo "Physical IP: $(get_real_ip || echo NONE) ($(get_real_iface || echo none))"
echo "droid-mcp APK: $(pm path "$MCP_PKG" >/dev/null 2>&1 && echo OK || echo MISSING)"
echo "Port 8080 listening (MCP): $( (ss -lnt 2>/dev/null || netstat -lnt 2>/dev/null) | grep -qE ':8080[[:space:]]' && echo OK || echo FAIL )"
echo "droid-mcp Accessibility: $(is_a11y_enabled && echo ENABLED || echo DISABLED)"
echo "droid-mcp Doze whitelist: $(dumpsys deviceidle whitelist 2>/dev/null | grep -qF "$MCP_PKG" && echo YES || echo NO)"
echo "droid-mcp Overlay appop: $(appops get "$MCP_PKG" SYSTEM_ALERT_WINDOW 2>/dev/null | grep -qi allow && echo YES || echo NO)"
echo "State dir perms: $(stat -c '%a' "$STATE_DIR" 2>/dev/null || echo unknown)"
echo "oom_score_adj (tailscaled): $(for p in $(pidof tailscaled 2>/dev/null); do cat /proc/$p/oom_score_adj 2>/dev/null; done)"
