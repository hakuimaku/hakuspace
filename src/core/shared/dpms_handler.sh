#!/usr/bin/env bash
# HAKU-DESC: Turns display outputs on or off using the active supported compositor.
# HAKU-META: {"v":1,"scope":"shared","kind":"controller","domain":"display","interface":"dpms_handler.sh"}
# HAKU-TAGS: dpms, power, outputs

# This script handles DPMS commands for different window managers.

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        cat <<'EOF'
Usage: dpms_handler.sh ACTION
Turn monitors on or off for the current window manager.

Arguments:
    on                  Turn monitors on
    off                 Turn monitors off
    -h, --help          Show this help message
EOF
        exit 0
fi

WM_LIB_DIR="$(dirname -- "${BASH_SOURCE[0]}")"
if [[ ! -f "$WM_LIB_DIR/haku_wm.sh" ]]; then
    if [[ -f "$WM_LIB_DIR/../lib/haku_wm.sh" ]]; then
        WM_LIB_DIR="$WM_LIB_DIR/../lib"
    else
        WM_LIB_DIR="${HAKU_BIN_DIR:-$HOME/.local/bin}"
    fi
fi
source "$WM_LIB_DIR/haku_wm.sh" || exit 1
WM=$(haku_detect_wm)

if [ "$WM" = "hyprland" ]; then
    hyprctl eval "hl.dispatch(hl.dsp.dpms({ action = \"$1\" }))"
elif [ "$WM" = "niri" ]; then
    if [ "$1" = "on" ]; then
        niri msg action power-on-monitors
    else
        niri msg action power-off-monitors
    fi
elif [ "$WM" = "mango" ]; then
    if [ "$1" = "on" ]; then
        mmsg dispatch wakeup_monitor
    else
        mmsg dispatch sleep_monitor
    fi
elif [ "$WM" = "labwc" ]; then
    # Dynamically extract the first active display name (e.g., eDP-1)
    MONITOR=$(wlr-randr | awk '/^[a-zA-Z0-9-]+/ {print $1; exit}')
    
    if [ -n "$MONITOR" ]; then
        if [ "$1" = "on" ]; then
            wlr-randr --output "$MONITOR" --on
        else
            wlr-randr --output "$MONITOR" --off
        fi
    fi
fi