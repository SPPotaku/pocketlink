#!/system/bin/sh
# PocketLink v2.2.12 uninstall cleanup.
# Stops PocketLink daemons, revokes Termux Doze/AppOps whitelist,
# removes droid-mcp Accessibility entry (preserving other services), and removes state dir.
# Note: Keeps Tailscale login state & Termux data intact. Run `pm uninstall io.droidmcp.app`
# manually if you also wish to remove the droid-mcp APK.

STATE_DIR="/data/adb/pocketlink_state"
MCP_A11Y="io.droidmcp.app/.service.McpAccessibilityService"
TERMUX_PKG="com.termux"

stop_by_pidfile() {
    local pidfile="$1"
    local needle="$2"
    [ -f "$pidfile" ] || return 0
    local pid
    pid="$(cat "$pidfile" 2>/dev/null)"
    case "$pid" in ''|*[!0-9]*) return 0 ;; esac
    if kill -0 "$pid" 2>/dev/null; then
        if tr '\0' ' ' < "/proc/${pid}/cmdline" 2>/dev/null | grep -qF "$needle"; then
            kill "$pid" 2>/dev/null
        fi
    fi
}

stop_by_pidfile "${STATE_DIR}/net_watcher.pid" "net_watcher.sh"
stop_by_pidfile "${STATE_DIR}/sshd_guard.pid" "sshd_guard.sh"

# Revoke Termux Doze whitelist & AppOps
dumpsys deviceidle whitelist -"$TERMUX_PKG" >/dev/null 2>&1 || true
cmd appops set "$TERMUX_PKG" RUN_IN_BACKGROUND default >/dev/null 2>&1 || true
dumpsys deviceidle whitelist -io.droidmcp.app >/dev/null 2>&1 || true
cmd appops set io.droidmcp.app RUN_IN_BACKGROUND default >/dev/null 2>&1 || true

# Remove ONLY droid-mcp from enabled_accessibility_services (preserve user's other services)
CUR_A11Y="$(settings get secure enabled_accessibility_services 2>/dev/null)"
if [ -n "$CUR_A11Y" ] && [ "$CUR_A11Y" != "null" ]; then
    NEW_A11Y="$(echo "$CUR_A11Y" | tr ':' '\n' | grep -vF "io.droidmcp.app/" | paste -sd ':' -)"
    if [ -n "$NEW_A11Y" ]; then
        settings put secure enabled_accessibility_services "$NEW_A11Y" >/dev/null 2>&1 || true
    else
        settings delete secure enabled_accessibility_services >/dev/null 2>&1 || true
    fi
fi

rm -rf "$STATE_DIR"
