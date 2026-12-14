#!/usr/bin/env bash
# HAKU-DESC: Opens HakuMenu in Rofi with General, Theme and Settings modes.
# HAKU-META: {"v":1,"scope":"classic","kind":"adapter","domain":"launcher","interface":"hakumenu_rofi.sh"}
# HAKU-TAGS: hakumenu, classic, rofi
set -euo pipefail

# Classic HakuMenu frontend. Menu providers keep their existing public
# basenames because Rofi script-mode resolves them from the flat deployment.

# shellcheck source=/dev/null
source "${HAKU_BIN_DIR:-$HOME/.local/bin}/haku_state.sh" || exit 1

if [[ "${1:-}" == "--extend" || "${1:-}" == "-e" ]]; then
    shift
    EXTEND=("$@")
else
    EXTEND=()
fi

exec rofi -show "" \
    -p "Haku Menu - Search" \
    -i \
    -theme styles/launcher.rasi \
    "${EXTEND[@]}" \
    -modes ":$HAKU_BIN_DIR/hm_general.sh,:$HAKU_BIN_DIR/hm_theme.sh,:$HAKU_BIN_DIR/hm_setting.sh"
