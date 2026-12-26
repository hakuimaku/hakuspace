#!/usr/bin/env bash
# HAKU-DESC: Detects the active compositor for shell callers.
# HAKU-META: {"v":1,"scope":"lib","kind":"library","domain":"compositor","interface":"haku_wm.sh"}
# HAKU-TAGS: compositor, detection, session

haku_detect_wm() {
    local desktop LC_ALL=C
    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
        printf '%s\n' hyprland
        return
    elif [[ -n "${NIRI_SOCKET:-}" ]]; then
        printf '%s\n' niri
        return
    elif [[ -n "${MANGO_INSTANCE_SIGNATURE:-}" ]]; then
        printf '%s\n' mango
        return
    fi

    for desktop in "${XDG_CURRENT_DESKTOP:-}" "${XDG_SESSION_DESKTOP:-}"; do
        desktop=${desktop,,}
        case ":${desktop}:" in
            *:hyprland:*) printf '%s\n' hyprland; return ;;
            *:niri:*) printf '%s\n' niri; return ;;
            *:mango:*|*:mangowm:*|*:mangowc:*) printf '%s\n' mango; return ;;
            *:labwc:*) printf '%s\n' labwc; return ;;
        esac
        case "$desktop" in
            *hyprland*) printf '%s\n' hyprland; return ;;
            *niri*) printf '%s\n' niri; return ;;
            *mango*) printf '%s\n' mango; return ;;
            *labwc*) printf '%s\n' labwc; return ;;
        esac
    done
    printf '%s\n' unknown
}

haku_is_wm() {
    [[ "$(haku_detect_wm)" == "${1:-}" ]]
}
