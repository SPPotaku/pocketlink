#!/system/bin/sh
# Shared helpers for PocketLink v2.2.12

STATE_DIR="/data/adb/pocketlink_state"
PREFIX="/data/data/com.termux/files/usr"
HOME_DIR="/data/data/com.termux/files/home"
SSHD="${PREFIX}/bin/sshd"
PY="${PREFIX}/bin/python3"
MCP_PKG="io.droidmcp.app"
MCP_A11Y="io.droidmcp.app/.service.McpAccessibilityService"

ensure_state_dir() {
    mkdir -p "$STATE_DIR"
    chmod 700 "$STATE_DIR"
}

# Atomic log append + rotation using mkdir lock (no mksh flock O_CLOEXEC bug)
pl_log() {
    local logfile="$1"
    local msg="$2"
    ensure_state_dir
    local lock="${logfile}.lock"
    local tries=0
    while ! mkdir "$lock" 2>/dev/null; do
        tries=$((tries + 1))
        [ "$tries" -ge 10 ] && break
        sleep 0.1 2>/dev/null || sleep 1
    done
    local ts
    ts="$(date '+%Y-%m-%d %H:%M:%S')"
    local up
    up="$(cut -d. -f1 /proc/uptime 2>/dev/null || echo ?)"
    echo "[$ts up=${up}s] $msg" >> "$logfile"
    chmod 600 "$logfile" 2>/dev/null || true
    local lines
    lines="$(wc -l < "$logfile" 2>/dev/null || echo 0)"
    if [ "${lines:-0}" -gt 2000 ]; then
        tail -n 1000 "$logfile" > "${logfile}.tmp" && chmod 600 "${logfile}.tmp" && mv -f "${logfile}.tmp" "$logfile"
    fi
    rmdir "$lock" 2>/dev/null || true
}

# Exact PID check using pidfile + /proc/<pid>/cmdline match
is_pid_running() {
    local pidfile="$1"
    local needle="$2"
    [ -f "$pidfile" ] || return 1
    local pid
    pid="$(cat "$pidfile" 2>/dev/null)"
    case "$pid" in ''|*[!0-9]*) return 1 ;; esac
    kill -0 "$pid" 2>/dev/null || return 1
    if [ -n "$needle" ]; then
        tr '\0' ' ' < "/proc/${pid}/cmdline" 2>/dev/null | grep -qF "$needle" || return 1
    fi
    echo "$pid"
    return 0
}

# Find running sshd PID precisely (skip sshd-session children, match listening binary)
find_sshd_pid() {
    local pid cmd
    for p in /proc/[0-9]*; do
        pid="${p#/proc/}"
        [ -r "$p/cmdline" ] || continue
        cmd="$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null)"
        case "$cmd" in
            "$SSHD"|"$SSHD "*) echo "$pid"; return 0 ;;
        esac
    done
    # Fallback: check Termux sshd.pid
    if [ -f "${PREFIX}/var/run/sshd.pid" ]; then
        local sp
        sp="$(cat "${PREFIX}/var/run/sshd.pid" 2>/dev/null)"
        case "$sp" in ''|*[!0-9]*) ;; *)
            if kill -0 "$sp" 2>/dev/null; then echo "$sp"; return 0; fi
        ;; esac
    fi
    return 1
}

# Real TCP listener check for port 8022
is_port_8022_listening() {
    (ss -lnt 2>/dev/null || netstat -lnt 2>/dev/null) | grep -qE ':8022[[:space:]]'
}

# Verify SSH handshake banner via python socket (127.0.0.1:8022)
check_ssh_banner() {
    [ -x "$PY" ] || return 1
    LD_LIBRARY_PATH="${PREFIX}/lib" "$PY" - << 'PYEOF' >/dev/null 2>&1
import socket, sys
for host in ("127.0.0.1",):
    try:
        s = socket.create_connection((host, 8022), timeout=2.0)
        data = s.recv(64)
        s.close()
        if data.startswith(b"SSH-2.0-"):
            sys.exit(0)
    except Exception:
        pass
sys.exit(1)
PYEOF
}

is_fake_or_vpn_ip() {
    case "$1" in
        ""|127.*|198.18.*|198.19.*|172.19.*|100.64.*|100.6[5-9].*|100.[7-9][0-9].*|100.1[01][0-9].*|100.12[0-7].*)
            return 0 ;;
        *) return 1 ;;
    esac
}

get_real_ip() {
    local wip cip
    wip="$(ip -4 addr show wlan0 2>/dev/null | awk '/inet /{print $2; exit}' | cut -d/ -f1)"
    if [ -n "$wip" ] && ! is_fake_or_vpn_ip "$wip"; then
        echo "$wip"
        return 0
    fi
    cip="$(ip -4 addr show 2>/dev/null | awk '/^[0-9]+: (rmnet|ccmni|eth|usb)[A-Za-z0-9_-]*:/{in_phys=1; next} /^[0-9]+:/{in_phys=0} in_phys && /inet /{print $2; exit}' | cut -d/ -f1)"
    if [ -n "$cip" ] && ! is_fake_or_vpn_ip "$cip"; then
        echo "$cip"
        return 0
    fi
}

get_ts_ip() {
    ip -4 addr show tailscale0 2>/dev/null | awk '/inet /{print $2; exit}' | cut -d/ -f1
}

is_a11y_enabled() {
    local cur
    cur="$(settings get secure enabled_accessibility_services 2>/dev/null)"
    echo "$cur" | grep -qE "(^|:)${MCP_A11Y}(:|$)|(^|:)io\.droidmcp\.app/io\.droidmcp\.app\.service\.McpAccessibilityService(:|$)"
}

find_ts_bin() {
    for b in /data/adb/tailscale/bin/tailscale /data/adb/modules/magisk-tailscaled/system/bin/tailscale "$(command -v tailscale 2>/dev/null)" /system/bin/tailscale; do
        if [ -n "$b" ] && [ -x "$b" ]; then
            echo "$b"
            return 0
        fi
    done
    return 1
}

is_airplane_mode() {
    [ "$(settings get global airplane_mode_on 2>/dev/null)" = "1" ]
}

# Network signature: <iface>|<gateway>|<ip> (ignores tun/tailscale/lo/fake-IP)
get_net_signature() {
    local route iface gw src
    route="$(ip -4 route show default 2>/dev/null | awk '!/tun|tailscale|dummy|lo/{print; exit}')"
    iface="$(echo "$route" | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}')"
    gw="$(echo "$route" | awk '{for(i=1;i<=NF;i++) if($i=="via") print $(i+1)}')"
    src="$(get_real_ip)"
    echo "${iface:-none}|${gw:-none}|${src:-none}"
}

get_real_iface() {
    local wip cip
    wip="$(ip -4 addr show wlan0 2>/dev/null | awk '/inet /{print $2; exit}' | cut -d/ -f1)"
    if [ -n "$wip" ] && ! is_fake_or_vpn_ip "$wip"; then
        echo "wlan0"
        return 0
    fi
    cip="$(ip -4 addr show 2>/dev/null | awk '/^[0-9]+: (rmnet|ccmni|eth|usb)[A-Za-z0-9_-]*:/{gsub(":","",$2); cur=$2; next} /^[0-9]+:/{cur=""} cur && /inet /{print cur; exit}')"
    [ -n "$cip" ] && echo "$cip"
}

load_ts_env() {
    local _had_e=0
    case "$-" in *e*) _had_e=1 ;; esac
    export TS_MOD_DIR="/data/adb/modules/magisk-tailscaled"
    export TS_DIR="/data/adb/tailscale"
    export TS_RUN_DIR="${TS_DIR}/run"
    export HOME="${TS_DIR}/"
    if [ -f /data/adb/tailscale/settings.sh ]; then
        . /data/adb/tailscale/settings.sh >/dev/null 2>&1 || true
    fi
    # CRITICAL: magisk-tailscaled/settings.sh runs `set -e` at line 2; undo it immediately
    # so non-zero probes never abort net_watcher.sh / status.sh / reconnect.sh silently!
    set +u +x 2>/dev/null || true
    [ "$_had_e" -eq 0 ] && set +e 2>/dev/null || true
    export PATH="/data/adb/tailscale/bin:/data/adb/tailscale/scripts:/data/adb/magisk:/data/adb/ksu/bin:/data/adb/modules/magisk-tailscaled/system/bin:/system/bin:$PATH"
}

# Print: "<BackendState>|<IPv4>|<Relay>|<OnlinePeerSummary>" from tailscale status --json stdin
parse_ts_status_json() {
    local ts_json="$1"
    [ -n "$ts_json" ] || { echo "|||"; return 1; }
    if [ -x "$PY" ]; then
        printf '%s' "$ts_json" | LD_LIBRARY_PATH="${PREFIX}/lib" "$PY" -c '
import json, sys
try:
    d = json.loads(sys.stdin.read())
except Exception:
    print("|||")
    sys.exit(1)
st = d.get("BackendState") or ""
self_obj = d.get("Self") or {}
ips = self_obj.get("TailscaleIPs") or []
ip4 = next((x for x in ips if isinstance(x, str) and "." in x), "")
relay = self_obj.get("Relay") or ""
peers_out = []
for _, p in (d.get("Peer") or {}).items():
    pips = p.get("TailscaleIPs") or []
    pip = next((x for x in pips if isinstance(x, str) and "." in x), "")
    host = p.get("HostName") or ""
    online = "online" if p.get("Online") else "offline"
    pr = p.get("Relay") or ""
    cur_addr = p.get("CurAddr") or ""
    via = f"direct:{cur_addr}" if cur_addr else (f"relay:{pr}" if pr else "-")
    if pip or host:
        peers_out.append(f"{pip} {host} [{online}; {via}]")
summary = "\n".join(peers_out[:6])
print(f"{st}|{ip4}|{relay}|{summary}")
' 2>/dev/null && return 0
    fi
    # Fallback without Python (basic regex extraction from compact/pretty JSON)
    local st ip4 relay
    st="$(printf '%s' "$ts_json" | sed -n 's/.*"BackendState"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
    ip4="$(printf '%s' "$ts_json" | tr '
' ' ' | sed -n 's/.*"Self"[[:space:]]*:[[:space:]]*{[^}]*"TailscaleIPs"[[:space:]]*:[[:space:]]*\[[^]]*"\(100\.[0-9.]*\)".*/\1/p' | head -n 1)"
    [ -z "$ip4" ] && ip4="$(printf '%s' "$ts_json" | sed -n 's/.*"\(100\.[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)".*/\1/p' | head -n 1)"
    relay="$(printf '%s' "$ts_json" | tr '
' ' ' | sed -n 's/.*"Self"[[:space:]]*:[[:space:]]*{[^}]*"Relay"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
    echo "${st}|${ip4}|${relay}|"
    [ -n "$st" ] || [ -n "$ip4" ]
}
