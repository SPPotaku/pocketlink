#!/system/bin/sh
# PocketLink v2.2.11 network & data-plane watcher for tailscaled.
# - Reads real physical interface IPv4 (ignores tun0 / fake-IP / Tailscale range).
# - Checks airplane mode & physical IP & online peer before probing/restarting.
# - Data-plane probe: BackendState + LastHandshake/Relay + tailscale ping --c=1 --timeout=3s.
# - Self-healing latency: CHECK_INTERVAL=30s x 2 consecutive failures (~60s).
# - Graceful stop: SIGTERM, poll up to 5s, fallback SIGKILL, then tailscaled.service start.
# - Never calls buggy `tailscaled.service restart`.

MODDIR="$(dirname "$(dirname "$(realpath "$0")")")"
. "${MODDIR}/tools/common.sh"

LOG="${STATE_DIR}/net_watcher.log"
PIDFILE="${STATE_DIR}/net_watcher.pid"
STRICT_PING_FLAG="${STATE_DIR}/strict_peer_ping"
CHECK_INTERVAL=30
COOLDOWN=45

ensure_state_dir

if existing="$(is_pid_running "$PIDFILE" "net_watcher.sh")" && [ "$existing" != "$$" ]; then
    exit 0
fi
# Extra /proc scan guard prevents dual instances even when pidfile was deleted during reconnect
for _pdir in /proc/[0-9]*; do
    _pid="${_pdir#/proc/}"
    [ "$_pid" = "$$" ] && continue
    [ -r "$_pdir/cmdline" ] || continue
    _cmd="$(tr '\0' ' ' < "$_pdir/cmdline" 2>/dev/null)"
    case "$_cmd" in
        *pocketlink/tools/net_watcher.sh*) exit 0 ;;
    esac
done
echo "$$" > "$PIDFILE"
chmod 600 "$PIDFILE"
trap 'rm -f "$PIDFILE"' EXIT INT TERM

TS_BIN=""
resolve_ts_bin() {
    if [ -n "$TS_BIN" ] && [ -x "$TS_BIN" ]; then
        return 0
    fi
    load_ts_env
    TS_BIN="$(find_ts_bin 2>/dev/null || echo '')"
    [ -n "$TS_BIN" ]
}

# Echoes: OK:<detail> | SKIP:<reason> | FAIL:<reason>
probe_dataplane() {
    if is_airplane_mode; then
        echo "SKIP:airplane_mode"
        return 0
    fi
    if [ -z "$(get_real_ip)" ]; then
        echo "SKIP:no_physical_ip"
        return 0
    fi
    if ! resolve_ts_bin; then
        echo "SKIP:no_tailscale_bin"
        return 0
    fi
    tpid="$(pidof tailscaled 2>/dev/null)"
    if [ -z "$tpid" ]; then
        echo "FAIL:no_tailscaled_pid"
        return 1
    fi

    st_err=""
    st_json="$(timeout 5 "$TS_BIN" status --json 2>/dev/null || true)"
    if [ -z "$st_json" ]; then
        st_err="$(timeout 3 "$TS_BIN" status --json 2>&1 | tr '\n' ' ' | cut -c1-120 || true)"
        echo "FAIL:status_timeout_or_empty(${st_err:-no_output})"
        return 1
    fi

    pref_peer="$(cat "${STATE_DIR}/preferred_peer" 2>/dev/null | tr -d '[:space:]')"
    if [ -x "$PY" ]; then
        parsed="$(printf '%s' "$st_json" | LD_LIBRARY_PATH="${PREFIX}/lib" "$PY" -c '
import json, sys, datetime
pref = sys.argv[1] if len(sys.argv) > 1 else ""
try:
    d = json.loads(sys.stdin.read())
except Exception:
    print("BAD_JSON")
    sys.exit(0)
state = d.get("BackendState", "")
relay = (d.get("Self") or {}).get("Relay") or ""
if state != "Running":
    print(f"STATE_BAD|{state}|{relay}")
    sys.exit(0)
now = datetime.datetime.now(datetime.timezone.utc)
peers = []
for _, p in (d.get("Peer") or {}).items():
    if not p.get("Online"):
        continue
    ips = p.get("TailscaleIPs") or []
    ip4 = next((x for x in ips if "." in x), "")
    if not ip4:
        continue
    hs_raw = p.get("LastHandshake") or ""
    hs_age = 999999
    if hs_raw and not hs_raw.startswith("0001-01-01"):
        try:
            dt = datetime.datetime.fromisoformat(hs_raw.replace("Z", "+00:00"))
            hs_age = int((now - dt).total_seconds())
        except Exception:
            pass
    prio = 0 if (pref and ip4 == pref) else 1
    peers.append((prio, hs_age, ip4))
if not peers:
    print("NO_ONLINE_PEER")
    sys.exit(0)
peers.sort(key=lambda x: (x[0], x[1]))
for _, age, ip4 in peers[:3]:
    print(f"PEER|{ip4}|{age}|{relay}")
' "$pref_peer" 2>/dev/null)"
    else
        echo "$st_json" | grep -qE '"BackendState"[[:space:]]*:[[:space:]]*"Running"' || {
            echo "FAIL:backend_not_running"
            return 1
        }
        pl_log "$LOG" "degraded probe: python3 missing, checking control plane only"
        echo "OK:control_plane_only_no_python"
        return 0
    fi

    case "$parsed" in
        BAD_JSON)
            echo "FAIL:status_bad_json"
            return 1
            ;;
        STATE_BAD*)
            echo "FAIL:$parsed"
            return 1
            ;;
        NO_ONLINE_PEER*)
            echo "SKIP:no_online_peer"
            return 0
            ;;
    esac

    # Ping up to 3 online peers; ANY pong = healthy (even if Self.Relay is empty / direct P2P!)
    fresh_fallback=""
    last_detail=""
    old_ifs="$IFS"
    IFS='
'
    for line in $parsed; do
        case "$line" in
            PEER*)
                peer_ip="$(echo "$line" | cut -d'|' -f2)"
                hs_age="$(echo "$line" | cut -d'|' -f3)"
                self_relay="$(echo "$line" | cut -d'|' -f4)"
                last_detail="peer=${peer_ip},hs_age=${hs_age}s,relay=${self_relay:-direct}"
                ping_out="$(timeout 7 "$TS_BIN" ping --c=2 --timeout=5s "$peer_ip" 2>&1 || true)"
                if echo "$ping_out" | grep -qi "pong"; then
                    rtt="$(echo "$ping_out" | grep -i "pong" | head -n 1)"
                    IFS="$old_ifs"
                    echo "OK:pong(${last_detail}) ${rtt}"
                    return 0
                fi
                # Lowered threshold from 180s -> 60s so stalled data plane is caught faster
                if [ ! -f "$STRICT_PING_FLAG" ] && [ "${hs_age:-999999}" -lt 60 ] 2>/dev/null; then
                    fresh_fallback="OK:fresh_hs_no_pong(${last_detail})"
                fi
                ;;
        esac
    done
    IFS="$old_ifs"

    if [ -n "$fresh_fallback" ]; then
        echo "$fresh_fallback"
        return 0
    fi
    echo "FAIL:dataplane_stalled(${last_detail})"
    return 1
}

stop_tailscaled_graceful() {
    tpid="$(pidof tailscaled 2>/dev/null)"
    [ -z "$tpid" ] && return 0
    kill -TERM $tpid 2>/dev/null
    waited=0
    while [ "$waited" -lt 5 ]; do
        sleep 1
        waited=$((waited + 1))
        [ -z "$(pidof tailscaled 2>/dev/null)" ] && return 0
    done
    tpid="$(pidof tailscaled 2>/dev/null)"
    if [ -n "$tpid" ]; then
        pl_log "$LOG" "tailscaled ignored SIGTERM after 5s; sending SIGKILL"
        kill -9 $tpid 2>/dev/null
        sleep 1
    fi
}

restart_tailscaled_with_retry() {
    reason="$1"
    if [ -f /data/adb/modules/magisk-tailscaled/disable ]; then
        pl_log "$LOG" "skip restart ($reason): magisk-tailscaled disabled"
        return 0
    fi
    if is_airplane_mode || [ -z "$(get_real_ip)" ]; then
        pl_log "$LOG" "skip restart ($reason): offline or airplane mode"
        return 0
    fi
    load_ts_env
    if ! command -v tailscaled.service >/dev/null 2>&1; then
        pl_log "$LOG" "skip restart ($reason): tailscaled.service not found"
        return 0
    fi
    attempt=1
    while [ "$attempt" -le 3 ]; do
        pl_log "$LOG" "restart begin (reason=$reason, attempt=$attempt/3)"
        stop_tailscaled_graceful
        tailscaled.service start >> "$LOG" 2>&1
        sleep 10
        TS_BIN=""
        pr="$(probe_dataplane 2>&1)"
        prc=$?
        pl_log "$LOG" "post-restart probe (attempt=$attempt): $pr"
        if [ "$prc" -eq 0 ]; then
            pl_log "$LOG" "tailscaled recovered OK (reason=$reason, attempt=$attempt)"
            return 0
        fi
        sleep $((attempt * 5))
        attempt=$((attempt + 1))
    done
    pl_log "$LOG" "tailscaled recovery FAILED after 3 attempts (reason=$reason)"
    return 1
}

last_sig="$(get_net_signature)"
stalled_count=0
guard_revives=0
guard_ok_streak=0
sig_fail_backoff=0
pl_log "$LOG" "net_watcher v2.2.11 started (pid=$$, interval=${CHECK_INTERVAL}s, initial_sig=${last_sig})"

while true; do
    sleep "$CHECK_INTERVAL"
    [ -f "${MODDIR}/disable" ] && continue

    # Mutual supervision: keep sshd_guard alive (capped at 5 revives)
    if is_pid_running "${STATE_DIR}/sshd_guard.pid" "sshd_guard.sh" >/dev/null 2>&1; then
        guard_ok_streak=$((guard_ok_streak + 1))
        if [ "$guard_ok_streak" -ge 10 ]; then guard_revives=0; guard_ok_streak=0; fi
    elif [ "$guard_revives" -lt 5 ]; then
        guard_ok_streak=0
        if [ -x "${MODDIR}/tools/sshd_guard.sh" ]; then
            guard_revives=$((guard_revives + 1))
            pl_log "$LOG" "mutual-supervise: sshd_guard down, relaunching ($guard_revives/5)"
            if command -v setsid >/dev/null 2>&1; then
                setsid sh "${MODDIR}/tools/sshd_guard.sh" </dev/null >/dev/null 2>&1 &
            else
                sh "${MODDIR}/tools/sshd_guard.sh" </dev/null >/dev/null 2>&1 &
            fi
        fi
    fi

    if is_airplane_mode; then
        stalled_count=0
        continue
    fi

    cur_sig="$(get_net_signature)"
    # Always run data-plane probe even if cur_ip is empty (probe itself guards against false restarts!)
    if [ "$cur_sig" != "$last_sig" ] && [ -n "$(get_real_ip)" ]; then
        pl_log "$LOG" "net sig changed: $last_sig -> $cur_sig; debouncing 10s"
        sleep 10
        cur_sig2="$(get_net_signature)"
        if [ "$cur_sig2" != "$last_sig" ] && [ -n "$(get_real_ip)" ]; then
            if restart_tailscaled_with_retry "net_sig_changed"; then
                last_sig="$cur_sig2"
                stalled_count=0
                sig_fail_backoff=0
                sleep "$COOLDOWN"
            else
                # Commit last_sig ONLY on verified recovery; retry with backoff otherwise
                sig_fail_backoff=$((sig_fail_backoff + 30))
                [ "$sig_fail_backoff" -gt 180 ] && sig_fail_backoff=180
                pl_log "$LOG" "net sig restart failed; keeping old sig=$last_sig, retrying in ${sig_fail_backoff}s"
                sleep "$sig_fail_backoff"
            fi
            continue
        fi
    fi

    if [ -d /data/adb/modules/magisk-tailscaled ] && [ ! -f /data/adb/modules/magisk-tailscaled/disable ]; then
        probe_res="$(probe_dataplane 2>&1)"
        probe_rc=$?
        if [ -z "$probe_res" ]; then probe_res="empty_output_rc_${probe_rc}_tsbin_${TS_BIN:-none}"; fi
        if [ "$probe_rc" -eq 0 ]; then
            [ "$stalled_count" -gt 0 ] && pl_log "$LOG" "probe back to healthy: $probe_res"
            stalled_count=0
        else
            stalled_count=$((stalled_count + 1))
            pl_log "$LOG" "probe fail ($stalled_count/2): $probe_res"
            if [ "$stalled_count" -ge 2 ]; then
                stalled_count=0
                if restart_tailscaled_with_retry "dataplane_stalled"; then
                    last_sig="$cur_sig"
                    sig_fail_backoff=0
                fi
                sleep "$COOLDOWN"
            fi
        fi
    fi
done
