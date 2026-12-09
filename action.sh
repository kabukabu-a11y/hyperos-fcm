#!/system/bin/sh
# HyperOS-FCM Action: full check -> fix -> post-verify.
# Runs from the module card Action button.

export MODDIR="${MODDIR:-$(cd "$(dirname "$0")" && pwd)}"
. "$MODDIR/lib/core.sh" || exit 1

echo "HyperOS-FCM Guardian (shell-only)"
b_mode="${SHIZUKU_MODULE_MODE:-unknown}"
c_log "module=${SHIZUKU_MODULE_ID:-hyperos_fcm} mode=$b_mode trusted=${SHIZUKU_MODULE_TRUSTED:-?}"

c_identity_guard || exit 1
c_log "$(c_t "uid OK · boot_count=$(c_boot_count) · 対象=$(c_load_targets | wc -l | tr -d ' ')件" "uid OK · boot_count=$(c_boot_count) · 目标=$(c_load_targets | wc -l | tr -d ' ')个")"

CHECK_SRC=action_pre sh "$MODDIR/lib/check.sh" || exit 1
sh "$MODDIR/lib/fix.sh"; rc=$?
c_head "$(c_t "修復後チェック" "修复后检查")"
CHECK_SRC=action_post sh "$MODDIR/lib/check.sh" | grep -E 'JSON:|stopped=|\[x\]|\[!\]|MCS 接続|MCS 连接|heartbeat' || true
exit "$rc"
