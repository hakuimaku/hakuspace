#!/usr/bin/env bash
# HAKU-DESC: Shows Classic theme actions for accent, palette and typography.
# HAKU-META: {"v":1,"scope":"classic","kind":"adapter","domain":"appearance","interface":"theme_rofi.sh"}
# HAKU-TAGS: theme, typography, rofi

# Classic theme frontend. Owns Rofi presentation/selection only and delegates
# all canonical theme mutation to the headless theme_ctl.sh backend.

# shellcheck source=/dev/null
source "${HAKU_BIN_DIR:-$HOME/.local/bin}/haku_state.sh" || exit 1
THEME_CTL="$HAKU_BIN_DIR/theme_ctl.sh"

pick_font_size() {
    local current choice size
    current="$("$THEME_CTL" get size)" || return 1
    choice="$(printf '%s\n' 10px 12px 14px 16px 18px | rofi -dmenu -sync -p "Font Size (Current: ${current}px)" -theme styles/menu.rasi -i)"
    [[ -z "$choice" ]] && return 0
    size="${choice//px/}"
    [[ "$size" =~ ^[0-9]+$ ]] || return 0
    "$THEME_CTL" set-size "$size"
}

pick_font() {
    local current choice
    current="$("$THEME_CTL" get font)" || return 1
    choice="$("$THEME_CTL" list-fonts | rofi -dmenu -sync -p "Font (Current: ${current})" -theme styles/menu.rasi -i)"
    [[ -z "$choice" ]] && return 0
    "$THEME_CTL" set-font "$choice"
}

pick_palette() {
    local req_file requested effective current_label selected_idx=0 i chosen_index
    req_file="$(haku_state_path theme.classic.palette)" || return 1
    requested="$(cat "$req_file" 2>/dev/null || printf 'auto')"
    effective="$("$THEME_CTL" palette)" || return 1
    if [[ "$requested" == "auto" || -z "$requested" ]]; then
        current_label="Auto -> ${effective}"
    else
        current_label="$effective"
    fi

    local -a PALETTE_IDS=(auto red orange yellow green blue indigo violet gray colorful)
    local -a PALETTE_LABELS=(
        "<span foreground='#b8b8b8'>◐</span>  Auto (Follow Wallpaper)"
        "<span foreground='#de9492'>██</span>  Red"
        "<span foreground='#deb192'>██</span>  Orange"
        "<span foreground='#dece92'>██</span>  Yellow"
        "<span foreground='#92de98'>██</span>  Green"
        "<span foreground='#92b5de'>██</span>  Blue"
        "<span foreground='#9592de'>██</span>  Indigo"
        "<span foreground='#be92de'>██</span>  Violet"
        "<span foreground='#b8b8b8'>██</span>  Gray"
        "<span foreground='#335f82'>▌</span><span foreground='#687e29'>▌</span><span foreground='#e1893f'>▌</span><span foreground='#7d3424'>▌</span>  Colorful"
    )
    for i in "${!PALETTE_IDS[@]}"; do
        if [[ "${PALETTE_IDS[$i]}" == "$requested" ]]; then
            selected_idx="$i"
            break
        fi
    done

    chosen_index="$(printf '%s\n' "${PALETTE_LABELS[@]}" | rofi \
        -dmenu \
        -sync \
        -i \
        -markup-rows \
        -format i \
        -selected-row "$selected_idx" \
        -p "Color Scheme (${current_label})" \
        -theme styles/theme.rasi)" || return 0
    [[ -n "$chosen_index" ]] || return 0

    if [[ "$chosen_index" =~ ^[0-9]+$ ]] && (( chosen_index >= 0 && chosen_index < ${#PALETTE_IDS[@]} )); then
        "$THEME_CTL" set-palette "${PALETTE_IDS[$chosen_index]}"
    fi
}

visual_ecosystem_component_state() {
    local component="$1" state_file val=1
    state_file="$(haku_state_path "theme.classic.visual-ecosystem-${component}")" || return 1
    if [[ -f "$state_file" ]]; then
        read -r val < "$state_file" || val=1
    fi
    case "${val,,}" in
        0|false|off|no) printf 'off\n' ;;
        *) printf 'on\n' ;;
    esac
}

visual_ecosystem_state() {
    local state_file val=1
    state_file="$(haku_state_path theme.classic.visual-ecosystem)" || return 1
    if [[ -f "$state_file" ]]; then
        read -r val < "$state_file" || val=1
    fi
    case "${val,,}" in
        0|false|off|no) printf 'off\n' ;;
        *) printf 'on\n' ;;
    esac
}

toggle_visual_ecosystem() {
    local current next state_file tmp
    current="$(visual_ecosystem_state)" || return 1
    state_file="$(haku_state_path theme.classic.visual-ecosystem)" || return 1
    mkdir -p "$(dirname -- "$state_file")" || return 1
    if [[ "$current" == on ]]; then
        next=0
    else
        next=1
    fi
    tmp="$(mktemp "${state_file}.XXXXXX")" || return 1
    if printf '%s\n' "$next" > "$tmp" && mv -f "$tmp" "$state_file"; then
        if [[ "$next" == 1 && -f "$HAKU_BIN_DIR/appearance_ctl.sh" ]]; then
            "$HAKU_BIN_DIR/appearance_ctl.sh" apply-mode light classic --force-managed || return 1
            "$HAKU_BIN_DIR/appearance_ctl.sh" sync-accent || true
        fi
        return 0
    fi
    rm -f "$tmp"
    return 1
}

toggle_visual_ecosystem_component() {
    local component="$1" current next state_file tmp
    current="$(visual_ecosystem_component_state "$component")" || return 1
    state_file="$(haku_state_path "theme.classic.visual-ecosystem-${component}")" || return 1
    mkdir -p "$(dirname -- "$state_file")" || return 1
    if [[ "$current" == on ]]; then
        next=0
    else
        next=1
    fi
    tmp="$(mktemp "${state_file}.XXXXXX")" || return 1
    if printf '%s\n' "$next" > "$tmp" && mv -f "$tmp" "$state_file"; then
        if [[ "$next" == 1 && "$(visual_ecosystem_state)" == on && -f "$HAKU_BIN_DIR/appearance_ctl.sh" ]]; then
            "$HAKU_BIN_DIR/appearance_ctl.sh" apply-mode light classic --force-managed || return 1
            if [[ "$component" == icons ]]; then
                "$HAKU_BIN_DIR/appearance_ctl.sh" sync-accent || true
            fi
        fi
        return 0
    fi
    rm -f "$tmp"
    return 1
}

pick_visual_ecosystem() {
    local eco_state gtk_state icons_state cursor_state choice menu_text
    while true; do
        eco_state="$(visual_ecosystem_state)" || eco_state=on
        menu_text="󰏘  Visual Ecosystem: ${eco_state^^}"
        if [[ "$eco_state" == on ]]; then
            gtk_state="$(visual_ecosystem_component_state gtk)" || gtk_state=on
            icons_state="$(visual_ecosystem_component_state icons)" || icons_state=on
            cursor_state="$(visual_ecosystem_component_state cursor)" || cursor_state=on
            menu_text+=$'\n'"  GTK: ${gtk_state^^}"
            menu_text+=$'\n'"󰀻  Icons: ${icons_state^^}"
            menu_text+=$'\n'"󰇀  Cursor: ${cursor_state^^}"
        fi
        choice="$(printf '%s\n' "$menu_text" | rofi -dmenu -sync -p "Visual Ecosystem" -theme styles/theme.rasi -i)" || return 0
        [[ -z "$choice" ]] && return 0
        case "$choice" in
            *"Visual Ecosystem:"*) toggle_visual_ecosystem ;;
            *"GTK:"*) toggle_visual_ecosystem_component gtk ;;
            *"Icons:"*) toggle_visual_ecosystem_component icons ;;
            *"Cursor:"*) toggle_visual_ecosystem_component cursor ;;
            *) return 0 ;;
        esac
    done
}

open_menu() {
    local choice eco_state eco_label
    eco_state="$(visual_ecosystem_state)" || eco_state=on
    if [[ "$eco_state" == on ]]; then
        eco_label="Visual Ecosystem: ON"
    else
        eco_label="Visual Ecosystem: OFF"
    fi
    choice="$(cat <<EOF_MENU | rofi -dmenu -sync -p "Change Theme" -theme styles/theme.rasi -i
  Change Color Scheme
  Change Font
  Change Font Size
󰏘  ${eco_label}
EOF_MENU
)"
    [[ -z "$choice" ]] && return 0

    case "$choice" in
        *"Change Color Scheme"*) pick_palette ;;
        *"Change Font Size"*) pick_font_size ;;
        *"Change Font"*) pick_font ;;
        *"Visual Ecosystem:"*) pick_visual_ecosystem ;;
    esac
}

print_help() {
    cat <<'EOF_HELP'
Usage: theme_rofi.sh [menu]
Classic Rofi frontend for HakuSpace theme selection.
EOF_HELP
}

case "${1:-menu}" in
    menu|--menu)
        open_menu
        ;;
    -h|--help)
        print_help
        ;;
    *)
        printf 'Invalid option. Use --help for usage information.\n' >&2
        exit 2
        ;;
esac
