#!/system/bin/sh
# Download, SHA-256 verify, and install missing components:
#   ts     -> Magisk-Tailscaled v2.0.0.1 (KernelSU/Magisk/APatch module)
#   termux -> Termux v0.118.3 (arm64-v8a APK)
#   mcp    -> droid-mcp v0.23.0 (arm64-v8a APK, API>=28)
# Existing installations are skipped immediately without downloading.

STATE_DIR="/data/adb/pocketlink_state"
mkdir -p "$STATE_DIR"
chmod 700 "$STATE_DIR"
PLOG="${STATE_DIR}/fetch_progress.log"
log_p() { echo "[$(date '+%H:%M:%S')] $1" >> "$PLOG"; chmod 600 "$PLOG" 2>/dev/null || true; echo "$1"; }

TS_URL="https://github.com/anasfanani/magisk-tailscaled/releases/download/v2.0.0.1/Magisk-Tailscaled-v2.0.0.1-full.zip"
TS_SHA="80fd8ae228a38eeac5e1c4a0b311c5197eabb69f0b5ae907beb7538b77d0dedb"
TERMUX_PKG="com.termux"
TERMUX_URL="https://github.com/termux/termux-app/releases/download/v0.118.3/termux-app_v0.118.3%2Bgithub-debug_arm64-v8a.apk"
TERMUX_SHA="72fdb596045116bf5ba1b5bdf5b26fddb9acc0bd074ad9f2da9eb0ae85e83a4e"
MCP_PKG="io.droidmcp.app"
MCP_URL="https://github.com/stixez/droid-mcp/releases/download/v0.23.0/droid-mcp-0.23.0-arm64-v8a.apk"
MCP_SHA="b74dbe54891e09afbd43e69110adb6c8c219ae35ed95e9a070fb21c3502f0b05"

calc_sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" 2>/dev/null | awk '{print $1}'
    elif command -v toybox >/dev/null 2>&1; then
        toybox sha256sum "$1" 2>/dev/null | awk '{print $1}'
    else
        echo ""
    fi
}

download_file() {
    url="$1"
    dest="$2"
    rm -f "$dest"
    for cbin in "$(command -v curl 2>/dev/null)" /system/bin/curl /data/data/com.termux/files/usr/bin/curl /data/adb/magisk/curl; do
        if [ -n "$cbin" ] && [ -x "$cbin" ]; then
            "$cbin" -fSL --connect-timeout 10 --max-time 90 -o "$dest" "$url" && return 0
        fi
    done
    if command -v wget >/dev/null 2>&1; then
        wget -q -T 30 -O "$dest" "$url" && return 0
    fi
    if [ -x /data/data/com.termux/files/usr/bin/python3 ]; then
        LD_LIBRARY_PATH="/data/data/com.termux/files/usr/lib" /data/data/com.termux/files/usr/bin/python3 - "$url" "$dest" << 'PYEOF' && return 0
import sys, urllib.request
urllib.request.urlretrieve(sys.argv[1], sys.argv[2])
PYEOF
    fi
    return 1
}

install_ts() {
    status_file="${STATE_DIR}/ts_install_status"
    tmp_zip="/data/local/tmp/pl_tailscaled.zip"

    if [ -d /data/adb/modules/magisk-tailscaled ] || [ -d /data/adb/modules_update/magisk-tailscaled ]; then
        echo "ts:already_installed"
        echo "already_installed" > "$status_file"
        return 0
    fi

    log_p "ts:downloading"
    if ! download_file "$TS_URL" "$tmp_zip"; then
        rm -f "$tmp_zip"
        log_p "ts:download_failed"
        echo "download_failed" > "$status_file"
        return 1
    fi

    got_sha="$(calc_sha256 "$tmp_zip")"
    if [ -z "$got_sha" ] || [ "$got_sha" != "$TS_SHA" ]; then
        rm -f "$tmp_zip"
        log_p "ts:hash_mismatch"
        echo "hash_mismatch" > "$status_file"
        return 1
    fi

    rc=1
    if [ "${KSU:-false}" = "true" ] || command -v ksud >/dev/null 2>&1; then
        ksud module install "$tmp_zip"
        rc=$?
    elif [ "${APATCH:-false}" = "true" ] || command -v apd >/dev/null 2>&1; then
        apd module install "$tmp_zip"
        rc=$?
    elif command -v magisk >/dev/null 2>&1; then
        magisk --install-module "$tmp_zip"
        rc=$?
    else
        log_p "ts:no_installer_cli"
    fi
    rm -f "$tmp_zip"
    if [ "$rc" -eq 0 ]; then
        log_p "ts:installed"
        echo "installed" > "$status_file"
        return 0
    fi
    log_p "ts:install_failed_$rc"
    echo "failed:$rc" > "$status_file"
    return 1
}

install_apk() {
    key="$1"
    pkg="$2"
    url="$3"
    exp_sha="$4"
    status_file="${STATE_DIR}/${key}_install_status"
    tmp_apk="/data/local/tmp/pl_${key}.apk"

    if pm path "$pkg" >/dev/null 2>&1; then
        echo "${key}:already_installed"
        echo "already_installed" > "$status_file"
        return 0
    fi

    SDK="$(getprop ro.build.version.sdk 2>/dev/null || echo 0)"
    ABI="$(getprop ro.product.cpu.abi 2>/dev/null || echo unknown)"
    if [ "$key" = "mcp" ] && [ "$SDK" -lt 28 ] 2>/dev/null; then
        log_p "${key}:unsupported_sdk"
        echo "unsupported_sdk" > "$status_file"
        return 1
    fi
    if [ "$ABI" != "arm64-v8a" ]; then
        log_p "${key}:unsupported_abi_${ABI}"
        echo "unsupported_abi" > "$status_file"
        return 1
    fi

    log_p "${key}:downloading"
    if ! download_file "$url" "$tmp_apk"; then
        rm -f "$tmp_apk"
        log_p "${key}:download_failed"
        echo "download_failed" > "$status_file"
        return 1
    fi

    got_sha="$(calc_sha256 "$tmp_apk")"
    if [ -z "$got_sha" ] || [ "$got_sha" != "$exp_sha" ]; then
        rm -f "$tmp_apk"
        log_p "${key}:hash_mismatch"
        echo "hash_mismatch" > "$status_file"
        return 1
    fi

    chmod 644 "$tmp_apk"
    pm install -r "$tmp_apk" >/dev/null 2>&1
    rc=$?
    rm -f "$tmp_apk"
    if [ "$rc" -eq 0 ]; then
        log_p "${key}:installed"
        echo "installed" > "$status_file"
        return 0
    fi
    log_p "${key}:pm_install_failed_$rc"
    echo "failed:$rc" > "$status_file"
    return 1
}

case "${1:-all}" in
    ts)     install_ts ;;
    termux) install_apk "termux" "$TERMUX_PKG" "$TERMUX_URL" "$TERMUX_SHA" ;;
    mcp)    install_apk "mcp" "$MCP_PKG" "$MCP_URL" "$MCP_SHA" ;;
    all)
        install_ts
        install_apk "termux" "$TERMUX_PKG" "$TERMUX_URL" "$TERMUX_SHA"
        install_apk "mcp" "$MCP_PKG" "$MCP_URL" "$MCP_SHA"
        ;;
    *)
        echo "USAGE: fetch_apk.sh ts|termux|mcp|all" >&2
        exit 1
        ;;
esac
