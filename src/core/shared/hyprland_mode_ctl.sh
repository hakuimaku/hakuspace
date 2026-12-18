#!/usr/bin/env bash
# HAKU-DESC: Controls HakuSpace's Hyprland window mode and titlebar lifecycle.
# HAKU-META: {"v":1,"scope":"shared","kind":"controller","domain":"session","interface":"hyprland_mode_ctl.sh"}
# HAKU-TAGS: hyprland, window-mode, lifecycle

script_dir=$(dirname -- "$(realpath -- "${BASH_SOURCE[0]}")") || exit 1
exec python3 "$script_dir/hyprland_mode_ctl.py" "$@"
