#!/usr/bin/env bash
# HAKU-DESC: Runs the Python adapter for HakuMenu's General mode.
# HAKU-META: {"v":1,"scope":"classic","kind":"adapter","domain":"launcher","interface":"hm_general.sh"}
# HAKU-TAGS: hakumenu, apps, rofi
set -euo pipefail

# Preserve the public basename for Classic callers.
# shellcheck source=/dev/null
source "${HAKU_BIN_DIR:-$HOME/.local/bin}/haku_state.sh" || exit 1
exec python3 "$HAKU_BIN_DIR/hm_general_rofi.py" "$@"
