#!/usr/bin/env bash
# HAKU-DESC: Forwards Dockbar requests to the native Hikai Dockbar controller.
# HAKU-META: {"v":1,"scope":"facade","kind":"command","domain":"shell-chrome","interface":"dockbar_manager.sh"}
# HAKU-TAGS: dockbar, layout, hikai

# Expose compact Dockbar control through the installed public facade.
# shellcheck source=/dev/null
source "${HAKU_BIN_DIR:-$HOME/.local/bin}/haku_state.sh" || exit 1
exec bash "$HAKU_BIN_DIR/dockbar_ctl.sh" "$@"
