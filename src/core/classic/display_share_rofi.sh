#!/usr/bin/env bash
# HAKU-DESC: Presents available display projection modes and applies the selected mode.
# HAKU-META: {"v":1,"scope":"classic","kind":"adapter","domain":"display","interface":"display_share_rofi.sh"}
# HAKU-TAGS: projection, monitors, rofi

# Classic display-projection picker frontend. Owns Rofi presentation only and
# delegates display inspection/mode transitions to display_share_ctl.py.

set -u
# shellcheck source=/dev/null
source "${HAKU_BIN_DIR:-$HOME/.local/bin}/haku_backend_lib.sh" || exit 1
DISPLAY_SHARE_CTL="$HAKU_BIN_DIR/display_share_ctl.py"

command -v rofi >/dev/null 2>&1 || {
    notify-send "Screen Share" "Missing dependency: rofi"
    exit 1
}

status_json="$("$DISPLAY_SHARE_CTL" status --json 2>/dev/null || true)"
if [[ -z "$status_json" ]]; then
    notify-send "Screen Share" "Failed to inspect display outputs"
    exit 1
fi

mesg=""
active_idx=0
MODE_IDS=()
MODE_LABELS=()
MODE_AVAILABLE=()
MODE_REASONS=()

eval "$(
    printf '%s' "$status_json" | python3 -c '
import json
import shlex
import sys

data = json.load(sys.stdin)
wm_display = data.get("wmDisplay") or "Wayland"
summary = data.get("connectedSummary") or "No display outputs detected"
mesg = f"WM: {wm_display}  ·  {summary}"
if data.get("error"):
    mesg += f"\n{data[\"error\"]}"
elif not data.get("connected"):
    mesg += "\nConnect a wired external display to enable Duplicate / Extend / Second Screen Only."
elif data.get("duplicateMethod") == "wl-mirror" and not data.get("wlMirrorAvailable"):
    mesg += "\nDuplicate requires wl-mirror (not installed)."

print(f"mesg={shlex.quote(mesg)}")

modes = data.get("modes") or []
active_idx = 0
for i, m in enumerate(modes):
    if m.get("active"):
        active_idx = i
        break
else:
    for i, m in enumerate(modes):
        if m.get("available"):
            active_idx = i
            break

print(f"active_idx={active_idx}")
ids, labels, avails, reasons = [], [], [], []
for m in modes:
    icon = m.get("icon", "")
    label = m.get("label", "")
    secondary = m.get("secondary", "")
    avail = bool(m.get("available", False))
    active = bool(m.get("active", False))
    suffix = " (Active)" if active else ("" if avail else " [Unavailable]")
    row = f"{icon}  {label}"
    if secondary:
        row += f"  —  {secondary}"
    row += suffix
    ids.append(m.get("id", ""))
    labels.append(row)
    avails.append("1" if avail else "0")
    reasons.append(m.get("reason", ""))

print("MODE_IDS=(" + " ".join(shlex.quote(x) for x in ids) + ")")
print("MODE_LABELS=(" + " ".join(shlex.quote(x) for x in labels) + ")")
print("MODE_AVAILABLE=(" + " ".join(shlex.quote(x) for x in avails) + ")")
print("MODE_REASONS=(" + " ".join(shlex.quote(x) for x in reasons) + ")")
'
)"

if (( ${#MODE_IDS[@]} == 0 )); then
    notify-send "Screen Share" "No display projection modes returned"
    exit 1
fi

chosen_index=$(printf '%s\n' "${MODE_LABELS[@]}" | rofi \
    -dmenu \
    -sync \
    -i \
    -no-custom \
    -format i \
    -a "$active_idx" \
    -selected-row "$active_idx" \
    -p "Screen Share" \
    -mesg "$mesg" \
    -theme styles/menu.rasi)
rofi_status=$?

if [[ $rofi_status -ne 0 || -z "$chosen_index" ]]; then
    exit 0
fi

if [[ ! "$chosen_index" =~ ^[0-9]+$ ]] || (( chosen_index < 0 || chosen_index >= ${#MODE_IDS[@]} )); then
    printf 'display_share_rofi.sh: invalid selection index: %s\n' "$chosen_index" >&2
    exit 1
fi

if [[ "${MODE_AVAILABLE[$chosen_index]}" != "1" ]]; then
    reason="${MODE_REASONS[$chosen_index]:-Mode unavailable}"
    notify-send "Screen Share" "$reason"
    exit 0
fi

exec "$DISPLAY_SHARE_CTL" apply "${MODE_IDS[$chosen_index]}" --notify
