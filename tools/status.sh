#!/system/bin/sh
# PocketLink v2.2.12 quick status probe (single tailscale status --json call)
MODDIR="$(dirname "$(dirname "$(realpath "$0")")")"
. "${MODDIR}/tools/common.sh"

echo "VERSION=v2.2.12"
echo "SELINUX=$(getenforce 2>/dev/null || echo unknown)"
echo "SDK=$(getprop ro.build.version.sdk 2>/dev/null || echo 0)"
echo "BAT=$(dumpsys battery 2>/dev/null | awk '/level:/{print $2; exit}')"
echo "TERMUX_INSTALLED=$(pm path com.termux >/dev/null 2>&1 && echo 1 || echo 0)"
echo "UID=$(stat -c %u "$HOME_DIR" 2>/dev/null || echo '')"
echo "SSHD_BIN=$([ -x "$SSHD" ] && echo 1 || echo 0)"
echo "SSH_LISTEN=$(is_port_8022_listening && echo 1 || echo 0)"
echo "SSH_BANNER=$(check_ssh_banner && echo 1 || echo 0)"
echo "AUTH_KEYS=$([ -s "${HOME_DIR}/.ssh/authorized_keys" ] && echo 1 || echo 0)"
if [ -f "${PREFIX}/etc/ssh/sshd_config" ]; then
    echo "SSH_PW_AUTH=$(grep -iE '^[[:space:]]*PasswordAuthentication[[:space:]]+no' "${PREFIX}/etc/ssh/sshd_config" >/dev/null 2>&1 && echo no || echo yes_or_default)"
    echo "SSH_LISTEN_ADDR=$(awk 'tolower($1)=="listenaddress"{print $2; exit}' "${PREFIX}/etc/ssh/sshd_config" 2>/dev/null)"
else
    echo "SSH_PW_AUTH=unknown"
    echo "SSH_LISTEN_ADDR="
fi
echo "GUARD_OK=$(is_pid_running "${STATE_DIR}/sshd_guard.pid" "sshd_guard.sh" >/dev/null 2>&1 && echo 1 || echo 0)"
echo "NW_OK=$(is_pid_running "${STATE_DIR}/net_watcher.pid" "net_watcher.sh" >/dev/null 2>&1 && echo 1 || echo 0)"
echo "TERMUX_KA=$([ -f "${STATE_DIR}/keepalive_termux" ] && echo 1 || echo 0)"
echo "MCP_KA=$([ -f "${STATE_DIR}/keepalive_mcp" ] && echo 1 || echo 0)"
echo "MCP_OVERLAY=$(appops get "$MCP_PKG" SYSTEM_ALERT_WINDOW 2>/dev/null | grep -qi allow && echo 1 || echo 0)"
echo "MCP_DOZE=$(dumpsys deviceidle whitelist 2>/dev/null | grep -qF "$MCP_PKG" && echo 1 || echo 0)"
echo "SRC_IP=$(get_real_ip)"
echo "SRC_IFACE=$(get_real_iface)"
echo "TUN0=$(ip -4 addr show tun0 >/dev/null 2>&1 && echo 1 || echo 0)"
echo "TS_MOD=$([ -d /data/adb/modules/magisk-tailscaled ] && echo 1 || echo 0)"

load_ts_env
TS_BIN="$(find_ts_bin 2>/dev/null || echo '')"
TS_JSON=""
TS_BACKEND=""
TS_IP_JSON=""
TS_RELAY=""
TS_SUMMARY=""
if [ -n "$TS_BIN" ]; then
    TS_ERR=""
    TS_JSON="$(timeout 4 "$TS_BIN" status --json 2>/dev/null || true)"
    if [ -z "$TS_JSON" ]; then
        TS_ERR="$(timeout 3 "$TS_BIN" status --json 2>&1 | tr '\n' ' ' | cut -c1-140 || true)"
    fi
    if [ -n "$TS_JSON" ]; then
        parsed_all="$(parse_ts_status_json "$TS_JSON")"
        parsed_line="$(printf '%s\n' "$parsed_all" | head -n 1)"
        TS_BACKEND="$(printf '%s' "$parsed_line" | cut -d'|' -f1)"
        TS_IP_JSON="$(printf '%s' "$parsed_line" | cut -d'|' -f2)"
        TS_RELAY="$(printf '%s' "$parsed_line" | cut -d'|' -f3)"
        TS_SUMMARY="$(printf '%s\n' "$parsed_all" | sed '1s/^[^|]*|[^|]*|[^|]*|//')"
    fi
fi
echo "TS_BIN=${TS_BIN}"
echo "TS_BACKEND=${TS_BACKEND}"
echo "TS_RELAY=${TS_RELAY}"
echo "TS_IP=${TS_IP_JSON:-$(get_ts_ip)}"
echo "MCP_INSTALLED=$(pm path "$MCP_PKG" >/dev/null 2>&1 && echo 1 || echo 0)"
echo "MCP_A11Y=$(is_a11y_enabled && echo 1 || echo 0)"
echo "MCP_LISTEN=$( (ss -lnt 2>/dev/null || netstat -lnt 2>/dev/null) | grep -qE ':8080[[:space:]]' && echo 1 || echo 0 )"
echo "TS_STATUS_FILE=$(cat "${STATE_DIR}/ts_install_status" 2>/dev/null || echo unknown)"
echo "TERMUX_STATUS_FILE=$(cat "${STATE_DIR}/termux_install_status" 2>/dev/null || echo unknown)"
echo "MCP_STATUS_FILE=$(cat "${STATE_DIR}/mcp_install_status" 2>/dev/null || echo unknown)"
echo "VS_LISTEN=$( (ss -lnt 2>/dev/null || netstat -lnt 2>/dev/null) | grep -qE ':18765[[:space:]]' && echo 1 || echo 0 )"
echo "---TS---"
if [ -n "$TS_SUMMARY" ]; then
    printf '%s\n' "$TS_SUMMARY"
elif [ -n "$TS_BACKEND" ]; then
    echo "BackendState=${TS_BACKEND} IP=${TS_IP_JSON:-none} Relay=${TS_RELAY:-direct}"
elif [ -n "$TS_ERR" ]; then
    echo "TS_ERR: ${TS_ERR}"
fi
echo "---LOG---"
tail -n 10 "${STATE_DIR}/net_watcher.log" 2>/dev/null || true
tail -n 5 "${STATE_DIR}/sshd_guard.log" 2>/dev/null || true
