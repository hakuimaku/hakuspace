#!/usr/bin/env bash
# HAKU-DESC: Opens, closes or toggles the Hikai Navigation surface.
# HAKU-META: {"v":1,"scope":"facade","kind":"command","domain":"launcher","interface":"navigation.sh"}
# HAKU-TAGS: navigation, panel, hikai

# shellcheck source=/dev/null
source "${HAKU_BIN_DIR:-$HOME/.local/bin}/haku_backend_lib.sh" || exit 1

case "${1:-toggle}" in
    toggle) operation=toggleDefault ;;
    open) operation=openDefault ;;
    close) operation=close ;;
    *) printf 'Usage: navigation.sh [toggle|open|close]\n' >&2; exit 2 ;;
esac

if haku_backend_is classic; then exit 0; fi
haku_qs_ipc navigation "$operation"
