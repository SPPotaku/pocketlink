#!/system/bin/sh
# PocketLink v2.2.11 sshd guardian loop with exponential backoff & SSH banner check.

MODDIR="$(dirname "$(dirname "$(realpath "$0")")")"
. "${MODDIR}/tools/common.sh"

LOG="${STATE_DIR}/sshd_guard.log"
PIDFILE="${STATE_DIR}/sshd_guard.pid"
MAX_FAILS=5
BASE_BACKOFF=5
CHECK_INTERVAL=30

ensure_state_dir

if existing="$(is_pid_running "$PIDFILE" "sshd_guard.sh")" && [ "$existing" != "$$" ]; then
    exit 0
fi
echo "$$" > "$PIDFILE"
chmod 600 "$PIDFILE"
trap 'rm -f "$PIDFILE"' EXIT INT TERM

start_sshd_once() {
    if [ ! -x "$SSHD" ]; then
        pl_log "$LOG" "skip: Termux sshd not installed"
        return 2
    fi
    local uid
    uid="$(stat -c %u "$HOME_DIR" 2>/dev/null)"
    case "$uid" in
        ''|*[!0-9]*|0)
            pl_log "$LOG" "skip: invalid Termux UID '$uid'"
            return 2
            ;;
    esac
    ENV_STR="HOME='${HOME_DIR}' PREFIX='${PREFIX}' TERMUX_PREFIX='${PREFIX}' PATH='${PREFIX}/bin:/system/bin' LD_LIBRARY_PATH='${PREFIX}/lib' TMPDIR='${PREFIX}/tmp' LANG='en_US.UTF-8'"
    if [ -f "${PREFIX}/lib/libtermux-exec.so" ]; then
        ENV_STR="${ENV_STR} LD_PRELOAD='${PREFIX}/lib/libtermux-exec.so'"
    fi
    # Primary: native Android `su <uid> -c` (works on KernelSU/Magisk/APatch pure shell privilege drop)
    su "$uid" -c "export ${ENV_STR}; exec '${SSHD}'" </dev/null >/dev/null 2>>"$LOG" &
    sleep 2
    if ! is_port_8022_listening && [ -x "$PY" ]; then
        # Fallback: libc setgid/setuid via ctypes (works even if Python lacks posix setgid)
        LD_LIBRARY_PATH="${PREFIX}/lib" "$PY" - "$uid" "$PREFIX" "$HOME_DIR" "$SSHD" << 'PYEOF' >> "$LOG" 2>&1
import ctypes, os, subprocess, sys
uid = int(sys.argv[1])
prefix, home, sshd = sys.argv[2], sys.argv[3], sys.argv[4]
libc = ctypes.CDLL(None)
if libc.setgid(uid) != 0 or libc.setuid(uid) != 0:
    sys.stderr.write(f"setgid/setuid({uid}) failed\n")
    sys.exit(1)
env = {
    "HOME": home, "PREFIX": prefix, "TERMUX_PREFIX": prefix,
    "PATH": f"{prefix}/bin:/system/bin",
    "LD_LIBRARY_PATH": f"{prefix}/lib",
    "TMPDIR": f"{prefix}/tmp", "LANG": "en_US.UTF-8",
}
texec = f"{prefix}/lib/libtermux-exec.so"
if os.path.exists(texec):
    env["LD_PRELOAD"] = texec
subprocess.Popen([sshd], env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
PYEOF
    fi
    sleep 2
    if is_port_8022_listening; then
        if check_ssh_banner; then
            pl_log "$LOG" "sshd healthy (uid=$uid, 8022 listening, SSH-2.0 banner OK)"
            return 0
        fi
        # Listener is up on Tailscale-only bind or slow banner
        pl_log "$LOG" "sshd listening on 8022 (uid=$uid, loopback banner skipped/busy)"
        return 0
    fi
    if find_sshd_pid >/dev/null 2>&1; then
        pl_log "$LOG" "sshd process present but port 8022 not listening"
        return 1
    fi
    pl_log "$LOG" "sshd failed to start (uid=$uid)"
    return 1
}

if [ "${1:-daemon}" = "once" ]; then
    start_sshd_once
    exit $?
fi

pl_log "$LOG" "sshd_guard started (pid=$$)"
fails=0
nw_revives=0
nw_ok_streak=0

while true; do
    if [ -f "${MODDIR}/disable" ]; then
        sleep "$CHECK_INTERVAL"
        continue
    fi

    # Mutual supervision: ensure net_watcher.sh stays alive (skip when module disabled or reconnecting)
    _rec_active=0
    if [ -d "${STATE_DIR}/reconnect.lock" ]; then
        _now_s="$(date +%s 2>/dev/null || echo 0)"
        _lk_s="$(stat -c %Y "${STATE_DIR}/reconnect.lock" 2>/dev/null || echo 0)"
        if [ "$_now_s" -gt 0 ] && [ "$_lk_s" -gt 0 ] && [ $((_now_s - _lk_s)) -le 60 ]; then
            _rec_active=1
        fi
    fi
    if [ "$_rec_active" -eq 1 ]; then
        :
    elif is_pid_running "${STATE_DIR}/net_watcher.pid" "net_watcher.sh" >/dev/null 2>&1; then
        nw_ok_streak=$((nw_ok_streak + 1))
        if [ "$nw_ok_streak" -ge 10 ]; then nw_revives=0; nw_ok_streak=0; fi
    elif [ "$nw_revives" -lt 5 ]; then
        nw_ok_streak=0
        if [ -x "${MODDIR}/tools/net_watcher.sh" ]; then
            nw_revives=$((nw_revives + 1))
            pl_log "$LOG" "mutual-supervise: net_watcher down, relaunching ($nw_revives/5)"
            if command -v setsid >/dev/null 2>&1; then
                setsid sh "${MODDIR}/tools/net_watcher.sh" </dev/null >/dev/null 2>&1 &
            else
                sh "${MODDIR}/tools/net_watcher.sh" </dev/null >/dev/null 2>&1 &
            fi
        fi
    fi

    if is_port_8022_listening; then
        fails=0
        sleep "$CHECK_INTERVAL"
        continue
    fi

    if [ ! -x "$SSHD" ]; then
        sleep 60
        continue
    fi

    if [ "$fails" -ge "$MAX_FAILS" ]; then
        pl_log "$LOG" "sshd hit max consecutive failures ($MAX_FAILS); pausing guard for 5m"
        sleep 300
        fails=0
        continue
    fi

    start_sshd_once
    rc=$?
    if [ "$rc" -eq 0 ]; then
        fails=0
        sleep "$CHECK_INTERVAL"
    elif [ "$rc" -eq 2 ]; then
        sleep 60
    else
        fails=$((fails + 1))
        backoff=$((BASE_BACKOFF * (1 << (fails - 1))))
        [ "$backoff" -gt 60 ] && backoff=60
        pl_log "$LOG" "sshd restart attempt failed ($fails/$MAX_FAILS), backing off ${backoff}s"
        sleep "$backoff"
    fi
done
