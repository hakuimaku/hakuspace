#!/usr/bin/env bash
# HAKU-DESC: Routes status-bar startup, toggling and layout actions to Classic or Hikai.
# HAKU-META: {"v":1,"scope":"facade","kind":"command","domain":"shell-chrome","interface":"statusbar_manager.sh"}
# HAKU-TAGS: statusbar, waybar, layout

# Public compatibility facade for status bar management (Classic Waybar and Hikai Topbar/Leftbar).
# Keep this basename/CLI stable for keybinds, startup files and user configs.

# shellcheck source=/dev/null
source "${HAKU_BIN_DIR:-$HOME/.local/bin}/haku_backend_lib.sh" || exit 1
WAYBAR_CTL="$HAKU_BIN_DIR/waybar_ctl.sh"
TASKBAR_CTL="$HAKU_BIN_DIR/taskbar_ctl.sh"

print_help() {
    cat <<'EOF_HELP'
Usage: statusbar_manager.sh [OPTION]
Manage the active status bar.

Options:
    --cycle             Switch to the next status bar mode (Hikai)
    --select            Select a status bar mode (Hikai)
    --reload            Reload status bar
    --toggle            Toggle status bar on or off
    -h, --help          Show this help message
EOF_HELP
}

if haku_qs_mode; then
    case "${1:-}" in
        --toggle)
            exec "$WAYBAR_CTL" toggle
            ;;
        --cycle)
            exec "$TASKBAR_CTL" --layout cycle
            ;;
        --select)
            notify-send -a "HakuSpace" -i "info" "Quickshell Mode" "Status bar selection is managed via Settings / HakuMenu in Hikai mode."
            exit 0
            ;;
        --reload|'')
            exit 0
            ;;
        -h|--help)
            print_help
            exit 0
            ;;
        *)
            exit 0
            ;;
    esac
fi

case "${1:-}" in
    '')
        exec "$WAYBAR_CTL" startup
        ;;
    --cycle|--select)
        notify-send -a "HakuSpace" -i "info" "Waybar" "Classic mode uses a single Waybar layout." >/dev/null 2>&1 || true
        exit 0
        ;;
    --reload)
        exec "$WAYBAR_CTL" reload
        ;;
    --toggle)
        exec "$WAYBAR_CTL" toggle
        ;;
    -h|--help)
        print_help
        ;;
    *)
        printf 'Invalid option. Use --help for usage information.\n' >&2
        exit 2
        ;;
esac
