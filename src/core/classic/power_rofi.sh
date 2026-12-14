#!/usr/bin/env bash
# HAKU-DESC: Shows the Classic power menu and delegates the selected system or session action.
# HAKU-META: {"v":1,"scope":"classic","kind":"adapter","domain":"session","interface":"power_rofi.sh"}
# HAKU-TAGS: power, session, rofi

# Classic power-menu frontend. Owns icons/menu geometry only; explicit power
# actions are delegated by stable ID to the headless controller.

# shellcheck source=/dev/null
source "${HAKU_BIN_DIR:-$HOME/.local/bin}/haku_state.sh" || exit 1
THEME="styles/power.rasi"
EXTEND=()
POWER_CTL="$HAKU_BIN_DIR/power_ctl.sh"

usage() {
    cat <<EOF_HELP
Usage: $(basename "$0") [OPTIONS]

Options:
    -e, --extend <ARG...>    Pass placement arguments to the Classic menu
    -v, --vertical          Accepted for compatibility (unified power dialog)
    -h, --help              Show this help message
EOF_HELP
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -e|--extend)
            shift
            EXTEND=("$@")
            break
            ;;
        -v|--vertical)
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            printf 'Error: Unknown option: %s\n' "$1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

OPTIONS=(
    '󰒲  Suspend'
    '  Reboot'
    '󰤆  Power Off'
    '󰤁  Hibernate'
    '󱅞  Lock'
    '󰩈  Log Out'
)
ACTIONS=(
    suspend
    reboot
    poweroff
    hibernate
    lock
    logout
)

chosen_index="$(printf '%s\n' "${OPTIONS[@]}" | rofi \
    -dmenu \
    -sync \
    -p "Shut Down HakuSpace" \
    -i \
    -format i \
    -theme "$THEME" \
    "${EXTEND[@]}")"
rofi_status=$?

# Escape/cancel is a frontend-only no-op.
if [[ $rofi_status -ne 0 || -z "$chosen_index" ]]; then
    exit 0
fi

if [[ ! "$chosen_index" =~ ^[0-9]+$ ]] || (( chosen_index < 0 || chosen_index >= ${#ACTIONS[@]} )); then
    printf 'power_rofi.sh: invalid selection index: %s\n' "$chosen_index" >&2
    exit 1
fi

exec "$POWER_CTL" "${ACTIONS[$chosen_index]}"
