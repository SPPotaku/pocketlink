#!/system/bin/sh
# Optional virtual-screen restart helper (does NOT disturb main screen unless invoked).
PKG="com.kilon.agentvscreen"
PORT="18765"
FORCE="${1:-}"

is_listening() {
    (ss -lnt 2>/dev/null || netstat -lnt 2>/dev/null) | grep -qE ":${PORT}[[:space:]]"
}

if [ "$FORCE" != "--force" ] && is_listening; then
    echo "VSCREEN_ALREADY_OK (port ${PORT} listening; pass --force to restart)"
    exit 0
fi

if ! pm path "$PKG" >/dev/null 2>&1; then
    echo "VSCREEN_NOT_INSTALLED"
    exit 0
fi

am force-stop "$PKG" >/dev/null 2>&1
sleep 1
monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1

i=0
while [ "$i" -lt 15 ]; do
    if is_listening; then
        echo "VSCREEN_RESTART_OK (port ${PORT} listening)"
        exit 0
    fi
    sleep 1
    i=$((i + 1))
done
echo "VSCREEN_RESTART_TIMEOUT"
exit 1
