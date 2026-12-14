#!/usr/bin/env bash
# HAKU-DESC: Reloads the active compositor configuration and restores an interrupted night-light process when needed.
# HAKU-META: {"v":1,"scope":"lib","kind":"controller","domain":"compositor","interface":"reload_config.sh"}
# HAKU-TAGS: reload, compositor, night-light

# This script reloads the configuration for 4 WMs: Hyprland, Niri, MangoWM and Labwc

XDG_CURRENT_DESKTOP=$(echo "$XDG_CURRENT_DESKTOP" | tr '[:upper:]' '[:lower:]')
HAKU_BIN_DIR="${HAKU_BIN_DIR:-$HOME/.local/bin}"

nightlight_was_active=0
if pgrep -x "hyprsunset" >/dev/null 2>&1 || pgrep -x "gammastep" >/dev/null 2>&1; then
    nightlight_was_active=1
fi

case "$XDG_CURRENT_DESKTOP" in
    hyprland)
        hyprctl reload
        ;;
    niri)
        niri msg action load-config-file
        ;;
    mango)
        mmsg dispatch reload_config
        ;;
    labwc)
        labwc --reconfigure
        ;;
esac

if (( nightlight_was_active )) && ! pgrep -x "hyprsunset" >/dev/null 2>&1 && ! pgrep -x "gammastep" >/dev/null 2>&1; then
    if [[ -x "$HAKU_BIN_DIR/nightlight_toggle.sh" ]]; then
        "$HAKU_BIN_DIR/nightlight_toggle.sh" --on >/dev/null 2>&1 || true
    fi
fi

