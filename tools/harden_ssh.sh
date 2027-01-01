#!/system/bin/sh
# PocketLink v2.2.12 one-click SSH password auth hardening closed loop.
# 1) Backup sshd_config -> sshd_config.bak
# 2) Set PasswordAuthentication no & KbdInteractiveAuthentication no (handles # commented lines)
# 3) Validate syntax with sshd -t (rollback on failure)
# 4) Restart sshd via sshd_guard.sh once and wait for port 8022

MODDIR="$(dirname "$(dirname "$(realpath "$0")")")"
. "${MODDIR}/tools/common.sh"

CFG="${PREFIX}/etc/ssh/sshd_config"
if [ ! -f "$CFG" ]; then
    echo "HARDEN_ERR:sshd_config_missing"
    exit 1
fi

cp -f "$CFG" "${CFG}.bak" || {
    echo "HARDEN_ERR:backup_failed"
    exit 1
}

TMP_CFG="${CFG}.tmp.$$"
awk '
BEGIN { pa=0; kb=0 }
{
    low=tolower($0)
    if (low ~ /^[[:space:]]*#?[[:space:]]*passwordauthentication([[:space:]]|$)/) {
        if (!pa) { print "PasswordAuthentication no"; pa=1 }
        next
    }
    if (low ~ /^[[:space:]]*#?[[:space:]]*kbdinteractiveauthentication([[:space:]]|$)/) {
        if (!kb) { print "KbdInteractiveAuthentication no"; kb=1 }
        next
    }
    print $0
}
END {
    if (!pa) print "PasswordAuthentication no"
    if (!kb) print "KbdInteractiveAuthentication no"
}
' "$CFG" > "$TMP_CFG" || {
    rm -f "$TMP_CFG"
    echo "HARDEN_ERR:write_failed"
    exit 1
}
cat "$TMP_CFG" > "$CFG"
rm -f "$TMP_CFG"

# Keep original ownership/mode intact; validate syntax before restarting sshd
if [ -x "$SSHD" ]; then
    if ! LD_LIBRARY_PATH="${PREFIX}/lib" "$SSHD" -t -f "$CFG" >/dev/null 2>&1; then
        cp -f "${CFG}.bak" "$CFG"
        echo "HARDEN_ERR:config_syntax_invalid_rolled_back"
        exit 1
    fi
fi

# Restart sshd to apply new config
old_pid="$(find_sshd_pid 2>/dev/null || echo '')"
if [ -n "$old_pid" ]; then
    kill "$old_pid" 2>/dev/null || true
else
    pkill -x sshd 2>/dev/null || true
fi
sleep 1

sh "${MODDIR}/tools/sshd_guard.sh" once >/dev/null 2>&1 || true

waited=0
while [ "$waited" -lt 6 ]; do
    if is_port_8022_listening; then
        echo "HARDEN_OK:pw_auth_disabled_and_restarted"
        exit 0
    fi
    sleep 1
    waited=$((waited + 1))
done

echo "HARDEN_WARN:config_saved_sshd_starting"
exit 0
