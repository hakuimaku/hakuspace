#!/usr/bin/env bash
# HAKU-DESC: Shows Classic theme actions for accent, palette and typography.
# HAKU-META: {"v":1,"scope":"classic","kind":"adapter","domain":"appearance","interface":"theme_rofi.sh"}
# HAKU-TAGS: theme, typography, rofi

# Classic theme frontend. Owns Rofi presentation/selection only and delegates
# all canonical theme mutation to the headless theme_ctl.sh backend.

# shellcheck source=/dev/null
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${HAKU_BIN_DIR:-$HOME/.local/bin}/haku_state.sh" || exit 1
THEME_CTL="$HAKU_BIN_DIR/theme_ctl.sh"
HIKAI_SETTINGS_CTL="$HAKU_BIN_DIR/hikai_settings_ctl.py"
[[ -f "$HIKAI_SETTINGS_CTL" ]] || HIKAI_SETTINGS_CTL="$SCRIPT_DIR/../hikai/hikai_settings_ctl.py"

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

visual_ecosystem_key() {
    case "${1:-}" in
        ""|master) printf 'visualEcosystem\n' ;;
        gtk) printf 'visualEcosystemGtk\n' ;;
        icons) printf 'visualEcosystemIcons\n' ;;
        cursor) printf 'visualEcosystemCursor\n' ;;
        *) return 1 ;;
    esac
}

read_visual_ecosystem_key() {
    local key="$1" val=true
    if [[ -f "$HIKAI_SETTINGS_CTL" ]]; then
        val="$(python3 "$HIKAI_SETTINGS_CTL" read 2>/dev/null | jq -r --arg k "$key" 'if (.values.appearance[$k] | type) == "boolean" then .values.appearance[$k] else true end' 2>/dev/null || echo true)"
    fi
    if [[ "$val" == false ]]; then
        printf 'off\n'
    else
        printf 'on\n'
    fi
}

write_visual_ecosystem_key() {
    local key="$1" next_bool="$2"
    [[ -f "$HIKAI_SETTINGS_CTL" ]] || return 1
    HAKUSPACE_HIKAI_SETTINGS_JSON="{\"appearance\":{\"${key}\":${next_bool}}}" \
        python3 "$HIKAI_SETTINGS_CTL" write >/dev/null
}

visual_ecosystem_component_state() {
    local key
    key="$(visual_ecosystem_key "$1")" || return 1
    read_visual_ecosystem_key "$key"
}

visual_ecosystem_state() {
    read_visual_ecosystem_key visualEcosystem
}

toggle_visual_ecosystem() {
    local current next_bool
    current="$(visual_ecosystem_state)" || return 1
    if [[ "$current" == on ]]; then
        next_bool=false
    else
        next_bool=true
    fi
    write_visual_ecosystem_key visualEcosystem "$next_bool" || return 1
    if [[ "$next_bool" == true && -f "$HAKU_BIN_DIR/appearance_ctl.sh" ]]; then
        "$HAKU_BIN_DIR/appearance_ctl.sh" apply-mode light classic --force-managed || return 1
        "$HAKU_BIN_DIR/appearance_ctl.sh" sync-accent || true
    fi
}

toggle_visual_ecosystem_component() {
    local component="$1" key current next_bool
    key="$(visual_ecosystem_key "$component")" || return 1
    current="$(read_visual_ecosystem_key "$key")" || return 1
    if [[ "$current" == on ]]; then
        next_bool=false
    else
        next_bool=true
    fi
    write_visual_ecosystem_key "$key" "$next_bool" || return 1
    if [[ "$next_bool" == true && "$(visual_ecosystem_state)" == on && -f "$HAKU_BIN_DIR/appearance_ctl.sh" ]]; then
        "$HAKU_BIN_DIR/appearance_ctl.sh" apply-mode light classic --force-managed || return 1
        if [[ "$component" == icons ]]; then
            "$HAKU_BIN_DIR/appearance_ctl.sh" sync-accent || true
        fi
    fi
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
