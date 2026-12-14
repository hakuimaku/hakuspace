#!/usr/bin/env bash
# HAKU-DESC: Forwards layout, state and lifecycle requests to the Taskbar controller.
# HAKU-META: {"v":1,"scope":"facade","kind":"command","domain":"shell-chrome","interface":"taskbar_manager.sh"}
# HAKU-TAGS: taskbar, appbar, layout

# Public compatibility facade for Taskbar management (Hikai).
# Keep this basename/CLI stable for keybinds and Hikai quick actions.

# shellcheck source=/dev/null
source "${HAKU_BIN_DIR:-$HOME/.local/bin}/haku_state.sh" || exit 1
TASKBAR_CTL="$HAKU_BIN_DIR/taskbar_ctl.sh"

print_help() {
    cat <<'EOF_HELP'
Usage: taskbar_manager.sh [OPTION]
Manage the taskbar behavior (Hikai).

Options:
    --startup           Restore previous state at boot
    --reload            Reload the taskbar
    --layout TARGET     Set topbar, leftbar, taskbar or cycle explicitly
    --set STATE         Set enabled or disabled explicitly
    --toggle            Toggle the taskbar on/off
    --status            Print enabled or disabled
    -h, --help          Show this help message
EOF_HELP
}

case "${1:-}" in
    --layout|--set)
        exec "$TASKBAR_CTL" "$@"
        ;;
    --startup|--reload|--toggle|--status)
        exec "$TASKBAR_CTL" "$1"
        ;;
    -h|--help)
        print_help
        ;;
    *)
        echo "Invalid option. Use --help for usage information."
        exit 0
        ;;
esac
