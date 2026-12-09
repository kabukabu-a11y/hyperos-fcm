#!/system/bin/sh
# HyperOS-FCM links: open the settings pages a human may still want to check
# on HyperOS (autostart manager, per-app details, per-app battery saver,
# battery optimization, GMS FCM diagnostics).
# Usage: links.sh autostart|appdetails <pkg>|hidden <pkg>|battery|gcmdiag|bootid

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
    hidden)
        # HyperOS per-app battery saver ("No restrictions") page.
        [ -n "${2:-}" ] || { echo "usage: links.sh hidden <pkg>"; exit 1; }
        am start -n com.miui.powerkeeper/.ui.HiddenAppsConfigActivity --es package_name "$2" --es package_label "$2" 2>/dev/null || \
            am start -a miui.intent.action.HIDDEN_APPS_CONFIG_ACTIVITY --es package_name "$2" 2>/dev/null || \
            am start -a android.settings.APPLICATION_DETAILS_SETTINGS -d "package:$2"
        ;;
    gcmdiag)
        # Google Play services FCM diagnostics (shows the mtalk:5228 connection).
        am start -n com.google.android.gms/.gcm.GcmDiagnostics 2>/dev/null || \
            am start -n com.google.android.gms/.gcm.GTalkServiceDiagnostics 2>/dev/null
        ;;
    bootid)
        c_boot_count
        ;;
    *)
        echo "usage: links.sh autostart|appdetails <pkg>|hidden <pkg>|battery|gcmdiag|bootid"
        exit 1
        ;;
esac
