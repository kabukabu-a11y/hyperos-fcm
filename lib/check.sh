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
_o_lang="$(c_lang_setting)"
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

c_head "$(c_t "HyperOS-FCM 診断 (check)" "HyperOS-FCM 诊断 (check)")"
echo "ts=$_ts · boot_count=$_bc · ROM=$_ROM_OS ($_ROM_INC) · region=$_ROM_REGION"
if [ "$_ROM_REGION" != "CN" ]; then
    c_msg "[!] 中国版 HyperOS ではない可能性があります（ro.miui.region=$_ROM_REGION）" \
          "[!] 当前系统可能不是国行 HyperOS（ro.miui.region=$_ROM_REGION）"
fi
if [ "$_j_millet" = "true" ]; then
    c_msg "[o] Greezer 免除 ($MILLET_KEY) : GMS 登録済み（全 $_j_millet_n 件）" \
          "[o] Greezer 冻结豁免 ($MILLET_KEY) : 已加入 GMS（共 $_j_millet_n 项）"
else
    c_msg "[x] Greezer 免除 ($MILLET_KEY) : GMS 未登録（画面オフで GMS が凍結されます）" \
          "[x] Greezer 冻结豁免 ($MILLET_KEY) : 未加入 GMS（息屏后 GMS 将被冻结）"
    _add_issue "millet_no_gms"
fi
if [ "$_o_night" = "true" ]; then
    if [ "$_j_game" = "true" ]; then
        c_msg "[o] 夜間保護 ($GAME_KEY) : GMS 登録済み" \
              "[o] 夜间保护 ($GAME_KEY) : 已加入 GMS"
    else
        c_msg "[!] 夜間保護 ($GAME_KEY) : GMS 未登録" \
              "[!] 夜间保护 ($GAME_KEY) : 未加入 GMS"
        _add_issue "game_no_gms"
    fi
else
    c_msg "[i] 夜間保護 ($GAME_KEY) : オフ" \
          "[i] 夜间保护 ($GAME_KEY) : 已关闭"
fi
case "$_j_aur" in
    yes) c_msg "[o] Aurogon 放送制御 : 対象アプリの FCM 受信は許可" \
               "[o] Aurogon 广播控制 : 目标应用已允许接收 FCM" ;;
    na)  c_msg "[i] Aurogon 放送制御 : GMS 以外の対象なし" \
               "[i] Aurogon 广播控制 : 除 GMS 外无其他守护目标" ;;
    *)
        if [ "$_o_aur" = "true" ]; then
            c_msg "[x] Aurogon 放送制御 : FCM 受信が制限される対象あり" \
                  "[x] Aurogon 广播控制 : 存在 FCM 接收受限的目标应用"
            _add_issue "aurogon_blocked"
        else
            c_msg "[!] Aurogon 放送制御 : FCM 受信が制限される対象あり（保護オフ）" \
                  "[!] Aurogon 广播控制 : 存在 FCM 接收受限的目标应用（保护已关闭）"
        fi ;;
esac
c_msg "[i] オプション : 夜間保護=$_o_night · Aurogon=$_o_aur · 接続保護=$_o_conn · BG許可=$_o_bg · 監視間隔=${_o_wi}s · 言語=$_o_lang" \
      "[i] 选项 : 夜间保护=$_o_night · Aurogon=$_o_aur · 连接保护=$_o_conn · 后台权限=$_o_bg · 监控间隔=${_o_wi}s · 语言=$_o_lang"
if [ "$_j_greezer" = "true" ]; then
    case "$_j_limiter" in
        false) c_msg "[o] Greezer GMS リミッター : 無効" \
                     "[o] Greezer GMS 限制器 : 已关闭" ;;
        true)  c_msg "[x] Greezer GMS リミッター : 有効（再起動で戻るので fix で無効化）" \
                     "[x] Greezer GMS 限制器 : 已开启（重启后会恢复，请运行 fix 关闭）"
               _add_issue "gms_limiter_on" ;;
        *)     c_msg "[i] Greezer GMS リミッター : この版は状態を表示しない" \
                     "[i] Greezer GMS 限制器 : 当前系统版本未显示状态" ;;
    esac
    [ "$_j_freeze" -ge 0 ] 2>/dev/null && c_msg "[i] Greezer の GMS 凍結記録 : $_j_freeze 件（端末に残る累計。直後に増えていなければ OK）" \
                                                "[i] Greezer 的 GMS 冻结记录 : $_j_freeze 条（设备累计历史，未继续增加即正常）"
else
    c_msg "[i] greezer サービスなし" "[i] 未检测到 greezer 服务"
fi
case "$_j_sock" in
    true)  c_msg "[o] FCM ソケット (5228-5230) : ESTABLISHED" \
                 "[o] FCM Socket (5228-5230) : ESTABLISHED" ;;
    false) c_msg "[x] FCM ソケット (5228-5230) : 確立なし" \
                 "[x] FCM Socket (5228-5230) : 未建立"
           _add_issue "no_fcm_socket" ;;
    *)     c_msg "[i] FCM ソケット : /proc/net を読めず確認不可" \
                 "[i] FCM Socket : 无法读取 /proc/net，无法确认" ;;
esac

if [ "$_GCM_ALIVE" = "true" ]; then
    c_msg "[o] GcmService : 稼働中 (pid=$_GCM_PID)" \
          "[o] GcmService : 运行中 (pid=$_GCM_PID)"
else
    c_msg "[x] GcmService : 応答なし（プッシュ経路が落ちている可能性）" \
          "[x] GcmService : 无响应（推送链路可能已中断）"
    _add_issue "gcm_down"
fi
case "$_MCS_CONN" in
    true) c_msg "[o] MCS 接続   : Connected" "[o] MCS 连接   : Connected" ;;
    false)
        c_msg "[x] MCS 接続   : Not connected${_MCS_ALARM:+ · 再接続=$_MCS_ALARM}" \
              "[x] MCS 连接   : Not connected${_MCS_ALARM:+ · 预计重连=$_MCS_ALARM}"
        [ -n "$_MCS_ERR" ] && c_msg "    - 直近エラー: $_MCS_ERR" "    - 最近错误: $_MCS_ERR"
        [ -n "$_MCS_LATE" ] && c_msg "    - アラーム遅延: $_MCS_LATE" "    - 闹钟延迟: $_MCS_LATE"
        _add_issue "mcs_disconnected"
        ;;
    *) c_msg "[!] MCS 接続   : 状態不明" "[!] MCS 连接   : 状态未知" ;;
esac
case "$_NET_TCP" in
    true)  c_msg "[o] mtalk.google.com:5228 : 到達可${_NET_DNS:+ ($_NET_DNS)}（shell から。GMS 個別のファイアウォールは反映されない）" \
                 "[o] mtalk.google.com:5228 : 可达${_NET_DNS:+ ($_NET_DNS)}（以 shell 身份检测，不含 GMS 单独的防火墙限制）" ;;
    false)
        if [ -z "$_NET_DNS" ]; then
            c_msg "[x] mtalk.google.com : 名前解決できず（DNS / プライベート DNS / VPN を確認）" \
                  "[x] mtalk.google.com : 无法解析域名（请检查 DNS / 私人 DNS / VPN）"
        else
            c_msg "[x] mtalk.google.com:5228 ($_NET_DNS) : 接続できず（回線・VPN・ファイアウォールが 5228 を塞いでいる可能性）" \
                  "[x] mtalk.google.com:5228 ($_NET_DNS) : 无法连接（当前网络、VPN 或防火墙可能拦截了 5228 端口）"
        fi
        _add_issue "mtalk_unreachable" ;;
    *) c_msg "[i] mtalk.google.com:5228 : nc/timeout が無く確認不可${_NET_DNS:+（DNS=$_NET_DNS）}" \
             "[i] mtalk.google.com:5228 : 缺少 nc/timeout，无法检测${_NET_DNS:+（DNS=$_NET_DNS）}" ;;
esac
case "$_j_np" in
    ok)      c_msg "[o] GMS の通信制限 (netpolicy) : なし" \
                   "[o] GMS 网络限制 (netpolicy) : 无" ;;
    blocked) c_msg "[x] GMS の通信制限 (netpolicy) : 制限あり（設定 → アプリ → Google Play 開発者サービス → 通信/データ使用を許可）" \
                   "[x] GMS 网络限制 (netpolicy) : 受限（请在 设置 → 应用设置 → Google Play 服务 → 联网控制/流量使用 中放行）"
             _add_issue "gms_net_blocked" ;;
    *)       c_msg "[i] GMS の通信制限 (netpolicy) : この OS では判定不可" \
                   "[i] GMS 网络限制 (netpolicy) : 当前系统无法判断" ;;
esac
if [ "$_dyn_recv" = "-1" ]; then
    c_msg "[!] GMS 動的レシーバー数 : 取得不可（OSのdumpsys形式が未対応の可能性）" \
          "[!] GMS 动态广播接收器数 : 无法获取（当前系统的 dumpsys 格式可能暂不支持）"
elif [ "$_dyn_recv" = "0" ]; then
    c_msg "[!] GMS 動的レシーバー数 : 0件（dumpsys出力からの推定値）" \
          "[!] GMS 动态广播接收器数 : 0 个（基于 dumpsys 输出估算）"
    _add_issue "dyn_recv=0"
else
    c_msg "[o] GMS 動的レシーバー数 : $_dyn_recv件（dumpsys出力からの推定値）" \
          "[o] GMS 动态广播接收器数 : $_dyn_recv 个（基于 dumpsys 输出估算）"
fi

for pkg in $(c_load_targets); do
    if ! c_pkg_installed "$pkg"; then
        c_msg "[!] $pkg : 未インストール" "[!] $pkg : 未安装"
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
            c_msg "[x] $pkg : stopped=true（放送を受け取れません）" \
                  "[x] $pkg : stopped=true（无法接收广播）"
            [ "$pkg" = "$GMS" ] && _j_gms_stopped=true
            _add_issue "stopped:$pkg"
        else
            echo "[o] $pkg : stopped=false"
        fi
        if c_whitelisted "$pkg"; then
            _wl_json=true
        else
            _wl_json=false
            c_msg "    - Doze ホワイトリスト未登録" "    - 未加入 Doze 电池优化白名单"
            _add_issue "no_wl:$pkg"
        fi
        _as="na"
        if [ "$pkg" != "$GMS" ]; then
            _as="$(c_autostart_view "$pkg")"
            case "$_as" in
                enabled|unknown) ;;
                partial) c_msg "    - MIUI 自動起動: 一部のみ許可（op 10008/10053 が不一致）" \
                               "    - MIUI 自启动: 仅部分允许（op 10008/10053 不一致）"
                         _add_issue "autostart:$pkg=partial" ;;
                *) c_msg "    - MIUI 自動起動: 無効" "    - MIUI 自启动: 已禁用"
                   _add_issue "autostart:$pkg=disabled" ;;
            esac
        fi
        _bk="$(c_bucket "$pkg")"
        if ! c_bucket_ok "$_bk" && [ "$_bk" != "-1" ]; then
            c_msg "    - スタンバイバケット: $(c_bucket_label "$_bk")（active/exempted ではない）" \
                  "    - 待机分组: $(c_bucket_label "$_bk")（非 active/exempted）"
            _add_issue "bucket:$pkg=$_bk"
        fi
        if [ "$_np" = "denied" ] || [ "$_on" = "ignore" ] || [ "$_on" = "deny" ]; then
            c_msg "    [!] 通知権限に制限あり (permission=$_np, appop=$_on)" \
                  "    [!] 通知权限受限 (permission=$_np, appop=$_on)"
            _add_issue "notif_blocked:$pkg"
        fi
        if [ "$_ob" = "ignore" ] || [ "$_ob" = "deny" ] || [ "$_oa" = "ignore" ] || [ "$_oa" = "deny" ]; then
            c_msg "    [!] バックグラウンド実行制限あり (RUN_IN_BACKGROUND=$_ob, RUN_ANY_IN_BACKGROUND=$_oa)" \
                  "    [!] 后台运行权限受限 (RUN_IN_BACKGROUND=$_ob, RUN_ANY_IN_BACKGROUND=$_oa)"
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

_json="{\"schema\":4,\"ts\":\"$(c_json_esc "$_ts")\",\"src\":\"$(c_json_esc "$_src")\",\"boot_count\":$_bc,\"rom\":\"$(c_json_esc "$_ROM_OS")\",\"region\":\"$(c_json_esc "$_ROM_REGION")\",\"millet_gms\":$_j_millet,\"millet_count\":$_j_millet_n,\"game_gms\":$_j_game,\"aurogon\":\"$_j_aur\",\"opts\":{\"night\":$_o_night,\"aurogon\":$_o_aur,\"conn\":$_o_conn,\"bgops\":$_o_bg,\"watch\":$_o_wi,\"lang\":\"$(c_json_esc "$_o_lang")\"},\"greezer\":$_j_greezer,\"gms_limiter\":$_j_limiter,\"gms_freeze_records\":$_j_freeze,\"fcm_socket\":$_j_sock,\"gms_stopped\":$_j_gms_stopped,\"gcm_alive\":$_GCM_ALIVE,\"gcm_pid\":$_GCM_PID,\"dyn_receivers\":$_dyn_recv,\"mtalk_tcp\":$_NET_TCP,\"mtalk_dns\":\"$(c_json_esc "$_NET_DNS")\",\"gms_netpolicy\":\"$_j_np\",\"mcs_connected\":$_MCS_CONN,\"mcs_alarm\":\"$(c_json_esc "$_MCS_ALARM")\",\"mcs_err\":\"$(c_json_esc "$_MCS_ERR")\",\"mcs_late\":\"$(c_json_esc "$_MCS_LATE")\",\"last_hb\":$_last_hb,\"issues\":[$_issues],\"targets\":[$_j_targets]}"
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
