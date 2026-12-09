# HyperOS-FCM shared library. Sourced by action.sh / service.sh / lib/*.sh.
# Shell-only via Shizuku/Shevery. No binaries, no reflection.
# System-setting writes are counted against FIX_BUDGET.

GMS="com.google.android.gms"
# Settings and state live outside the module directory (v0.3.2+): files the
# shell writes inside $MODDIR can't be deleted by the module manager app, which
# makes reinstalling/updating fail (Shizuku-Next: NOT_A_MODULE). They also
# survive updates this way. Falls back to $MODDIR when /data/local/tmp is
# not writable.
DATA_DIR="${FCM_DATA_DIR:-/data/local/tmp/hyperos_fcm}"
if mkdir -p "$DATA_DIR/config" "$DATA_DIR/state" 2>/dev/null && [ -w "$DATA_DIR/state" ]; then
    if [ ! -f "$DATA_DIR/.seeded" ]; then
        # first run: take the shipped defaults, then any settings an older
        # version kept inside the module directory
        for _sd in "$MODDIR/config" "$MODDIR/state"; do
            [ -d "$_sd" ] || continue
            _dd="$DATA_DIR/${_sd##*/}"
            for _sf in "$_sd"/*; do [ -f "$_sf" ] && cp "$_sf" "$_dd/" 2>/dev/null; done
        done
        : > "$DATA_DIR/.seeded" 2>/dev/null
    fi
    CONFIG_DIR="$DATA_DIR/config"
    STATE_DIR="$DATA_DIR/state"
else
    CONFIG_DIR="$MODDIR/config"
    STATE_DIR="$MODDIR/state"
fi
TARGETS_FILE="$CONFIG_DIR/targets.txt"
HISTORY_FILE="$STATE_DIR/history.jsonl"
LAST_HB_FILE="$STATE_DIR/last-hb.json"
MILLET_KEY="MILLET_NO_RESTRICT_APP"
GAME_KEY="com.miui.game.allowlist"
MILLET_CACHE="$STATE_DIR/millet.cache"
FIX_BUDGET=32
_BUDGET_LEFT=${_BUDGET_LEFT:-$FIX_BUDGET}

c_log() { echo "[hyperos-fcm] $*"; }
c_head() { echo ""; echo "== $* =="; }

c_identity_guard() {
    _uid="$(id -u 2>/dev/null)"
    if [ "$_uid" != "2000" ] && [ "$_uid" != "0" ]; then
        c_msg "[x] uid=$_uid : Shizuku(ADB) 経由の shell uid 2000、または root モードの Shizuku で実行してください" \
              "[x] uid=$_uid : 请通过 Shizuku (ADB) 的 shell (uid 2000) 或 root 模式的 Shizuku 运行"
        return 1
    fi
    return 0
}

c_boot_count() {
    _bc="$(settings get global boot_count 2>/dev/null)"
    case "$_bc" in ''|null|*[!0-9]*) echo 0 ;; *) echo "$_bc" ;; esac
}

c_epoch() {
    _ep="$(date '+%s' 2>/dev/null)"
    case "$_ep" in ''|*[!0-9]*) echo 0 ;; *) echo "$_ep" ;; esac
}

c_json_esc() {
    printf '%s' "$1" | tr '\r\n\t' '   ' | sed 's/\\/\\\\/g; s/"/\\"/g'
}

# Targets = GMS (fixed, always first) + validated user list.
c_load_targets() {
    echo "$GMS"
    if [ -f "$TARGETS_FILE" ]; then
        while IFS= read -r _line; do
            case "$_line" in ''|'#'*) continue ;; esac
            [ "$_line" = "$GMS" ] && continue
            printf '%s\n' "$_line" | grep -Eq '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$' || continue
            echo "$_line"
        done < "$TARGETS_FILE"
    fi
}

c_pkg_installed() { cmd package path "$1" >/dev/null 2>&1; }

# Large dumpsys output must not pass through a variable: Android's sh has no
# printf builtin, and /system/bin/printf fails with "Argument list too long"
# once one argument exceeds 128 KB. Capture to a file and grep the file.
c_tmp() {
    mkdir -p "$STATE_DIR/tmp" 2>/dev/null
    echo "$STATE_DIR/tmp/$1"
}

# One package dump sets _PROBE_STOPPED and _PROBE_NOTIF_PERM.
c_probe_pkg_dump() {
    _pdf="$(c_tmp pkg.txt)"
    dumpsys -t 3 package "$1" > "$_pdf" 2>/dev/null
    if grep -m 1 'User 0:' "$_pdf" | grep -q 'stopped=true'; then
        _PROBE_STOPPED="true"
    else
        _PROBE_STOPPED="false"
    fi
    _nline="$(grep -m 1 'android.permission.POST_NOTIFICATIONS:' "$_pdf")"
    case "$_nline" in
        *'granted=true'*)  _PROBE_NOTIF_PERM="granted" ;;
        *'granted=false'*) _PROBE_NOTIF_PERM="denied" ;;
        *)                 _PROBE_NOTIF_PERM="na" ;;
    esac
    rm -f "$_pdf" 2>/dev/null
}

c_pkg_stopped() {
    dumpsys -t 3 package "$1" 2>/dev/null | grep -m 1 'User 0:' | grep -q 'stopped=true'
}

# One appops query per package; absent ops remain "default" and are not
# treated as a denial. Sets _OP_NOTIF, _OP_BG and _OP_ANYBG.
c_probe_appops() {
    _ops="$(cmd appops get "$1" 2>/dev/null)"
    _OP_NOTIF="$(printf '%s\n' "$_ops" | grep -m 1 'POST_NOTIFICATION:' | sed 's/.*POST_NOTIFICATION:[[:space:]]*//; s/[;[:space:]].*//')"
    _OP_BG="$(printf '%s\n' "$_ops" | grep -m 1 'RUN_IN_BACKGROUND:' | sed 's/.*RUN_IN_BACKGROUND:[[:space:]]*//; s/[;[:space:]].*//')"
    _OP_ANYBG="$(printf '%s\n' "$_ops" | grep -m 1 'RUN_ANY_IN_BACKGROUND:' | sed 's/.*RUN_ANY_IN_BACKGROUND:[[:space:]]*//; s/[;[:space:]].*//')"
    [ -n "$_OP_NOTIF" ] || _OP_NOTIF="default"
    [ -n "$_OP_BG" ] || _OP_BG="default"
    [ -n "$_OP_ANYBG" ] || _OP_ANYBG="default"
}

c_unstop_supported() { cmd package help 2>/dev/null | grep -q 'unstop'; }

c_spend() {
    if [ "$_BUDGET_LEFT" -le 0 ]; then
        c_msg "[!] コマンド予算($FIX_BUDGET)を使い切りました。以降のシステム設定変更はしません" \
              "[!] 已用完本次命令预算 ($FIX_BUDGET)，不再执行后续系统设置修改"
        return 1
    fi
    _BUDGET_LEFT=$((_BUDGET_LEFT - 1))
    return 0
}

c_unstop() {
    c_unstop_supported || return 1
    c_spend || return 1
    cmd package unstop --user 0 "$1" >/dev/null 2>&1
}

# Parse Android's `Broadcast completed: result=<int>` without treating
# result=0 as proof of a server connection. -99 means no result was parsed.
_c_bc_rc() {
    _r="$(printf '%s\n' "$1" | sed -n 's/.*Broadcast completed: result=\([-0-9][0-9]*\).*/\1/p' | tail -n 1)"
    case "$_r" in ''|*[!0-9-]*) echo -99 ;; *) echo "$_r" ;; esac
}

# Send the three observed heartbeat broadcasts and persist their result
# codes plus an independent post-send MCS connection probe.
c_heartbeat_3() {
    mkdir -p "$STATE_DIR" 2>/dev/null || true
    _o1="$(am broadcast -a com.google.android.intent.action.MCS_HEARTBEAT -p "$GMS" 2>&1)"
    _rc1="$(_c_bc_rc "$_o1")"
    _o2="$(am broadcast -a com.google.android.gms.gcm.ACTION_HEARTBEAT_NOW -p "$GMS" 2>&1)"
    _rc2="$(_c_bc_rc "$_o2")"
    _o3="$(am broadcast -a com.google.android.gms.gcm.SEND -n "$GMS/$GMS.gcm.GcmSenderProxy" 2>&1)"
    _rc3="$(_c_bc_rc "$_o3")"
    _ts="$(date '+%F %T' 2>/dev/null)"
    c_probe_mcs
    _HB_RC1="$_rc1"; _HB_RC2="$_rc2"; _HB_RC3="$_rc3"; _HB_TS="$_ts"; _HB_CONN="$_MCS_CONN"
    printf '{"ts":"%s","mcs_rc":%s,"now_rc":%s,"proxy_rc":%s,"mcs_connected":%s}\n' \
        "$(c_json_esc "$_ts")" "$_rc1" "$_rc2" "$_rc3" "$_MCS_CONN" > "$LAST_HB_FILE" 2>/dev/null || true
    [ "$_rc1" != "-99" ] || [ "$_rc2" != "-99" ] || [ "$_rc3" != "-99" ]
}

# Backward-compatible wrapper for watch.sh and service.sh.
c_heartbeat() { c_heartbeat_3; }

# Probe GcmService and parse the connection state, PID, reconnect alarm,
# latest connection error and alarm lateness where the OS exposes them.
c_probe_mcs() {
    _gdf="$(c_tmp gcm.txt)"
    dumpsys -t 3 activity service "$GMS/.gcm.GcmService" > "$_gdf" 2>/dev/null
    if grep -q 'GcmService' "$_gdf"; then
        _GCM_ALIVE="true"
        _GCM_PID="$(grep -m 1 'pid=' "$_gdf" | sed -n 's/.*pid=\([0-9][0-9]*\).*/\1/p')"
        [ -n "$_GCM_PID" ] || _GCM_PID="0"
    else
        _GCM_ALIVE="false"
        _GCM_PID="0"
    fi
    if grep -q 'Is client connected: true' "$_gdf"; then
        _MCS_CONN="true"
    elif grep -q 'Is client connected: false' "$_gdf"; then
        _MCS_CONN="false"
    elif grep -qE '^[[:space:]]*Connected([[:space:]]|$)' "$_gdf"; then
        _MCS_CONN="true"
    elif grep -q 'Not connected' "$_gdf"; then
        _MCS_CONN="false"
    else
        _MCS_CONN="null"
    fi
    _MCS_ALARM="$(grep -m 1 'Reconnect Scheduler Alarm:' "$_gdf" | sed 's/.*Reconnect Scheduler Alarm:[[:space:]]*//')"
    _MCS_ERR=""
    if [ "$_MCS_CONN" != "true" ]; then
        # The per-hour table starts with a "Hour (UTC) | Conns | ..." header;
        # report its newest data row, not the header itself.
        _MCS_ERR="$(awk '/Hour \(UTC\)[[:space:]]*\|/{t=1;next} t&&/^[[:space:]]*[0-9]+[[:space:]]*\|/{r=$0} t&&!/\|/{t=0} END{print r}' "$_gdf" | sed 's/^[[:space:]]*//; s/[[:space:]][[:space:]]*/ /g')"
        [ -n "$_MCS_ERR" ] && _MCS_ERR="UTC $_MCS_ERR"
        if [ -z "$_MCS_ERR" ]; then
            _MCS_ERR="$(grep -E 'Failed connection|Connection failed|Closed:|err:' "$_gdf" | grep -v 'Primary Error' | tail -n 1 | sed 's/^[[:space:]]*//')"
        fi
    fi
    _MCS_LATE="$(grep 'GCM_CONN_ALARM fired' "$_gdf" | tail -n 1 | sed -n 's/.*fired \([0-9][0-9]* ms late\).*/\1/p')"
    rm -f "$_gdf" 2>/dev/null
}

c_gcm_service_alive() {
    dumpsys -t 2 activity services "$GMS" 2>/dev/null | grep -q 'GcmService'
}

# Best-effort count of dynamic GMS ReceiverList entries. -1 means the
# platform output did not expose a recognizable ReceiverList format.
c_gms_dyn_receivers() {
    _bdf="$(c_tmp bcast.txt)"
    dumpsys -t 5 activity broadcasts > "$_bdf" 2>/dev/null
    if [ ! -s "$_bdf" ] || ! grep -q 'ReceiverList' "$_bdf"; then
        rm -f "$_bdf" 2>/dev/null
        echo -1
        return
    fi
    _rc="$(grep -E 'ReceiverList\{.*com\.google\.android\.gms' "$_bdf" | wc -l | tr -d ' ')"
    rm -f "$_bdf" 2>/dev/null
    case "$_rc" in ''|*[!0-9]*) echo -1 ;; *) echo "$_rc" ;; esac
}

c_history_append() {
    mkdir -p "$STATE_DIR" 2>/dev/null || return 0
    printf '%s\n' "$1" >> "$HISTORY_FILE" 2>/dev/null || return 0
    _lines="$(wc -l < "$HISTORY_FILE" 2>/dev/null | tr -d ' ')"
    case "$_lines" in
        ''|*[!0-9]*) ;;
        *)
            if [ "$_lines" -gt 60 ]; then
                tail -n 60 "$HISTORY_FILE" > "$HISTORY_FILE.tmp" 2>/dev/null && \
                    mv "$HISTORY_FILE.tmp" "$HISTORY_FILE" 2>/dev/null || true
            fi
            ;;
    esac
}

# --- HyperOS (CN) specific ---------------------------------------------
# Background: on China HyperOS, Greezer freezes the GMS uid shortly after the
# screen goes off, which drops the FCM socket. Greezer skips packages listed in
# Settings.System MILLET_NO_RESTRICT_APP (comma separated) and, on HyperOS 4,
# in com.miui.game.allowlist (underscore separated). PowerKeeper rewrites the
# MILLET list on app install/update, so it has to be patrolled.

c_rom_info() {
    _ROM_REGION="$(getprop ro.miui.region 2>/dev/null)"
    [ -n "$_ROM_REGION" ] || _ROM_REGION="unknown"
    _ROM_OS="$(getprop ro.mi.os.version.name 2>/dev/null)"
    [ -n "$_ROM_OS" ] || _ROM_OS="$(getprop ro.miui.ui.version.name 2>/dev/null)"
    [ -n "$_ROM_OS" ] || _ROM_OS="unknown"
    _ROM_INC="$(getprop ro.mi.os.version.incremental 2>/dev/null)"
    [ -n "$_ROM_INC" ] || _ROM_INC="$(getprop ro.build.version.incremental 2>/dev/null)"
}

_c_sys_get() {
    _sv="$(settings get system "$1" 2>/dev/null)"
    [ "$_sv" = "null" ] && _sv=""
    printf '%s' "$_sv"
}

# Settings.System writes from shell can be refused on Android 16+ until the
# shell package holds WRITE_SETTINGS. Grant it only after a write was refused.
_c_sys_put() {
    settings put system "$1" "$2" >/dev/null 2>&1
    [ "$(_c_sys_get "$1")" = "$2" ] && return 0
    appops set com.android.shell WRITE_SETTINGS allow >/dev/null 2>&1
    pm grant com.android.shell android.permission.WRITE_SETTINGS >/dev/null 2>&1
    settings put system "$1" "$2" >/dev/null 2>&1
    [ "$(_c_sys_get "$1")" = "$2" ]
}

# MILLET list -> one trimmed package per line.
_c_millet_entries() {
    printf '%s' "$1" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$'
}

c_millet_has_gms() { _c_millet_entries "$(_c_sys_get "$MILLET_KEY")" | grep -qx "$GMS"; }

c_millet_count() {
    _mc="$(_c_millet_entries "$(_c_sys_get "$MILLET_KEY")" | wc -l | tr -d ' ')"
    case "$_mc" in ''|*[!0-9]*) echo 0 ;; *) echo "$_mc" ;; esac
}

# Append GMS without dropping existing entries. A read taken while
# PowerKeeper rebuilds the list can come back empty; never write GMS alone
# over an empty read unless a cached copy of the list exists.
c_millet_add_gms() {
    _cur=""
    _i=0
    while [ "$_i" -lt 3 ]; do
        _cur="$(_c_sys_get "$MILLET_KEY")"
        [ -n "$(_c_millet_entries "$_cur")" ] && break
        _i=$((_i + 1))
        sleep 1
    done
    if [ -z "$(_c_millet_entries "$_cur")" ]; then
        if [ -s "$MILLET_CACHE" ]; then
            _cur="$(cat "$MILLET_CACHE" 2>/dev/null)"
        elif [ -f "$CONFIG_DIR/allow_empty_millet" ]; then
            _cur=""
        else
            c_msg "[!] $MILLET_KEY が空で読めました（PowerKeeper の再構築中の可能性）。消さないよう書き込みを見送ります（本当に空なら config/allow_empty_millet を作成）" \
                  "[!] 读取到的 $MILLET_KEY 为空（可能是 PowerKeeper 正在重建列表）。为避免清空原有条目已跳过写入（若确认本身为空，请创建 config/allow_empty_millet）"
            return 1
        fi
    fi
    _list="$(_c_millet_entries "$_cur" | grep -vx "$GMS" | tr '\n' ',' | sed 's/,$//; s/,/, /g')"
    if [ -n "$_list" ]; then _new="$_list, $GMS"; else _new="$GMS"; fi
    c_spend || return 1
    _c_sys_put "$MILLET_KEY" "$_new" || return 1
    c_millet_has_gms
}

# Remember the last good list so an empty read never wipes it.
c_millet_cache() {
    _cv="$(_c_sys_get "$MILLET_KEY")"
    [ -n "$(_c_millet_entries "$_cv")" ] || return 0
    mkdir -p "$STATE_DIR" 2>/dev/null || return 0
    printf '%s' "$_cv" > "$MILLET_CACHE" 2>/dev/null || true
}

c_game_has_gms() { _c_sys_get "$GAME_KEY" | tr '_' '\n' | grep -qx "$GMS"; }

# Night protection owns the GMS entry only when GMS was absent the first
# time the option was turned on; that is recorded before any write.
GAME_OWNED="$STATE_DIR/game_owned"
GAME_SEEN="$STATE_DIR/game_seen"

c_game_add_gms() {
    if [ ! -f "$GAME_SEEN" ]; then
        mkdir -p "$STATE_DIR" 2>/dev/null
        c_game_has_gms && echo pre > "$GAME_SEEN" || { echo ours > "$GAME_SEEN"; : > "$GAME_OWNED"; }
    fi
    _gcur="$(_c_sys_get "$GAME_KEY" | sed 's/_*$//')"
    if [ -n "$_gcur" ]; then _gnew="${_gcur}_$GMS"; else _gnew="$GMS"; fi
    c_spend || return 1
    _c_sys_put "$GAME_KEY" "$_gnew" || return 1
    c_game_has_gms
}

# A same-value write does not notify Xiaomi's observer, so the first enable
# toggles a trailing "_" (ignored by the framework's split) to force a reload.
c_game_signal_reload() {
    _gr="$(_c_sys_get "$GAME_KEY")"
    case "$_gr" in *"$GMS"*) ;; *) return 1 ;; esac
    case "$_gr" in *_) _gr2="${_gr%_}" ;; *) _gr2="${_gr}_" ;; esac
    c_spend || return 1
    _c_sys_put "$GAME_KEY" "$_gr2"
}

# Turning night protection off removes GMS only if this module added it;
# other entries stay. An empty value is written instead of deleting the key.
c_game_cleanup() {
    [ -f "$GAME_OWNED" ] || { rm -f "$GAME_SEEN"; return 0; }
    _gc="$(_c_sys_get "$GAME_KEY" | tr '_' '\n' | grep -v '^$' | grep -vx "$GMS" | tr '\n' '_' | sed 's/_$//')"
    c_spend || return 1
    settings put system "$GAME_KEY" "$_gc" >/dev/null 2>&1
    c_game_has_gms && return 1
    rm -f "$GAME_OWNED" "$GAME_SEEN" "$STATE_DIR/game_reload_done"
    return 0
}

c_greezer_available() { service check greezer 2>/dev/null | grep -q ': found'; }

# Prints true / false / null (null = this build does not report it).
c_greezer_limiter() {
    _gl="$(dumpsys greezer 2>/dev/null | grep -m 1 'mGmsLimitEnabled')"
    case "$_gl" in
        *true*) echo "true" ;;
        *false*) echo "false" ;;
        *) echo "null" ;;
    esac
}

# Disable the explicit GMS limiter (volatile, resets on reboot) and put GMS
# back on Greezer's ordinary allowlist.
c_greezer_relax() {
    c_greezer_available || return 1
    c_spend || return 1
    dumpsys greezer IM GMS disable >/dev/null 2>&1
    dumpsys greezer LM add "$GMS" >/dev/null 2>&1
    [ "$(c_greezer_limiter)" != "true" ]
}

c_gms_uid() {
    pm list packages -U "$GMS" 2>/dev/null | grep -m 1 "package:$GMS " | sed -n 's/.*uid:\([0-9][0-9]*\).*/\1/p'
}

# Number of GMS freeze records in Greezer's log (cumulative history kept on
# the device, not a per-boot counter). -1 = not available.
c_gms_freeze_count() {
    _uid="$(c_gms_uid)"
    [ -n "$_uid" ] || { echo -1; return; }
    c_greezer_available || { echo -1; return; }
    _fc="$(dumpsys greezer 2>/dev/null | grep -c "FZ uid = $_uid ")"
    case "$_fc" in ''|*[!0-9]*) echo -1 ;; *) echo "$_fc" ;; esac
}

# FCM socket on ports 5228-5230 (hex 146C-146E), state 01 = ESTABLISHED.
# Prints true / false / null (null = /proc/net not readable).
c_fcm_socket() {
    _tf="$(c_tmp tcp.txt)"
    cat /proc/net/tcp /proc/net/tcp6 > "$_tf" 2>/dev/null
    if [ ! -s "$_tf" ]; then rm -f "$_tf"; echo "null"; return; fi
    if awk '{print $3, $4}' "$_tf" | grep -Eq ':146[CDE] 01$'; then
        echo "true"
    else
        echo "false"
    fi
    rm -f "$_tf" 2>/dev/null
}

# Thaw GMS if Greezer froze it (MiPush allowlist refresh receiver thaws the
# target uid first; option -1 changes no MiPush membership), then ask GMS to
# reconnect its FCM socket.
c_thaw_reconnect() {
    am broadcast -a com.xiaomi.mipush.REFRESH_WHITE_LIST_ACTION -p android --es pkgName "$GMS" --ei option -1 >/dev/null 2>&1
    am broadcast -a com.google.android.intent.action.GCM_RECONNECT -p "$GMS" >/dev/null 2>&1
    # GTALK/MCS heartbeat kick to GMS and, when present, the legacy GSF.
    for _hp in "$GMS" com.google.android.gsf; do
        [ "$_hp" = "$GMS" ] || c_pkg_installed "$_hp" || continue
        am broadcast -a com.google.android.intent.action.GTALK_HEARTBEAT -p "$_hp" >/dev/null 2>&1
        [ "$_hp" = "$GMS" ] || am broadcast -a com.google.android.intent.action.MCS_HEARTBEAT -p "$_hp" >/dev/null 2>&1
    done
    return 0
}

# MIUI autostart app-op 10008 (enforcement) and 10053 (UI switch, absent on
# some builds). Prints allow / ignore / deny / ask / unknown.
c_autostart_state() {
    _as="$(cmd appops get "$1" 10008 2>/dev/null | sed -n 's/.*MIUIOP(10008):[[:space:]]*\([a-z]*\).*/\1/p' | head -n 1)"
    [ -n "$_as" ] || _as="unknown"
    echo "$_as"
}

# Combined view of op 10008 (enforced) and 10053 (the Settings switch):
# enabled / partial / disabled / unknown.
c_autostart_view() {
    _a1="$(c_autostart_state "$1")"
    _a2="$(cmd appops get "$1" 10053 2>/dev/null | sed -n 's/.*MIUIOP(10053):[[:space:]]*\([a-z]*\).*/\1/p' | head -n 1)"
    if [ "$_a1" = "unknown" ]; then echo unknown; return; fi
    if [ "$_a1" = "allow" ]; then
        case "$_a2" in ''|allow) echo enabled ;; *) echo partial ;; esac
    else
        case "$_a2" in allow) echo partial ;; *) echo disabled ;; esac
    fi
}

c_autostart_allow() {
    c_spend || return 1
    cmd appops set --user 0 "$1" 10008 allow >/dev/null 2>&1
    cmd appops set --user 0 "$1" 10053 allow >/dev/null 2>&1 || true
    [ "$(c_autostart_view "$1")" = "enabled" ]
}

c_whitelisted() {
    dumpsys deviceidle whitelist 2>/dev/null | grep -Fq ",$1,"
}

c_whitelist_add() {
    c_spend || return 1
    cmd deviceidle whitelist "+$1" >/dev/null 2>&1
}

c_bucket() {
    _b="$(am get-standby-bucket "$1" 2>/dev/null | grep -o '[0-9][0-9]*' | tail -n 1)"
    case "$_b" in ''|*[!0-9]*) echo -1 ;; *) echo "$_b" ;; esac
}

c_bucket_label() {
    case "$1" in
        5) echo "exempted" ;;
        10) echo "active" ;;
        20) echo "working_set" ;;
        30) echo "frequent" ;;
        40) echo "rare" ;;
        45) echo "never" ;;
        50) echo "restricted" ;;
        *) echo "unknown($1)" ;;
    esac
}

c_bucket_ok() { [ "$1" = "5" ] || [ "$1" = "10" ]; }

c_bucket_pin_active() {
    c_spend || return 1
    am set-standby-bucket "$1" active >/dev/null 2>&1
    [ "$(c_bucket "$1")" = "10" ]
}


# ---------------------------------------------------------------- options
# config/opt_<name> holds "on" or "off". Defaults: aurogon=on, night=on,
# conn=off, bgops=on. config/watch_interval: 30, 60 (default) or 120.
c_opt() {
    _ov=""
    [ -f "$CONFIG_DIR/opt_$1" ] && _ov="$(tr -dc 'a-z' < "$CONFIG_DIR/opt_$1" 2>/dev/null)"
    case "$_ov" in
        on) return 0 ;;
        off) return 1 ;;
    esac
    case "$1" in aurogon|night|bgops) return 0 ;; *) return 1 ;; esac
}

c_watch_interval() {
    _wi=60
    [ -f "$CONFIG_DIR/watch_interval" ] && _wi="$(tr -dc '0-9' < "$CONFIG_DIR/watch_interval" 2>/dev/null)"
    case "$_wi" in 30|60|120) echo "$_wi" ;; *) echo 60 ;; esac
}

# --------------------------------------------------------------- language
# config/lang holds "auto" (default), "ja", or "zh-CN".
# HYPEROS_FCM_LANG overrides the active language for a single run.
c_lang_norm() {
    case "$1" in
        [zZ][hH]|[zZ][hH][-_]*) echo "zh-CN" ;;
        [jJ][aA]|[jJ][aA][-_]*|[jJ][pP]) echo "ja" ;;
        [aA][uU][tT][oO]) echo "auto" ;;
        *) echo "" ;;
    esac
}

c_lang_setting() {
    _ls="auto"
    if [ -f "$CONFIG_DIR/lang" ]; then
        _lr="$(tr -dc 'A-Za-z0-9_-' < "$CONFIG_DIR/lang" 2>/dev/null)"
        _ln="$(c_lang_norm "$_lr")"
        [ -n "$_ln" ] && _ls="$_ln"
    fi
    echo "$_ls"
}

_c_detect_sys_lang() {
    _dl=""
    if command -v getprop >/dev/null 2>&1; then
        for _dp in persist.sys.locale ro.product.locale persist.sys.language ro.product.locale.language; do
            _dl="$(getprop "$_dp" 2>/dev/null)"
            [ -n "$_dl" ] && break
        done
    fi
    [ -n "$_dl" ] || _dl="${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}"
    case "$_dl" in
        [zZ][hH]*) echo "zh-CN" ;;
        *) echo "ja" ;;
    esac
}

c_lang_refresh() {
    _le="$(c_lang_norm "${HYPEROS_FCM_LANG:-}")"
    if [ -n "$_le" ] && [ "$_le" != "auto" ]; then
        _C_LANG="$_le"
        return
    fi
    _ls="$(c_lang_setting)"
    if [ "$_ls" = "auto" ]; then
        _C_LANG="$(_c_detect_sys_lang)"
    else
        _C_LANG="$_ls"
    fi
}

c_lang() {
    [ -n "${_C_LANG:-}" ] || c_lang_refresh
    echo "$_C_LANG"
}

c_t() {
    [ -n "${_C_LANG:-}" ] || c_lang_refresh
    if [ "$_C_LANG" = "zh-CN" ]; then
        echo "$2"
    else
        echo "$1"
    fi
}

c_msg() {
    [ -n "${_C_LANG:-}" ] || c_lang_refresh
    if [ "$_C_LANG" = "zh-CN" ]; then
        echo "$2"
    else
        echo "$1"
    fi
}

# ---------------------------------------------------------------- Aurogon
# Settings.Global aurogon_enable is Xiaomi's cloud broadcast-control rule
# list: sections split by ";", tokens by "#", first token
# "broadcastctrl:true|false", then "pkg/action1,action2" or "pkg/ALL".
# This module keeps one section of its own, marked by AUR_MARKER, and only
# lists targets whose FCM RECEIVE broadcast is not already allowed by the
# other sections. "broadcastctrl:false" (control disabled) is never overridden.
AUR_KEY="aurogon_enable"
AUR_FCM="com.google.android.c2dm.intent.RECEIVE"
AUR_MARKER="kabukabu.hyperosfcm/__HYPEROS_FCM_AUROGON__"

_c_glob_get() {
    _gv="$(settings get global "$1" 2>/dev/null)"
    [ "$_gv" = "null" ] && _gv=""
    printf '%s' "$_gv"
}

# stdin: raw value; $1: space separated packages. Prints the merged value.
_c_aurogon_merge() {
    awk -v pk="$1" -v marker="$AUR_MARKER" -v fcm="$AUR_FCM" '
    { raw = raw (NR > 1 ? "\n" : "") $0 }
    END {
        n = split(raw, sec, ";"); out = ""; enabled = 1
        for (i = 1; i <= n; i++) {
            if (sec[i] == "") continue
            if (index(sec[i], marker) > 0) continue
            out = out (out == "" ? "" : ";") sec[i]
            m = split(sec[i], t, "#")
            if (t[1] !~ /^broadcastctrl:/) continue
            if (t[1] ~ /false/) enabled = 0; else if (t[1] ~ /true/) enabled = 1
            for (k = 2; k <= m; k++) {
                s = index(t[k], "/"); if (s < 2) continue
                act[substr(t[k], 1, s - 1)] = substr(t[k], s + 1)
            }
        }
        if (!enabled) { print out; exit }
        np = split(pk, p, " "); tok = ""
        for (i = 1; i <= np; i++) {
            if (p[i] == "") continue
            a = act[p[i]]
            if (a == "ALL") continue
            if (index("," a ",", "," fcm ",") > 0) continue
            tok = tok "#" p[i] "/" (a == "" ? fcm : a "," fcm)
        }
        if (tok != "") out = out (out == "" ? "" : ";") "broadcastctrl:true#" marker tok
        print out
    }'
}

# Prints yes when every package can receive the FCM broadcast.
_c_aurogon_ok() {
    awk -v pk="$1" -v fcm="$AUR_FCM" '
    { raw = raw $0 }
    END {
        n = split(raw, sec, ";"); enabled = 1
        for (i = 1; i <= n; i++) {
            m = split(sec[i], t, "#")
            if (t[1] !~ /^broadcastctrl:/) continue
            if (t[1] ~ /false/) enabled = 0; else if (t[1] ~ /true/) enabled = 1
            for (k = 2; k <= m; k++) {
                s = index(t[k], "/"); if (s < 2) continue
                act[substr(t[k], 1, s - 1)] = substr(t[k], s + 1)
            }
        }
        if (!enabled) { print "yes"; exit }
        np = split(pk, p, " ")
        for (i = 1; i <= np; i++) {
            if (p[i] == "") continue
            a = act[p[i]]
            if (a != "ALL" && index("," a ",", "," fcm ",") == 0) { print "no"; exit }
        }
        print "yes"
    }'
}

c_aurogon_targets() {
    for _ap in $(c_load_targets); do
        [ "$_ap" = "$GMS" ] && continue
        c_pkg_installed "$_ap" && printf '%s ' "$_ap"
    done
}

# Prints yes / no / na (na = no targets besides GMS).
c_aurogon_state() {
    _apk="$(c_aurogon_targets)"
    [ -n "$_apk" ] || { echo na; return; }
    _c_glob_get "$AUR_KEY" | _c_aurogon_ok "$_apk"
}

c_aurogon_apply() {
    _apk="$(c_aurogon_targets)"
    _araw="$(_c_glob_get "$AUR_KEY")"
    _anew="$(printf '%s' "$_araw" | _c_aurogon_merge "$_apk")"
    [ "$_anew" = "$_araw" ] && return 0
    [ "$(_c_glob_get "$AUR_KEY")" = "$_araw" ] || return 1
    c_spend || return 1
    settings put global "$AUR_KEY" "$_anew" >/dev/null 2>&1
    [ "$(_c_glob_get "$AUR_KEY")" = "$_anew" ]
}

# Remove only this module's section.
c_aurogon_remove() {
    _araw="$(_c_glob_get "$AUR_KEY")"
    case "$_araw" in *"$AUR_MARKER"*) ;; *) return 0 ;; esac
    _anew="$(printf '%s' "$_araw" | _c_aurogon_merge "")"
    c_spend || return 1
    settings put global "$AUR_KEY" "$_anew" >/dev/null 2>&1
    case "$(_c_glob_get "$AUR_KEY")" in *"$AUR_MARKER"*) return 1 ;; esac
    return 0
}

# ---------------------------------------------------- background app-ops
c_bgops_blocked() {
    c_probe_appops "$1"
    case "$_OP_BG$_OP_ANYBG" in *ignore*|*deny*) return 0 ;; esac
    return 1
}

c_bgops_allow() {
    c_spend || return 1
    cmd appops set --user 0 "$1" RUN_IN_BACKGROUND allow >/dev/null 2>&1
    cmd appops set --user 0 "$1" RUN_ANY_IN_BACKGROUND allow >/dev/null 2>&1
    ! c_bgops_blocked "$1"
}

# ------------------------------------------------------ FCM app scanner
# Third-party packages that declare an FCM/GCM receiver or service.
c_scan_fcm_apps() {
    {
        cmd package query-receivers --brief -a com.google.android.c2dm.intent.RECEIVE 2>/dev/null
        cmd package query-services --brief -a com.google.firebase.MESSAGING_EVENT 2>/dev/null
    } | sed -n 's#^[[:space:]]*\([A-Za-z][A-Za-z0-9_.]*\)/.*#\1#p' | sort -u > "$STATE_DIR/scan.tmp" 2>/dev/null
    pm list packages -3 2>/dev/null | sed 's/^package://' | sort -u > "$STATE_DIR/scan3.tmp" 2>/dev/null
    comm -12 "$STATE_DIR/scan.tmp" "$STATE_DIR/scan3.tmp" 2>/dev/null || \
        grep -Fxf "$STATE_DIR/scan3.tmp" "$STATE_DIR/scan.tmp" 2>/dev/null
    rm -f "$STATE_DIR/scan.tmp" "$STATE_DIR/scan3.tmp"
}

# --- Network reachability of the FCM server --------------------------
# Sets _NET_DNS (resolved address or "") and _NET_TCP (true/false/null).
# Runs as the shell uid, so a per-app firewall on GMS is not reflected.
c_net_probe() {
    _NET_DNS="$(ping -c 1 -W 2 mtalk.google.com 2>/dev/null | sed -n '1s/^PING [^(]*(\([^)]*\)).*/\1/p')"
    if ! command -v nc >/dev/null 2>&1 || ! command -v timeout >/dev/null 2>&1; then
        _NET_TCP="null"; return
    fi
    printf '' | timeout 5 nc -w 3 mtalk.google.com 5228 >/dev/null 2>&1
    case "$?" in
        0|124) _NET_TCP="true" ;;
        *) _NET_TCP="false" ;;
    esac
}

# Network policy for the GMS uid: prints "blocked" when netpolicy reports a
# block reason other than none, "ok" when it reports none, "na" otherwise.
c_gms_netpolicy() {
    _uid="$(cmd package list packages -U "$GMS" 2>/dev/null | sed -n "s/^package:$GMS uid:\([0-9][0-9]*\).*/\1/p" | head -n 1)"
    [ -n "$_uid" ] || { echo na; return; }
    _nf="$(c_tmp netpolicy.txt)"
    dumpsys netpolicy > "$_nf" 2>/dev/null
    _bl="$(grep -E "(UID|uid)[=: ]+$_uid[^0-9]" "$_nf" | grep -i 'blocked' | head -n 1)"
    rm -f "$_nf" 2>/dev/null
    case "$_bl" in
        '') echo na ;;
        *'blocked_reasons=none'*|*'blockedReasons=none'*|*'blocked=false'*) echo ok ;;
        *) echo blocked ;;
    esac
}

# Force GMS to re-evaluate its MCS connection by toggling airplane mode for a
# few seconds. A network change resets GCM's reconnect backoff, which the
# GCM_RECONNECT/heartbeat broadcasts do not. Explicit user action only.
c_net_bounce() {
    _ap="$(settings get global airplane_mode_on 2>/dev/null)"
    if [ "$_ap" = "1" ]; then
        c_msg "[i] 機内モードがオンなので切り替えません" "[i] 飞行模式已开启，跳过切换"
        return 1
    fi
    cmd connectivity airplane-mode enable >/dev/null 2>&1 || return 1
    sleep 3
    cmd connectivity airplane-mode disable >/dev/null 2>&1
    # If the disable failed, leave nothing on.
    [ "$(settings get global airplane_mode_on 2>/dev/null)" = "1" ] && cmd connectivity airplane-mode disable >/dev/null 2>&1
    return 0
}
