#!/usr/bin/env bash
# HAKU-DESC: Migrates state and starts or restores the selected desktop backend and its startup services.
# HAKU-META: {"v":1,"scope":"shared","kind":"controller","domain":"session","interface":"session_start.sh"}
# HAKU-TAGS: startup, backend, migration

load_state() {
    source "${HAKU_BIN_DIR:-$HOME/.local/bin}/haku_backend_lib.sh" || return 1
    haku_state_migrate
}

startup_error() {
    printf 'session_start.sh: %s\n' "$*" >&2
}

run_optional() {
    local status=0
    "$@" || status=$?
    if (( status != 0 )); then
        startup_error "$* failed (exit $status)"
    fi
}

start_daemon() {
    if ! command -v "$1" >/dev/null; then
        startup_error "missing executable: $1"
        return 0
    fi
    "$@" </dev/null &
}

start_early() {
    # Select the idle owner before starting either shell.
    "$HAKU_BIN_DIR/idle_backend_ctl.sh" reconcile || return 1
    # Reconcile installed assets after updates or restores without failing login.
    if [[ -x "$HAKU_BIN_DIR/appearance_ctl.sh" ]]; then
        run_optional "$HAKU_BIN_DIR/appearance_ctl.sh" apply
    fi
    if [[ -x "$HAKU_BIN_DIR/theme_ctl.sh" ]]; then
        run_optional "$HAKU_BIN_DIR/theme_ctl.sh" apply
    fi
    if haku_backend_is "classic"; then
        gsettings set org.gnome.desktop.interface color-scheme prefer-light >/dev/null 2>&1 || true
        run_optional python3 "$HAKU_BIN_DIR/kitty_theme_ctl.py" dark
        if ! pgrep -u "$EUID" -x swaync >/dev/null; then
            start_daemon swaync
        fi
    else
        pkill -u "$EUID" -x swaync || true
        rm -f /tmp/cava-layer.pid

        if ! pgrep -u "$EUID" -f '(^|[[:space:]])([^[:space:]]*/)?qs_supervisor\.sh([[:space:]]|$)' >/dev/null; then
            run_optional setsid -f "$HAKU_BIN_DIR/qs_supervisor.sh" </dev/null >>"$(haku_runtime_dir)/qs.log" 2>&1
        fi

        local i
        for ((i = 0; i < 3; i++)); do
            sleep 1
            if timeout 1s qs -c hakuspace ipc call shell ping 2>/dev/null | grep -q "pong"; then
                return 0
            fi
        done
        startup_error 'Hikai did not answer the startup health check'
    fi
    return 0
}

start_session() {
    local wm=$1 early_status=0

    run_optional timeout 5s dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP
    run_optional timeout 5s systemctl --user import-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP
    if [[ "$wm" == labwc ]]; then
        run_optional timeout 5s systemctl --user --no-block start labwc-session.target
    fi
    if [[ -x "$HAKU_BIN_DIR/display_share_ctl.py" ]]; then
        run_optional "$HAKU_BIN_DIR/display_share_ctl.py" restore
    fi

    if ! pgrep -u "$EUID" -f '^([^[:space:]]*/)?polkit-mate-authentication-agent-1([[:space:]]|$)' >/dev/null; then
        start_daemon "$HAKU_BIN_DIR/polkit_start.sh"
    fi
    run_optional "$HAKU_BIN_DIR/clipboard_ctl.sh" ensure-watchers
    if ! pgrep -u "$EUID" -x nm-applet >/dev/null; then
        start_daemon nm-applet --indicator
    fi
    if ! pgrep -u "$EUID" -x blueman-applet >/dev/null; then
        start_daemon blueman-applet
    fi
    if ! pgrep -u "$EUID" -x fcitx5 >/dev/null; then
        start_daemon fcitx5 -d
    fi

    start_early || early_status=$?
    if (( early_status != 0 )); then
        startup_error 'could not reconcile idle ownership for the selected shell'
    fi

    run_optional "$HAKU_BIN_DIR/wallpaper_resume.sh" &
    (
        run_optional "$HAKU_BIN_DIR/statusbar_manager.sh"
        run_optional "$HAKU_BIN_DIR/appbar_ctl.sh" --startup
    ) &
    run_optional "$HAKU_BIN_DIR/desktop_icons_manager.sh" --startup &
    run_optional "$HAKU_BIN_DIR/nightlight_toggle.sh" --startup &
    run_optional "$HAKU_BIN_DIR/welcome.sh" &
    return "$early_status"
}

startup_once() {
    local runtime=${XDG_RUNTIME_DIR:-/run/user/$EUID}
    local socket=${WAYLAND_DISPLAY:-}
    local wm=${1:-${XDG_CURRENT_DESKTOP:-}} identity socket_hash claim status=0
    if [[ -z "$socket" ]]; then
        startup_error '--startup requires WAYLAND_DISPLAY'
        return 1
    fi
    [[ "$socket" == /* ]] || socket="$runtime/$socket"
    socket=$(realpath -e -- "$socket") || return 1
    [[ -S "$socket" ]] || { startup_error "not a Wayland socket: $socket"; return 1; }
    identity=$(stat -Lc '%d:%i:%w' -- "$socket") || return 1
    socket_hash=$(sha256sum <<< "$socket") || return 1

    mkdir -p -- "$runtime/hakuspace" || return 1
    claim="$runtime/hakuspace/startup-${socket_hash%% *}.lock"
    exec 9<>"$claim" || return 1
    flock -n -E 75 9 || status=$?
    (( status != 75 )) || return 0
    (( status == 0 )) || return "$status"
    [[ $(< "$claim") != "$identity" ]] || return 0

    # A failed migration can be retried. Once startup is claimed, replaying it
    # could restart services that already own desktop resources.
    load_state 9>&- || return 1
    exec >>"$runtime/hakuspace/session-start.log" 2>&1 || return 1
    if [[ "${wm,,}" == hyprland && -x "$HAKU_BIN_DIR/hyprland_mode_ctl.sh" ]]; then
        run_optional "$HAKU_BIN_DIR/hyprland_mode_ctl.sh" reconcile 9>&-
    fi
    printf '%s\n' "$identity" > "$claim" || return 1

    # Keep the flock in this shell so the launched services cannot inherit it.
    (
        exec 9>&-
        start_session "${wm,,}"
    )
}

case ${1:-} in
    --startup)
        (( $# <= 2 )) || exit 2
        startup_once "${2:-}"
        ;;
    --early)
        load_state && start_early
        ;;
    '')
        load_state
        ;;
    *)
        startup_error 'usage: session_start.sh --startup [WM] or --early'
        exit 2
        ;;
esac
