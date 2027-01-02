#!/usr/bin/env bash
# HAKU-DESC: Restores the saved Classic wallpaper at startup or after Hikai hands off ownership.
# HAKU-META: {"v":1,"scope":"shared","kind":"controller","domain":"wallpaper","interface":"wallpaper_resume.sh"}
# HAKU-TAGS: wallpaper, startup, classic

# This script is used to resume the wallpaper after startup.
# Classic restores canonical state after native Hikai releases ownership.

# Hikai coordinates awww images and native videos through its wallpaper service.
if [[ $(cat "$HOME/.local/state/hakuspace/state/[shell].backend" 2>/dev/null) == hikai ]]; then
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
source "$WM_LIB_DIR/haku_state.sh" || exit 1
WALLPAPER_CTL="$HAKU_BIN_DIR/wallpaper_ctl.py"
[[ -f "$WALLPAPER_CTL" ]] || WALLPAPER_CTL="$WM_LIB_DIR/../hikai/wallpaper_ctl.py"
WALLPAPER_SET="$HAKU_BIN_DIR/wallpaper_set.sh"
[[ -x "$WALLPAPER_SET" ]] || WALLPAPER_SET="$WM_LIB_DIR/../shared/wallpaper_set.sh"
WALLPAPER=$(python3 "$WALLPAPER_CTL" source) || exit 1

pkill mpvpaper 2>/dev/null || true
awww kill -a 2>/dev/null || true

# Flag to indicate if the current wallpaper is a video file
is_mpvpaper=false
if [[ -n "$WALLPAPER" ]]; then
    if [[ -f "$WALLPAPER" ]]; then
        MIME_TYPE=$(file -b --mime-type "$WALLPAPER")
        # Reapply native selections because the Classic daemon may cache an older image.
        if [[ "$MIME_TYPE" == video/* ]]; then
            is_mpvpaper=true
            echo "Detected video wallpaper: $WALLPAPER"
        fi
    fi
fi

# Satrtup awww daemon
if [[ "$is_mpvpaper" == true ]]; then
    awww-daemon --no-cache </dev/null >/dev/null 2>&1 &
    echo "Resumed awww daemon without cache"
else
    awww-daemon </dev/null >/dev/null 2>&1 &
    echo "Resumed awww daemon"
fi

# Niri specific resume for awww backdrop daemon
if haku_is_wm niri; then
    awww-daemon -n awww-daemon-backdrop </dev/null >/dev/null 2>&1 &
    echo "Resumed awww backdrop daemon for Niri."
fi

# Restore the latest native or Classic selection through the Classic setter
if [[ -n "$WALLPAPER" ]]; then
    if [[ -f "$WALLPAPER" ]]; then
        MIME_TYPE=$(file -b --mime-type "$WALLPAPER")
        # Resume video wallpaper if the MIME type indicates a video file
        if [[ "$MIME_TYPE" == video/* || "$MIME_TYPE" == image/* ]]; then
            sleep 0.4
            "$WALLPAPER_SET" "$WALLPAPER"
            echo "Resumed Classic wallpaper"
        fi
    fi
fi
