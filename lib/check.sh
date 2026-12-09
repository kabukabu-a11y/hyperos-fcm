#!/system/bin/sh
# HyperOS-FCM check: read-only health report for GMS + configured targets.
# Prints a human report and a final one-line JSON, and persists state/.

export MODDIR="${MODDIR:-$(cd "$(dirname "$0")/.." && pwd)}"
. "$MODDIR/lib/core.sh" || exit 1

c_identity_guard || exit 1
mkdir -p "$STATE_DIR" 2>/dev/null || exit 1

_src="${CHECK_SRC:-manual}"
_ts="$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
_bc="$(c_boot_count)"
c_rom_info
c_millet_cache
_j_millet=false; c_millet_has_gms && _j_millet=true
_j_millet_n="$(c_millet_count)"
_j_game=false; c_game_has_gms && _j_game=true
_j_aur="$(c_aurogon_state)"
_o_night=false; c_opt night && _o_night=true
_o_aur=false; c_opt aurogon && _o_aur=true
_o_conn=false; c_opt conn && _o_conn=true
_o_bg=false; c_opt bgops && _o_bg=true
_o_wi="$(c_watch_interval)"
_j_greezer=false; c_greezer_available && _j_greezer=true
_j_limiter="null"; [ "$_j_greezer" = "true" ] && _j_limiter="$(c_greezer_limiter)"
_j_freeze="$(c_gms_freeze_count)"
_j_sock="$(c_fcm_socket)"
c_probe_mcs
_dyn_recv="$(c_gms_dyn_receivers)"
c_net_probe
_j_np="$(c_gms_netpolicy)"

_j_targets=""
_j_first=1
_j_gms_stopped=false
_issues=""
_add_issue() {
    [ -n "$_issues" ] && _issues="$_issues,"
    _issues="$_issues\"$(c_json_esc "$1")\""
}

c_head "HyperOS-FCM 診断 (check)"
echo "ts=$_ts · boot_count=$_bc · ROM=$_ROM_OS ($_ROM_INC) · region=$_ROM_REGION"
if [ "$_ROM_REGION" != "CN" ]; then
    echo "[!] 中国版 HyperOS ではない可能性があります（ro.miui.region=$_ROM_REGION）"
fi
if [ "$_j_millet" = "true" ]; then
    echo "[o] Greezer 免除 ($MILLET_KEY) : GMS 登録済み（全 $_j_millet_n 件）"
else
    echo "[x] Greezer 免除 ($MILLET_KEY) : GMS 未登録（画面オフで GMS が凍結されます）"
    _add_issue "millet_no_gms"
fi
if [ "$_o_night" = "true" ]; then
    if [ "$_j_game" = "true" ]; then
        echo "[o] 夜間保護 ($GAME_KEY) : GMS 登録済み"
    else
        echo "[!] 夜間保護 ($GAME_KEY) : GMS 未登録"
        _add_issue "game_no_gms"
    fi
else
    echo "[i] 夜間保護 ($GAME_KEY) : オフ"
fi
case "$_j_aur" in
    yes) echo "[o] Aurogon 放送制御 : 対象アプリの FCM 受信は許可" ;;
    na)  echo "[i] Aurogon 放送制御 : GMS 以外の対象なし" ;;
    *)
        if [ "$_o_aur" = "true" ]; then
            echo "[x] Aurogon 放送制御 : FCM 受信が制限される対象あり"; _add_issue "aurogon_blocked"
        else
            echo "[!] Aurogon 放送制御 : FCM 受信が制限される対象あり（保護オフ）"
        fi ;;
esac
echo "[i] オプション : 夜間保護=$_o_night · Aurogon=$_o_aur · 接続保護=$_o_conn · BG許可=$_o_bg · 監視間隔=${_o_wi}s"
if [ "$_j_greezer" = "true" ]; then
    case "$_j_limiter" in
        false) echo "[o] Greezer GMS リミッター : 無効" ;;
        true)  echo "[x] Greezer GMS リミッター : 有効（再起動で戻るので fix で無効化）"; _add_issue "gms_limiter_on" ;;
        *)     echo "[i] Greezer GMS リミッター : この版は状態を表示しない" ;;
    esac
    [ "$_j_freeze" -ge 0 ] 2>/dev/null && echo "[i] Greezer の GMS 凍結記録 : $_j_freeze 件（端末に残る累計。直後に増えていなければ OK）"
else
    echo "[i] greezer サービスなし"
fi
case "$_j_sock" in
    true)  echo "[o] FCM ソケット (5228-5230) : ESTABLISHED" ;;
    false) echo "[x] FCM ソケット (5228-5230) : 確立なし"; _add_issue "no_fcm_socket" ;;
    *)     echo "[i] FCM ソケット : /proc/net を読めず確認不可" ;;
esac

if [ "$_GCM_ALIVE" = "true" ]; then
    echo "[o] GcmService : 稼働中 (pid=$_GCM_PID)"
else
    echo "[x] GcmService : 応答なし（プッシュ経路が落ちている可能性）"
    _add_issue "gcm_down"
fi
case "$_MCS_CONN" in
    true) echo "[o] MCS 接続   : Connected" ;;
    false)
        echo "[x] MCS 接続   : Not connected${_MCS_ALARM:+ · 再接続=$_MCS_ALARM}"
        [ -n "$_MCS_ERR" ] && echo "    - 直近エラー: $_MCS_ERR"
        [ -n "$_MCS_LATE" ] && echo "    - アラーム遅延: $_MCS_LATE"
        _add_issue "mcs_disconnected"
        ;;
    *) echo "[!] MCS 接続   : 状態不明" ;;
esac
case "$_NET_TCP" in
    true)  echo "[o] mtalk.google.com:5228 : 到達可${_NET_DNS:+ ($_NET_DNS)}（shell から。GMS 個別のファイアウォールは反映されない）" ;;
    false)
        if [ -z "$_NET_DNS" ]; then
            echo "[x] mtalk.google.com : 名前解決できず（DNS / プライベート DNS / VPN を確認）"
        else
            echo "[x] mtalk.google.com:5228 ($_NET_DNS) : 接続できず（回線・VPN・ファイアウォールが 5228 を塞いでいる可能性）"
        fi
        _add_issue "mtalk_unreachable" ;;
    *) echo "[i] mtalk.google.com:5228 : nc/timeout が無く確認不可${_NET_DNS:+（DNS=$_NET_DNS）}" ;;
esac
case "$_j_np" in
    ok)      echo "[o] GMS の通信制限 (netpolicy) : なし" ;;
    blocked) echo "[x] GMS の通信制限 (netpolicy) : 制限あり（設定 → アプリ → Google Play 開発者サービス → 通信/データ使用を許可）"; _add_issue "gms_net_blocked" ;;
    *)       echo "[i] GMS の通信制限 (netpolicy) : この OS では判定不可" ;;
esac
if [ "$_dyn_recv" = "-1" ]; then
    echo "[!] GMS 動的レシーバー数 : 取得不可（OSのdumpsys形式が未対応の可能性）"
elif [ "$_dyn_recv" = "0" ]; then
    echo "[!] GMS 動的レシーバー数 : 0件（dumpsys出力からの推定値）"
    _add_issue "dyn_recv=0"
else
    echo "[o] GMS 動的レシーバー数 : $_dyn_recv件（dumpsys出力からの推定値）"
fi

for pkg in $(c_load_targets); do
    if ! c_pkg_installed "$pkg"; then
        echo "[!] $pkg : 未インストール"
        _st_json='"missing"'; _wl_json=false; _bk=-1
        _np="na"; _on="default"; _ob="default"; _oa="default"; _as="na"
        _add_issue "missing:$pkg"
    else
        c_probe_pkg_dump "$pkg"
        c_probe_appops "$pkg"
        _st_json="$_PROBE_STOPPED"
        _np="$_PROBE_NOTIF_PERM"
        _on="$_OP_NOTIF"; _ob="$_OP_BG"; _oa="$_OP_ANYBG"
        if [ "$_PROBE_STOPPED" = "true" ]; then
            echo "[x] $pkg : stopped=true（放送を受け取れません）"
            [ "$pkg" = "$GMS" ] && _j_gms_stopped=true
            _add_issue "stopped:$pkg"
        else
            echo "[o] $pkg : stopped=false"
        fi
        if c_whitelisted "$pkg"; then
            _wl_json=true
        else
            _wl_json=false
            echo "    - Doze ホワイトリスト未登録"
            _add_issue "no_wl:$pkg"
        fi
        _as="na"
        if [ "$pkg" != "$GMS" ]; then
            _as="$(c_autostart_view "$pkg")"
            case "$_as" in
                enabled|unknown) ;;
                partial) echo "    - MIUI 自動起動: 一部のみ許可（op 10008/10053 が不一致）"; _add_issue "autostart:$pkg=partial" ;;
                *) echo "    - MIUI 自動起動: 無効"; _add_issue "autostart:$pkg=disabled" ;;
            esac
        fi
        _bk="$(c_bucket "$pkg")"
        if ! c_bucket_ok "$_bk" && [ "$_bk" != "-1" ]; then
            echo "    - スタンバイバケット: $(c_bucket_label "$_bk")（active/exempted ではない）"
            _add_issue "bucket:$pkg=$_bk"
        fi
        if [ "$_np" = "denied" ] || [ "$_on" = "ignore" ] || [ "$_on" = "deny" ]; then
            echo "    [!] 通知権限に制限あり (permission=$_np, appop=$_on)"
            _add_issue "notif_blocked:$pkg"
        fi
        if [ "$_ob" = "ignore" ] || [ "$_ob" = "deny" ] || [ "$_oa" = "ignore" ] || [ "$_oa" = "deny" ]; then
            echo "    [!] バックグラウンド実行制限あり (RUN_IN_BACKGROUND=$_ob, RUN_ANY_IN_BACKGROUND=$_oa)"
            _add_issue "bg_blocked:$pkg"
        fi
    fi
    [ "$_j_first" = "1" ] || _j_targets="$_j_targets,"
    _j_first=0
    _j_targets="$_j_targets{\"pkg\":\"$(c_json_esc "$pkg")\",\"stopped\":$_st_json,\"whitelisted\":$_wl_json,\"bucket\":$_bk,\"notif_perm\":\"$(c_json_esc "$_np")\",\"op_notif\":\"$(c_json_esc "$_on")\",\"op_bg\":\"$(c_json_esc "$_ob")\",\"op_any_bg\":\"$(c_json_esc "$_oa")\",\"autostart\":\"$(c_json_esc "$_as")\"}"
done

_last_hb="null"
if [ -f "$LAST_HB_FILE" ]; then
    _hb_line="$(head -n 1 "$LAST_HB_FILE" 2>/dev/null)"
    case "$_hb_line" in \{*\}) _last_hb="$_hb_line" ;; esac
fi

_json="{\"schema\":4,\"ts\":\"$(c_json_esc "$_ts")\",\"src\":\"$(c_json_esc "$_src")\",\"boot_count\":$_bc,\"rom\":\"$(c_json_esc "$_ROM_OS")\",\"region\":\"$(c_json_esc "$_ROM_REGION")\",\"millet_gms\":$_j_millet,\"millet_count\":$_j_millet_n,\"game_gms\":$_j_game,\"aurogon\":\"$_j_aur\",\"opts\":{\"night\":$_o_night,\"aurogon\":$_o_aur,\"conn\":$_o_conn,\"bgops\":$_o_bg,\"watch\":$_o_wi},\"greezer\":$_j_greezer,\"gms_limiter\":$_j_limiter,\"gms_freeze_records\":$_j_freeze,\"fcm_socket\":$_j_sock,\"gms_stopped\":$_j_gms_stopped,\"gcm_alive\":$_GCM_ALIVE,\"gcm_pid\":$_GCM_PID,\"dyn_receivers\":$_dyn_recv,\"mtalk_tcp\":$_NET_TCP,\"mtalk_dns\":\"$(c_json_esc "$_NET_DNS")\",\"gms_netpolicy\":\"$_j_np\",\"mcs_connected\":$_MCS_CONN,\"mcs_alarm\":\"$(c_json_esc "$_MCS_ALARM")\",\"mcs_err\":\"$(c_json_esc "$_MCS_ERR")\",\"mcs_late\":\"$(c_json_esc "$_MCS_LATE")\",\"last_hb\":$_last_hb,\"issues\":[$_issues],\"targets\":[$_j_targets]}"
echo "JSON: $_json"
printf '%s\n' "$_json" > "$STATE_DIR/last-check.json"

# Keep every manual/action/fix check. The patrol loop records only changed
# states; this prevents a persistent problem from filling history every 15m.
_sig="$_j_millet|$_j_game|$_j_aur|$_j_limiter|$_j_sock|$_GCM_ALIVE|$_MCS_CONN|$_dyn_recv|$_issues|$_j_targets"
_prev_sig=""
[ -f "$STATE_DIR/last_sig" ] && _prev_sig="$(cat "$STATE_DIR/last_sig" 2>/dev/null)"
printf '%s' "$_sig" > "$STATE_DIR/last_sig"
_log_hist=1
if [ "$_src" = "service_loop" ] && [ "$_sig" = "$_prev_sig" ]; then _log_hist=0; fi
if [ "$_log_hist" = "1" ]; then
    _h_line="{\"ts\":\"$(c_json_esc "$_ts")\",\"src\":\"$(c_json_esc "$_src")\",\"mcs_connected\":$_MCS_CONN,\"gcm_alive\":$_GCM_ALIVE,\"dyn_receivers\":$_dyn_recv,\"millet_gms\":$_j_millet,\"game_gms\":$_j_game,\"issues\":[$_issues],\"fixed\":0}"
    c_history_append "$_h_line"
fi
