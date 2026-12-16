#!/usr/bin/env bash
# HAKU-DESC: Captures a region or full screen, saves it and copies the result to the clipboard.
# HAKU-META: {"v":1,"scope":"shared","kind":"command","domain":"capture","interface":"screenshot.sh"}
# HAKU-TAGS: screenshot, clipboard, wayland

# Include SCREENSHOT_DIR
[ -f "$HOME/hakucfg/setting.sh" ] && source "$HOME/hakucfg/setting.sh"

SCREENSHOT_DIR=${SCREENSHOT_DIR:-"$HOME/Pictures/Screenshots"}
mkdir -p "$SCREENSHOT_DIR"

timestamp="$(date +'%Y-%m-%d_%H-%M-%S')"
file="${SCREENSHOT_DIR}/screenshot_${timestamp}.png"

usage() {
    cat <<'EOF'
Usage: screenshot.sh [OPTION]
Capture a screenshot and copy it to the clipboard.

Options:
    --fullscreen        Capture the full screen
    -h, --help          Show this help message

With no option, select a screen region.
EOF
}

mode="region"
if [[ "${1:-}" == "--fullscreen" ]]; then
    mode="fullscreen"
elif [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
elif [[ $# -gt 0 ]]; then
    echo "Unknown argument: $1" >&2
    usage >&2
    exit 1
fi

for cmd in grim wl-copy; do
    command -v "$cmd" >/dev/null 2>&1 || {
        echo "Missing dependency: $cmd" >&2
        exit 1
    }
done

# Prevent overlapping capture sessions from stacked hotkey presses.
if command -v flock >/dev/null 2>&1; then
    lock_file="${XDG_RUNTIME_DIR:-/tmp}/hakuspace-screenshot-$(id -u).lock"
    [[ -L "$lock_file" ]] && { echo "Refusing symlink lock file: $lock_file" >&2; exit 1; }
    exec {lock_fd}>"$lock_file" || exit 1
    flock -n "$lock_fd" || exit 0
fi

if [[ "$mode" == "region" ]]; then
    command -v slurp >/dev/null 2>&1 || {
        echo "Missing dependency: slurp (required for region mode)" >&2
        exit 1
    }
    geometry="$(slurp)" || exit 0
    grim -g "$geometry" "$file" || exit 1
else
    grim "$file" || exit 1
fi

# Release the lock before wl-copy forks into the background.
[[ -n "${lock_fd:-}" ]] && exec {lock_fd}>&-

wl-copy < "$file"
echo "Saved & copied: $file"
notify-send -a HakuSpace -h "string:x-hakuspace-kind:screenshot" \
    -h "string:x-hakuspace-path:$file" "Screenshot saved & copied" "$file"
