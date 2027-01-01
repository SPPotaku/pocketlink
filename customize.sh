#!/system/bin/sh
# KernelSU / Magisk / APatch installer for PocketLink v2.2.12 (Online Slim).
# Flash phase is fast & non-blocking: detects installed components only.
# Missing components are downloaded asynchronously with progress from WebUI after reboot.
SKIPUNZIP=0

VER="v2.2.12"
STATE_DIR="/data/adb/pocketlink_state"

ui_print "========================================"
ui_print "  PocketLink Online Slim ${VER}"
ui_print "========================================"

SDK="$(getprop ro.build.version.sdk 2>/dev/null || echo 0)"
ABI="$(getprop ro.product.cpu.abi 2>/dev/null || echo unknown)"
SELINUX="$(getenforce 2>/dev/null || echo unknown)"
ui_print "- Env: Android API=${SDK}, ABI=${ABI}, SELinux=${SELINUX}"

set_perm_recursive "$MODPATH/tools" 0 0 0755 0755
set_perm_recursive "$MODPATH/webroot" 0 0 0755 0644
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755

mkdir -p "$STATE_DIR"
chmod 700 "$STATE_DIR"
umask 077

# Stop ALL stale/ghost background watchers by scanning /proc/*/cmdline (not just pidfile)
for pdir in /proc/[0-9]*; do
    pid="${pdir#/proc/}"
    [ -r "$pdir/cmdline" ] || continue
    cmd="$(tr '\0' ' ' < "$pdir/cmdline" 2>/dev/null)"
    case "$cmd" in
        *pocketlink/tools/net_watcher.sh*|*pocketlink/tools/sshd_guard.sh*)
            kill -9 "$pid" 2>/dev/null || true
            ;;
    esac
done
rm -f "${STATE_DIR}/net_watcher.pid" "${STATE_DIR}/sshd_guard.pid" 

# Reset stale -900 oom_score_adj from older v1.4/v1.5
for p in $(pidof tailscaled 2>/dev/null) $(pidof sshd 2>/dev/null); do
    [ -w "/proc/$p/oom_score_adj" ] && echo 0 > "/proc/$p/oom_score_adj" 2>/dev/null || true
done

# Fast detect-only (never blocks flash UI!)
if [ -d /data/adb/modules/magisk-tailscaled ] || [ -d /data/adb/modules_update/magisk-tailscaled ]; then
    ui_print "- [OK] Magisk-Tailscaled already installed"
    echo "already_installed" > "${STATE_DIR}/ts_install_status"
else
    ui_print "- [TODO] Magisk-Tailscaled missing (1-tap download in WebUI)"
    echo "missing" > "${STATE_DIR}/ts_install_status"
fi

if pm path com.termux >/dev/null 2>&1; then
    ui_print "- [OK] Termux already installed"
    echo "already_installed" > "${STATE_DIR}/termux_install_status"
else
    ui_print "- [TODO] Termux missing (1-tap download in WebUI)"
    echo "missing" > "${STATE_DIR}/termux_install_status"
fi

if pm path io.droidmcp.app >/dev/null 2>&1; then
    ui_print "- [OK] droid-mcp already installed"
    echo "already_installed" > "${STATE_DIR}/mcp_install_status"
else
    ui_print "- [TODO] droid-mcp missing (1-tap download in WebUI)"
    echo "missing" > "${STATE_DIR}/mcp_install_status"
fi

chmod 600 "${STATE_DIR}"/* 2>/dev/null || true
ui_print "- Done! Reboot once, then open WebUI to complete any missing downloads."
