#!/system/bin/sh
# PocketLink v2.2.12 safe Doze/AppOps keep-alive for Termux & droid-mcp.
# NEVER modifies oom_score_adj.

MODDIR="$(dirname "$(dirname "$(realpath "$0")")")"
. "${MODDIR}/tools/common.sh"

TERMUX_FLAG="${STATE_DIR}/keepalive_termux"
MCP_FLAG="${STATE_DIR}/keepalive_mcp"
TERMUX_PKG="com.termux"

ensure_state_dir

apply_pkg() {
    local flag="$1"
    local pkg="$2"
    if [ -f "$flag" ]; then
        dumpsys deviceidle whitelist +"$pkg" >/dev/null 2>&1 || true
        cmd appops set "$pkg" RUN_IN_BACKGROUND allow >/dev/null 2>&1 || true
    else
        dumpsys deviceidle whitelist -"$pkg" >/dev/null 2>&1 || true
        cmd appops set "$pkg" RUN_IN_BACKGROUND default >/dev/null 2>&1 || true
    fi
}

case "${1:-status}" in
    status)
        [ -f "$TERMUX_FLAG" ] && echo "TERMUX_KA=1" || echo "TERMUX_KA=0"
        [ -f "$MCP_FLAG" ] && echo "MCP_KA=1" || echo "MCP_KA=0"
        ;;
    apply)
        apply_pkg "$TERMUX_FLAG" "$TERMUX_PKG"
        apply_pkg "$MCP_FLAG" "$MCP_PKG"
        echo "KEEPALIVE_APPLIED"
        ;;
    revoke)
        dumpsys deviceidle whitelist -"$TERMUX_PKG" >/dev/null 2>&1 || true
        cmd appops set "$TERMUX_PKG" RUN_IN_BACKGROUND default >/dev/null 2>&1 || true
        dumpsys deviceidle whitelist -"$MCP_PKG" >/dev/null 2>&1 || true
        cmd appops set "$MCP_PKG" RUN_IN_BACKGROUND default >/dev/null 2>&1 || true
        rm -f "$TERMUX_FLAG" "$MCP_FLAG"
        echo "KEEPALIVE_REVOKED"
        ;;
    set)
        target="${2:-}"
        val="${3:-}"
        case "$target" in
            termux)
                [ "$val" = "on" ] && touch "$TERMUX_FLAG" && chmod 600 "$TERMUX_FLAG" || rm -f "$TERMUX_FLAG"
                apply_pkg "$TERMUX_FLAG" "$TERMUX_PKG"
                ;;
            mcp)
                [ "$val" = "on" ] && touch "$MCP_FLAG" && chmod 600 "$MCP_FLAG" || rm -f "$MCP_FLAG"
                apply_pkg "$MCP_FLAG" "$MCP_PKG"
                ;;
            *)
                echo "USAGE: keepalive.sh set termux|mcp on|off" >&2
                exit 1
                ;;
        esac
        [ -f "$TERMUX_FLAG" ] && echo "TERMUX_KA=1" || echo "TERMUX_KA=0"
        [ -f "$MCP_FLAG" ] && echo "MCP_KA=1" || echo "MCP_KA=0"
        ;;
    *)
        echo "USAGE: keepalive.sh status|apply|revoke|set termux|mcp on|off" >&2
        exit 1
        ;;
esac
