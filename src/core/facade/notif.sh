#!/usr/bin/env bash
# HAKU-DESC: Routes notification center, do-not-disturb, clear and count actions to the active shell.
# HAKU-META: {"v":1,"scope":"facade","kind":"command","domain":"notifications","interface":"notif.sh"}
# HAKU-TAGS: notifications, dnd, center

# Facade for notification center

# shellcheck source=/dev/null
source "${HAKU_BIN_DIR:-$HOME/.local/bin}/haku_backend_lib.sh" || exit 1

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    cat <<'EOF'
Usage: notif.sh [ACTION]
Manage the notification center facade.

Actions:
    toggle              Toggle the notification center
    close               Close the notification center
    dnd                 Toggle Do-Not-Disturb mode
    clear               Clear all notifications
    count               Get the number of notifications
    -h, --help          Show this help message
EOF
    exit 0
fi

ACTION="${1:-toggle}"

if haku_backend_is "classic"; then
    case "$ACTION" in
        toggle)
            swaync-client -t -sw
            ;;
        close)
            swaync-client -cp
            ;;
        dnd)
            swaync-client -d
            ;;
        clear)
            swaync-client -C
            ;;
        count)
            swaync-client -c
            ;;
        *)
            echo "Usage: $0 {toggle|close|dnd|clear|count}"
            exit 1
            ;;
    esac
else
    case "$ACTION" in
        toggle)
            haku_qs_ipc notif toggleCenter
            ;;
        close)
            haku_qs_ipc notif closeCenter
            ;;
        dnd)
            haku_qs_ipc notif toggleDnd
            ;;
        clear)
            haku_qs_ipc notif clearAll
            ;;
        count)
            haku_qs_ipc notif count
            ;;
        *)
            echo "Usage: $0 {toggle|close|dnd|clear|count}"
            exit 1
            ;;
    esac
fi
