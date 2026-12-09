#!/system/bin/sh
# HyperOS-FCM links: open the settings pages a human may still want to check
# on HyperOS (autostart manager, per-app details, battery optimization).
# Usage: links.sh autostart|appdetails <pkg>|battery|bootid

export MODDIR="${MODDIR:-$(cd "$(dirname "$0")/.." && pwd)}"
. "$MODDIR/lib/core.sh" || exit 1

case "${1:-}" in
    autostart)
        am start -n com.miui.securitycenter/com.miui.permcenter.autostart.AutoStartManagementActivity 2>/dev/null || \
            am start -a android.settings.APPLICATION_SETTINGS
        ;;
    appdetails)
        [ -n "${2:-}" ] || { echo "usage: links.sh appdetails <pkg>"; exit 1; }
        am start -a android.settings.APPLICATION_DETAILS_SETTINGS -d "package:$2"
        ;;
    battery)
        am start -a android.settings.IGNORE_BATTERY_OPTIMIZATION_SETTINGS
        ;;
    bootid)
        c_boot_count
        ;;
    *)
        echo "usage: links.sh autostart|appdetails <pkg>|battery|bootid"
        exit 1
        ;;
esac
