#!/usr/bin/env bash
# HAKU-DESC: Opens or clears the Haku desktop widgets using Kitty and compositor-specific placement.
# HAKU-META: {"v":1,"scope":"facade","kind":"command","domain":"widgets","interface":"haku.sh"}
# HAKU-TAGS: haku, desktop, widgets

# Include Font Size Settings
[ -f "$HOME/hakucfg/setting.sh" ] && source "$HOME/hakucfg/setting.sh"

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        cat <<'EOF'
Usage: haku.sh [OPTION]
Open or clear the Haku desktop widgets.

Options:
    --clear             Close all Haku windows
    --do-not-exit       Do not exit after opening windows (useful for debugging)
    -h, --help          Show this help message
EOF
        exit 0
fi

need() { command -v "$1" >/dev/null 2>&1 || { echo "$1 is required"; exit 1; }; }

# Check dependencies
need kitty
need cava
need tty-clock
need lavat
need jq

# Main
HAKU_CLOCK_FONT_SIZE=${HAKU_CLOCK_FONT_SIZE:-10}
HAKU_GENERAL_FONT_SIZE=${HAKU_GENERAL_FONT_SIZE:-11}
HAKU_TERMINAL_FONT_SIZE=${HAKU_TERMINAL_FONT_SIZE:-14}

spawn() { ( setsid "$@" & ) >/dev/null 2>&1; }

clear() {
    PIDS=$(pgrep -f "seycava|seylavat|seyclock|seycmd")

    for pid in $PIDS; do
        echo "Killing window with PID: $pid"
        kill -9 "$pid"
    done
}

cava() {
    spawn kitty --title "hakucava" --class "seycava" -o font_size=$HAKU_GENERAL_FONT_SIZE sh -c "cava"
    sleep 0.3
}

lavat() {
    spawn kitty --title "hakulavat" --class "seylavat" -o font_size=$HAKU_GENERAL_FONT_SIZE sh -c "lavat -c white -k white -r1"
    sleep 0.3
}

clock() {
    spawn kitty --title "hakuclock" --class "seyclock" -o font_size=$HAKU_CLOCK_FONT_SIZE sh -c "tty-clock -c -C 7 -r -b"
    sleep 0.3
}

cmd() {
    spawn kitty --title "hakucmd" --class "seycmd" -o font_size=$HAKU_TERMINAL_FONT_SIZE --hold fastfetch
    sleep 0.3
}


if [[ $1 == "--clear" ]]; then
    clear
    exit 0
fi

# Main

# Exec for Hyprland
if [[ $XDG_CURRENT_DESKTOP == "Hyprland" ]]; then
    MY_INFO=$(hyprctl activewindow -j)
    MY_ADDR=$(echo "$MY_INFO" | jq -r '.pid')
    LAYOUT=$(hyprctl activeworkspace -j | jq -r '.tiledLayout')
    
    clear
    sleep 0.1

        
    hyprctl eval "hl.dispatch(hl.dsp.window.float({ window = 'pid:${MY_ADDR}' }))"
    hyprctl eval "hl.dispatch(hl.dsp.window.resize({ x = 600, y = 300, window = 'pid:${MY_ADDR}' }))"

    if [[ $LAYOUT == "scrolling" ]]; then
        cmd
        clock
        hyprctl eval 'hl.dispatch(hl.dsp.focus({ window = "class:seyclock" }))'
        lavat
        hyprctl eval 'hl.dispatch(hl.dsp.focus({ window = "class:seyclock" }))'
        hyprctl eval 'hl.dispatch(hl.dsp.layout("consume"))'
        cava
        hyprctl eval 'hl.dispatch(hl.dsp.focus({ window = "class:seyclock" }))'
        hyprctl eval 'hl.dispatch(hl.dsp.layout("consume"))'
        hyprctl eval 'hl.dispatch(hl.dsp.focus({ window = "class:seycmd" }))'
    elif [[ $LAYOUT == "dwindle" ]]; then
        clock
        cmd
        hyprctl eval 'hl.dispatch(hl.dsp.window.move({ direction = "left", window = "class:seycmd" }))'
        hyprctl eval 'hl.dispatch(hl.dsp.focus({ window = "class:seyclock" }))'
        lavat
        hyprctl eval 'hl.dispatch(hl.dsp.window.move({ direction = "right", window = "class:seylavat" }))'
        hyprctl eval 'hl.dispatch(hl.dsp.focus({ window = "class:seylavat" }))'
        cava
        hyprctl eval 'hl.dispatch(hl.dsp.window.move({ direction = "right", window = "class:seycava" }))'
        hyprctl eval 'hl.dispatch(hl.dsp.window.move({ direction = "up", window = "class:seylavat" }))'
        hyprctl eval 'hl.dispatch(hl.dsp.focus({ window = "class:seycmd" }))'
    elif [[ $LAYOUT == "master" ]]; then
        cava
        lavat
        clock
        cmd
        hyprctl eval 'hl.dispatch(hl.dsp.focus({ window = "class:seycmd" }))'
    fi

    hyprctl eval "hl.dsp.exec_cmd('hyprctl keyword input:follow_mouse 1')"
    
    if [[ $1 != "--do-not-exit" ]]; then
        kill -9 $PPID
    fi

    exit 0
fi

# Exec for Niri
if [[ $XDG_CURRENT_DESKTOP == "niri" ]]; then
    clear
    sleep 0.1

    cmd

    clock

    lavat
    niri msg action focus-column-left
    niri msg action consume-window-into-column
    
    cava
    niri msg action focus-column-left
    niri msg action consume-window-into-column

    niri msg action focus-column-left

    if [[ $1 != "--do-not-exit" ]]; then
        kill -9 $PPID
    fi

    exit 0
fi

# Exec for Mango
if [[ $XDG_CURRENT_DESKTOP == "mango" ]]; then
    clear
    sleep 0.05

    get_client_id_by_appid() {
        local appid="$1"
        mmsg get all-clients | jq -r --arg a "$appid" '
          (.clients // []) | map(select(.appid == $a)) | last | (.id // empty)
        '
    }

    wait_client_id_by_appid() {
        local appid="$1"
        local i id
        for ((i=0; i<50; i++)); do
            id="$(get_client_id_by_appid "$appid")"
            [[ -n "$id" && "$id" != "null" ]] && { echo "$id"; return 0; }
            sleep 0.02
        done
        return 1
    }

    stack_id() {
        local id="$1"
        local dir="${2:-right}"
        [[ -n "$id" ]] && mmsg dispatch scroller_stack,"$dir" client,"$id" >/dev/null 2>&1
    }

    cmd
    cmd_id="$(wait_client_id_by_appid "seycmd")"

    clock
    clock_id="$(wait_client_id_by_appid "seyclock")"

    lavat
    lavat_id="$(wait_client_id_by_appid "seylavat")"
    stack_id "$lavat_id" "left"
    sleep 0.2

    cava
    cava_id="$(wait_client_id_by_appid "seycava")"
    stack_id "$cava_id" "left"
    sleep 0.2

    if [[ $1 != "--do-not-exit" ]]; then
        kill -9 $PPID
    fi

    exit 0
fi

# Exec for Labwc
if [[ $XDG_CURRENT_DESKTOP == "labwc" ]]; then
    clear
    sleep 0.1

    cava
    clock
    cmd

    if [[ $1 != "--do-not-exit" ]]; then
        kill -9 $PPID
    fi

    exit 0
fi

echo "No supported window manager detected. Exiting."