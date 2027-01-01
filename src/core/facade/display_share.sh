#!/usr/bin/env bash
# HAKU-DESC: Opens display projection controls or forwards explicit status, apply, rollback and mirror-stop requests.
# HAKU-META: {"v":1,"scope":"facade","kind":"command","domain":"display","interface":"display_share.sh"}
# HAKU-TAGS: projection, monitors, mirroring

# Public facade for wired screen sharing / display projection.
# Routes interactive invocations to Classic Rofi or Hikai's native ActionMenu,
# and forwards explicit headless commands to display_share_ctl.py.

set -u
# shellcheck source=/dev/null
source "${HAKU_BIN_DIR:-$HOME/.local/bin}/haku_backend_lib.sh" || exit 1
DISPLAY_SHARE_CTL="$HAKU_BIN_DIR/display_share_ctl.py"
DISPLAY_SHARE_ROFI="$HAKU_BIN_DIR/display_share_rofi.sh"

usage() {
    cat <<'EOF_HELP'
Usage: display_share.sh [OPTION]

Interactive:
    Classic                           Open Classic Rofi display projection picker
    Hikai                             Open Hikai native ActionMenu displayShare flow

Headless API:
    --status [--json] [--external OUT]
                                      Show connected displays and projection mode status
    --apply MODE [--external OUT] [--notify]
                                      Apply pc-only|duplicate|extend|second-only
    --rollback [--notify]             Safely restore PC Screen Only (works from another TTY)
    --restore [--notify]              Restore saved projection mode (falls back to primary)
    --stop-mirror                     Stop any managed wl-mirror session
    -h, --help                        Show this help message
EOF_HELP
}

open_interactive() {
    if haku_backend_is "classic"; then
        exec "$DISPLAY_SHARE_ROFI"
    fi
    haku_qs_ipc actionMenu openDefault displayShare
}

case "${1:-}" in
    '')
        open_interactive
        ;;
    --status)
        shift
        exec "$DISPLAY_SHARE_CTL" status "$@"
        ;;
    --apply)
        shift
        exec "$DISPLAY_SHARE_CTL" apply "$@"
        ;;
    --rollback)
        shift
        exec "$DISPLAY_SHARE_CTL" rollback "$@"
        ;;
    --restore)
        shift
        exec "$DISPLAY_SHARE_CTL" restore "$@"
        ;;
    --stop-mirror)
        shift
        exec "$DISPLAY_SHARE_CTL" stop-mirror "$@"
        ;;
    -h|--help)
        usage
        ;;
    *)
        printf 'display_share.sh: unknown option: %s\n' "$1" >&2
        usage >&2
        exit 2
        ;;
esac
