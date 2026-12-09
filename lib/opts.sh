#!/system/bin/sh
# HyperOS-FCM options.
# Usage: opts.sh list | set <night|aurogon|conn|bgops> <on|off> | watch <30|60|120> | lang <auto|ja|zh-CN>
# Turning night or aurogon off also removes what this module wrote
# (only the GMS entry it added / only its own Aurogon section).

export MODDIR="${MODDIR:-$(cd "$(dirname "$0")/.." && pwd)}"
. "$MODDIR/lib/core.sh" || exit 1
mkdir -p "$CONFIG_DIR" "$STATE_DIR" 2>/dev/null

_show() { c_opt "$1" && echo "$1=on" || echo "$1=off"; }

case "${1:-list}" in
    list)
        for o in night aurogon conn bgops; do _show "$o"; done
        echo "watch=$(c_watch_interval)"
        echo "lang=$(c_lang_setting)"
        ;;
    set)
        case "${2:-}" in night|aurogon|conn|bgops) ;; *) echo "unknown option: ${2:-}"; exit 1 ;; esac
        case "${3:-}" in on|off) ;; *) echo "value must be on or off"; exit 1 ;; esac
        echo "$3" > "$CONFIG_DIR/opt_$2"
        if [ "$3" = "off" ]; then
            c_identity_guard >/dev/null 2>&1 && case "$2" in
                night)   c_game_cleanup && c_msg "game allowlist: module-added GMS removed (others kept)" "game allowlist: 已移除本模块添加的 GMS（保留其他条目）" ;;
                aurogon) c_aurogon_remove && c_msg "Aurogon: module rule removed (others kept)" "Aurogon: 已移除本模块规则（保留其他规则）" ;;
            esac
        fi
        _show "$2"
        c_msg "ループ中の service.sh は次の巡回から反映します" "运行中的 service.sh 将在下一次巡检时生效"
        ;;
    watch)
        case "${2:-}" in 30|60|120) echo "$2" > "$CONFIG_DIR/watch_interval"; c_msg "watch=$2（service.sh の再起動で反映: sh service.sh --stop の後に service.sh）" "watch=$2（重启 service.sh 后生效：先执行 sh service.sh --stop，再启动 service.sh）" ;;
            *) echo "watch must be 30, 60 or 120"; exit 1 ;; esac
        ;;
    lang)
        _ln="$(c_lang_norm "${2:-}")"
        if [ -z "$_ln" ]; then
            echo "lang must be auto, ja or zh-CN"
            exit 1
        fi
        echo "$_ln" > "$CONFIG_DIR/lang"
        c_lang_refresh
        echo "lang=$_ln"
        ;;
    *) echo "usage: opts.sh list | set <night|aurogon|conn|bgops> <on|off> | watch <30|60|120> | lang <auto|ja|zh-CN>"; exit 1 ;;
esac
