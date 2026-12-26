#!/usr/bin/env bash
# HAKU-DESC: Opens existing compositor and desktop configuration files in VS Code.
# HAKU-META: {"v":1,"scope":"shared","kind":"command","domain":"settings","interface":"open_config.sh"}
# HAKU-TAGS: config, editor, compositor
set -euo pipefail

# This script opens various configuration files in VS Code, depending on the current window manager.

# Check dependency
if ! command -v code &> /dev/null; then
    echo "VS Code (code) is not installed. Please install it to use this script." >&2
    exit 1
fi

paths=(
    "$HOME/.config/quickshell/hakuspace"
    "$HOME/.config/waybar"
    "$HOME/.config/rofi"
    "$HOME/.config/swaync"
    "$HOME/.config/kitty"
    "$HOME/.config/fastfetch"
    "$HOME/.config/cava"
    "$HOME/.zshrc"
)

WM_LIB_DIR="$(dirname -- "${BASH_SOURCE[0]}")"
if [[ ! -f "$WM_LIB_DIR/haku_wm.sh" ]]; then
    if [[ -f "$WM_LIB_DIR/../lib/haku_wm.sh" ]]; then
        WM_LIB_DIR="$WM_LIB_DIR/../lib"
    else
        WM_LIB_DIR="${HAKU_BIN_DIR:-$HOME/.local/bin}"
    fi
fi
source "$WM_LIB_DIR/haku_wm.sh" || exit 1

case "$(haku_detect_wm)" in
    hyprland) paths+=("$HOME/.config/hypr") ;;
    niri) paths+=("$HOME/.config/niri") ;;
    mango) paths+=("$HOME/.config/mango") ;;
    labwc) paths+=("$HOME/.config/labwc") ;;
esac

# Keep only existing paths
existing=()
for p in "${paths[@]}"; do
    [[ -e "$p" ]] && existing+=("$p")
done

if [[ ${#existing[@]} -eq 0 ]]; then
    echo "No config paths found to open." >&2
    exit 1
fi

# Open all existing config paths in the editor
exec code -n "${existing[@]}"