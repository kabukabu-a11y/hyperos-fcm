#!/system/bin/sh
# HyperOS-FCM fix: exempt GMS from Greezer freezing (MILLET list, game
# allowlist, GMS limiter), clear stopped flags, allow MIUI autostart for
# targets, add targets to the Doze whitelist, pin standby buckets, then
# thaw/reconnect GMS and send heartbeats.
# Usage: fix.sh [--hb-only | --net-bounce]

export MODDIR="${MODDIR:-$(cd "$(dirname "$0")/.." && pwd)}"
. "$MODDIR/lib/core.sh" || exit 1

c_identity_guard || exit 1
mkdir -p "$STATE_DIR" 2>/dev/null || exit 1

_hb_only=0
[ "${1:-}" = "--hb-only" ] && _hb_only=1
_ts="$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
_fixed=0
_actions=""
_add_act() {
    [ -n "$_actions" ] && _actions="$_actions,"
    _actions="$_actions\"$(c_json_esc "$1")\""
}

if [ "${1:-}" = "--net-bounce" ]; then
    c_head "ネットワーク再接続（機内モード 3 秒）"
    c_probe_mcs; _before="$_MCS_CONN"
    if c_net_bounce; then
        echo "[i] 機内モードをオン→オフしました。回線の復帰と GMS の再接続を待ちます（最大 30 秒）"
        _w=0
        while [ $_w -lt 30 ]; do
            sleep 3; _w=$((_w + 3))
            c_probe_mcs
            [ "$_MCS_CONN" = "true" ] && break
        done
        [ "$_MCS_CONN" = "true" ] || { c_thaw_reconnect; sleep 3; c_probe_mcs; }
        echo "MCS接続: 前=$_before → 後=$_MCS_CONN${_MCS_ALARM:+ · 再接続=$_MCS_ALARM}"
        c_history_append "{\"ts\":\"$(c_json_esc "$_ts")\",\"src\":\"netbounce\",\"issues\":[],\"fixed\":0,\"actions\":[\"airplane-toggle\"],\"mcs_connected\":$_MCS_CONN}"
    else
        echo "[x] 機内モードを切り替えられませんでした（cmd connectivity が使えない可能性）"
    fi
    exit 0
fi

if [ "$_hb_only" = "1" ]; then
    c_head "GCM heartbeat broadcasts (3 kinds)"
    c_heartbeat_3 || true
    echo "MCS_HEARTBEAT result=$_HB_RC1 · ACTION_HEARTBEAT_NOW result=$_HB_RC2 · GcmSenderProxy SEND result=$_HB_RC3"
    echo "MCS接続状態（送信後の別診断）=$_HB_CONN ※broadcast result=0 はサーバー接続成功を意味しません"
    c_history_append "{\"ts\":\"$(c_json_esc "$_ts")\",\"src\":\"heartbeat\",\"issues\":[],\"fixed\":0,\"actions\":[\"hb:mcs=$_HB_RC1,now=$_HB_RC2,proxy=$_HB_RC3\"],\"mcs_connected\":$_HB_CONN}"
    exit 0
fi

c_head "HyperOS-FCM 修復 (fix)"
c_rom_info
[ "$_ROM_REGION" = "CN" ] || echo "[!] ro.miui.region=$_ROM_REGION（中国版 HyperOS 以外では効果がない可能性）"
c_millet_cache

# 1) Greezer exemption: MILLET_NO_RESTRICT_APP
if c_millet_has_gms; then
    echo "[o] $MILLET_KEY に GMS 登録済み"
else
    if c_millet_add_gms; then
        echo "[o] $MILLET_KEY に GMS を追加しました（既存 $(($(c_millet_count) - 1)) 件は保持・確認済み）"
        _fixed=$((_fixed + 1)); _add_act "millet+gms"
        c_millet_cache
    else
        echo "[x] $MILLET_KEY への GMS 追加に失敗/未確認"
    fi
fi

# 2) Night protection: com.miui.game.allowlist (HyperOS 4 freezes GMS at
#    night even when it is in the MILLET list). Option "night".
if c_opt night; then
    if c_game_has_gms; then
        echo "[o] $GAME_KEY に GMS 登録済み"
        if [ "$(cat "$STATE_DIR/game_reload_done" 2>/dev/null)" != "$(c_boot_count)" ]; then
            c_game_signal_reload && echo "[i] $GAME_KEY の再読み込みをシステムに通知"
            c_boot_count > "$STATE_DIR/game_reload_done" 2>/dev/null
        fi
    else
        if c_game_add_gms; then
            echo "[o] $GAME_KEY に GMS を追加しました（確認済み）"
            _fixed=$((_fixed + 1)); _add_act "game+gms"
            c_boot_count > "$STATE_DIR/game_reload_done" 2>/dev/null
        else
            echo "[x] $GAME_KEY への GMS 追加に失敗/未確認"
        fi
    fi
else
    if [ -f "$GAME_OWNED" ]; then
        c_game_cleanup && echo "[i] 夜間保護オフ: このモジュールが追加した GMS を $GAME_KEY から削除（他の項目は保持）" \
            || echo "[x] 夜間保護オフ: $GAME_KEY の後片付けに失敗（次回再試行）"
    else
        echo "[i] 夜間保護 (game allowlist) はオフ"
    fi
fi

# 2b) Aurogon: let target apps receive the FCM broadcast. Option "aurogon".
if c_opt aurogon; then
    case "$(c_aurogon_state)" in
        yes) echo "[o] Aurogon 放送制御: 対象アプリの FCM 受信は許可済み" ;;
        na)  echo "[i] Aurogon 放送制御: GMS 以外の対象なし" ;;
        *)
            if c_aurogon_apply && [ "$(c_aurogon_state)" = "yes" ]; then
                echo "[o] Aurogon 放送制御に FCM 受信の許可ルールを追加（既存ルールは保持・確認済み）"
                _fixed=$((_fixed + 1)); _add_act "aurogon"
            else
                echo "[x] Aurogon ルールの書き込みに失敗/未確認"
            fi ;;
    esac
else
    c_aurogon_remove >/dev/null 2>&1 && echo "[i] Aurogon 保護はオフ（このモジュールのルールは削除済み）"
fi

# 3) Greezer explicit GMS limiter (volatile; resets on reboot)
if c_greezer_available; then
    _lim="$(c_greezer_limiter)"
    if [ "$_lim" = "false" ]; then
        echo "[o] Greezer GMS リミッター: 無効のまま"
    elif c_greezer_relax; then
        echo "[o] Greezer GMS リミッターを無効化（$( [ "$(c_greezer_limiter)" = "false" ] && echo 確認済み || echo この版は状態を表示しない)）"
        _fixed=$((_fixed + 1)); _add_act "greezer_limiter_off"
    else
        echo "[x] Greezer GMS リミッターの無効化に失敗/未確認"
    fi
else
    echo "[i] greezer サービスなし（この端末ではスキップ）"
fi

# 4) Per-target repairs: unstop + MIUI autostart + Doze whitelist +
#    background app-ops + standby bucket.
for pkg in $(c_load_targets); do
    c_pkg_installed "$pkg" || continue
    if c_pkg_stopped "$pkg"; then
        if c_unstop "$pkg" && ! c_pkg_stopped "$pkg"; then
            echo "[o] $pkg : unstop 成功（確認済み）"
            _fixed=$((_fixed + 1)); _add_act "unstop:$pkg"
        else
            echo "[x] $pkg : unstop 失敗/未確認"
        fi
    fi
    if [ "$pkg" != "$GMS" ]; then
        _as="$(c_autostart_view "$pkg")"
        if [ "$_as" != "enabled" ] && [ "$_as" != "unknown" ]; then
            if c_autostart_allow "$pkg"; then
                echo "[o] $pkg : MIUI 自動起動を許可（op 10008・確認済み）"
                _fixed=$((_fixed + 1)); _add_act "autostart:$pkg"
            else
                echo "[x] $pkg : 自動起動の許可に失敗/未確認（現在: $(c_autostart_view "$pkg")）"
            fi
        fi
    fi
    if ! c_whitelisted "$pkg"; then
        if c_whitelist_add "$pkg" && c_whitelisted "$pkg"; then
            echo "[o] $pkg : Doze ホワイトリストに追加（確認済み）"
            _fixed=$((_fixed + 1)); _add_act "whitelist:$pkg"
        else
            echo "[x] $pkg : ホワイトリスト追加に失敗/未確認"
        fi
    fi
    if c_opt bgops && c_bgops_blocked "$pkg"; then
        if c_bgops_allow "$pkg"; then
            echo "[o] $pkg : バックグラウンド実行 (RUN_IN_BACKGROUND / RUN_ANY_IN_BACKGROUND) を許可（確認済み）"
            _fixed=$((_fixed + 1)); _add_act "bgops:$pkg"
        else
            echo "[x] $pkg : バックグラウンド実行の許可に失敗/未確認"
        fi
    fi
    _bk="$(c_bucket "$pkg")"
    if ! c_bucket_ok "$_bk" && [ "$_bk" != "-1" ]; then
        if c_bucket_pin_active "$pkg"; then
            echo "[o] $pkg : スタンバイバケットを active に固定（確認済み）"
            _fixed=$((_fixed + 1)); _add_act "bucket_active:$pkg"
        else
            echo "[x] $pkg : バケット固定に失敗/未確認（現在: $(c_bucket_label "$(c_bucket "$pkg")")）"
        fi
    fi
done

# 5) Wake the push chain if a repair was made or GMS/MCS is unhealthy:
#    thaw GMS + GCM_RECONNECT first, then the heartbeat broadcasts.
c_probe_mcs
_need_hb=0
[ "$_fixed" -gt 0 ] && _need_hb=1
[ "$_GCM_ALIVE" != "true" ] && _need_hb=1
[ "$_MCS_CONN" = "false" ] && _need_hb=1
[ "$(c_fcm_socket)" = "false" ] && _need_hb=1
if [ "$_need_hb" = "1" ]; then
    c_thaw_reconnect
    _add_act "thaw+reconnect"
    sleep 2
    c_heartbeat_3 || true
    echo "[i] heartbeat broadcast results: MCS=$_HB_RC1 · NOW=$_HB_RC2 · PROXY=$_HB_RC3"
    echo "[i] 送信後のMCS接続状態=$_HB_CONN（result codeとは別の診断）"
    _add_act "hb:mcs=$_HB_RC1,now=$_HB_RC2,proxy=$_HB_RC3"
fi

_actions_json="$_actions"
[ -n "$_actions_json" ] || _actions_json=""
c_history_append "{\"ts\":\"$(c_json_esc "$_ts")\",\"src\":\"fix\",\"mcs_connected\":$_MCS_CONN,\"gcm_alive\":$_GCM_ALIVE,\"millet_gms\":$(c_millet_has_gms && echo true || echo false),\"game_gms\":$(c_game_has_gms && echo true || echo false),\"issues\":[],\"fixed\":$_fixed,\"actions\":[$_actions_json]}"
echo "fix done: changes=$_fixed"
exit 0
