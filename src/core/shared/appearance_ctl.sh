#!/usr/bin/env bash
# HAKU-DESC: Reports and applies selected GTK, icon, cursor and accent settings for the active shell.
# HAKU-META: {"v":1,"scope":"shared","kind":"controller","domain":"appearance","interface":"appearance_ctl.sh"}
# HAKU-TAGS: gtk, icons, cursor
# Appearance policy for optional assets; the safe accent engine is HakuSpace core.
set -u
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "${HAKU_BIN_DIR:-$HOME/.local/bin}/haku_state.sh" ]]; then
    source "${HAKU_BIN_DIR:-$HOME/.local/bin}/haku_state.sh" || exit 1
    source "$HAKU_BIN_DIR/haku_appearance.sh" || exit 1
else
    source "$SCRIPT_DIR/../lib/haku_state.sh" || exit 1
    source "$SCRIPT_DIR/../lib/haku_appearance.sh" || exit 1
fi
export PATH="$HAKU_BIN_DIR:$SCRIPT_DIR:$PATH"
case "$HAKU_ICON_ACCENT_MODE" in
    auto|on|off) ;;
    *) printf 'appearance: invalid HAKU_ICON_ACCENT_MODE: %s\n' "$HAKU_ICON_ACCENT_MODE" >&2; exit 2 ;;
esac

resolve_engine() {
    local candidate
    for candidate in "$HAKU_BIN_DIR/haku_icon_accent.py" "$SCRIPT_DIR/haku_icon_accent.py"; do
        if [[ -f "$candidate" ]]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    printf 'appearance: broken HakuSpace deployment: haku_icon_accent.py missing\n' >&2
    return 1
}

# Resolve the shared native-settings helper in deployed layout.
resolve_settings_helper() {
    local candidate
    for candidate in "$HAKU_BIN_DIR/appearance_settings.py" "$SCRIPT_DIR/appearance_settings.py"; do
        if [[ -f "$candidate" ]]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    printf 'appearance: GTK settings helper unavailable\n' >&2
    return 1
}

# Read the currently persisted cursor theme before applying a backend/mode change.
read_current_cursor_theme() {
    local conf="${XDG_CONFIG_HOME:-$HOME/.config}/environment.d/90-hakuspace-cursor.conf" line val
    if command -v gsettings >/dev/null 2>&1; then
        val="$(gsettings get org.gnome.desktop.interface cursor-theme 2>/dev/null || true)"
        val="${val#\'}"
        val="${val%\'}"
        if [[ -n "$val" && "$val" != *"'"* && "$val" != *$'\n'* ]]; then
            printf '%s\n' "$val"
            return 0
        fi
    fi
    if [[ -f "$conf" && ! -L "$conf" ]]; then
        while IFS= read -r line; do
            if [[ "$line" == XCURSOR_THEME=* ]]; then
                printf '%s\n' "${line#XCURSOR_THEME=}"
                return 0
            fi
        done < "$conf"
    fi
    printf '%s\n' "$HAKU_CURSOR_THEME"
}

# User-selected third-party themes take precedence over the built-in defaults.
load_selected_themes() {
    local helper selected
    helper="$(resolve_settings_helper)" || return 1
    selected="$(python3 "$helper" current)" || return 1
    # Keep observed selection separate from the special system-icon policy.
    SELECTED_THEMES="$selected"
    HAKU_GTK_THEME="$(jq -r '.gtk' <<< "$selected")" || return 1
    if [[ "$HAKU_ICON_THEME" != system ]]; then
        HAKU_ICON_THEME="$(jq -r '.icons' <<< "$selected")" || return 1
    fi
    CURRENT_CURSOR_THEME="$(read_current_cursor_theme)"
    if [[ "${HAKU_CURSOR_EXPLICIT:-0}" == 0 && -n "$CURRENT_CURSOR_THEME" ]]; then
        HAKU_CURSOR_THEME="$CURRENT_CURSOR_THEME"
    fi
}

asset_warning() {
    printf 'appearance: warning: %s\n' "$*" >&2
    [[ "${HAKUSPACE_STRICT_ASSETS:-0}" != 1 ]]
}

cursor_directory() {
    local root
    for root in "$HOME/.icons" "${XDG_DATA_HOME:-$HOME/.local/share}/icons" /usr/local/share/icons /usr/share/icons; do
        if [[ -f "$root/$HAKU_CURSOR_THEME/index.theme" ]]; then
            printf '%s\n' "$root/$HAKU_CURSOR_THEME"
            return 0
        fi
    done
    return 1
}

gtk_directory() {
    local root
    for root in "$HOME/.themes" "${XDG_DATA_HOME:-$HOME/.local/share}/themes" /usr/local/share/themes /usr/share/themes; do
        if [[ -f "$root/$HAKU_GTK_THEME/index.theme" ]]; then
            printf '%s\n' "$root/$HAKU_GTK_THEME"
            return 0
        fi
    done
    return 1
}
gtk_installed() { gtk_directory >/dev/null; }

# Read validated Hikai preferences only when Hikai is the committed backend.
effective_backend() {
    local backend=hikai
    if [[ -f "$HOME/.local/state/hakuspace/state/[shell].backend" ]]; then
        read -r backend < "$HOME/.local/state/hakuspace/state/[shell].backend"
    fi
    case "$backend" in
        classic) echo classic ;;
        *) echo hikai ;;
    esac
}

_HIKAI_SETTINGS_CACHE=""
_HIKAI_SETTINGS_LOADED=0

load_hikai_settings_cache() {
    if [[ "$_HIKAI_SETTINGS_LOADED" == 1 ]]; then
        return 0
    fi
    _HIKAI_SETTINGS_LOADED=1
    local hikai_ctl="$HAKU_BIN_DIR/hikai_settings_ctl.py"
    [[ -f "$hikai_ctl" ]] || hikai_ctl="$SCRIPT_DIR/../hikai/hikai_settings_ctl.py"
    if [[ -f "$hikai_ctl" ]]; then
        _HIKAI_SETTINGS_CACHE="$(python3 "$hikai_ctl" read 2>/dev/null || true)"
    fi
}

# Read explicit per-backend visual ecosystem toggle; missing state defaults to enabled.
visual_ecosystem_enabled() {
    local backend="${1:-$(effective_backend)}" state_file val
    if [[ "$backend" == classic ]]; then
        state_file="$(haku_state_path theme.classic.visual-ecosystem 2>/dev/null)" || return 0
        if [[ -f "$state_file" ]]; then
            read -r val < "$state_file" || val=1
            case "${val,,}" in
                0|false|off|no) return 1 ;;
                *) return 0 ;;
            esac
        fi
        return 0
    fi
    load_hikai_settings_cache
    if [[ -n "$_HIKAI_SETTINGS_CACHE" ]]; then
        val="$(jq -r 'if (.values.appearance.visualEcosystem | type) == "boolean" then .values.appearance.visualEcosystem else true end' <<< "$_HIKAI_SETTINGS_CACHE" 2>/dev/null || echo true)"
        [[ "$val" != false ]]
        return $?
    fi
    return 0
}

visual_ecosystem_component_enabled() {
    local component="$1" backend="${2:-$(effective_backend)}" state_file val key
    if ! visual_ecosystem_enabled "$backend"; then
        return 1
    fi
    if [[ "$backend" == classic ]]; then
        case "$component" in
            gtk|icons|cursor) key="theme.classic.visual-ecosystem-${component}" ;;
            *) return 1 ;;
        esac
        state_file="$(haku_state_path "$key" 2>/dev/null)" || return 0
        if [[ -f "$state_file" ]]; then
            read -r val < "$state_file" || val=1
            case "${val,,}" in
                0|false|off|no) return 1 ;;
                *) return 0 ;;
            esac
        fi
        return 0
    fi
    case "$component" in
        gtk) key=visualEcosystemGtk ;;
        icons) key=visualEcosystemIcons ;;
        cursor) key=visualEcosystemCursor ;;
        *) return 1 ;;
    esac
    load_hikai_settings_cache
    if [[ -n "$_HIKAI_SETTINGS_CACHE" ]]; then
        val="$(jq -r --arg k "$key" 'if (.values.appearance[$k] | type) == "boolean" then .values.appearance[$k] else true end' <<< "$_HIKAI_SETTINGS_CACHE" 2>/dev/null || echo true)"
        [[ "$val" != false ]]
        return $?
    fi
    return 0
}

validate_theme_name() {
    local name="$1"
    [[ -n "$name" && "$name" != "." && "$name" != ".." && "$name" != */* && "$name" != *$'\n'* && "$name" != *$'\r'* ]]
}

gtk_theme_exists() {
    local name="$1" root
    validate_theme_name "$name" || return 1
    for root in "$HOME/.themes" "${XDG_DATA_HOME:-$HOME/.local/share}/themes" /usr/local/share/themes /usr/share/themes; do
        if [[ -d "$root/$name" ]] && { [[ -d "$root/$name/gtk-3.0" ]] || [[ -d "$root/$name/gtk-4.0" ]] || [[ -f "$root/$name/index.theme" ]]; }; then
            printf '%s\n' "$root/$name"
            return 0
        fi
    done
    return 1
}

icon_theme_exists() {
    local name="$1" root
    validate_theme_name "$name" || return 1
    for root in "$HOME/.icons" "${XDG_DATA_HOME:-$HOME/.local/share}/icons" /usr/local/share/icons /usr/share/icons; do
        if [[ -f "$root/$name/index.theme" ]]; then
            printf '%s\n' "$root/$name"
            return 0
        fi
    done
    return 1
}

cursor_theme_exists() {
    local name="$1" root
    validate_theme_name "$name" || return 1
    for root in "$HOME/.icons" "${XDG_DATA_HOME:-$HOME/.local/share}/icons" /usr/local/share/icons /usr/share/icons; do
        if [[ -d "$root/$name/cursors" ]]; then
            printf '%s\n' "$root/$name"
            return 0
        fi
    done
    return 1
}

read_current_cursor_size() {
    local conf="${XDG_CONFIG_HOME:-$HOME/.config}/environment.d/90-hakuspace-cursor.conf" line val
    if command -v gsettings >/dev/null 2>&1; then
        val="$(gsettings get org.gnome.desktop.interface cursor-size 2>/dev/null || true)"
        val="$(grep -oE '[1-9][0-9]*' <<< "$val" | head -n1 || true)"
        if [[ -n "$val" ]]; then
            printf '%s\n' "$val"
            return 0
        fi
    fi
    if [[ -f "$conf" && ! -L "$conf" ]]; then
        while IFS= read -r line; do
            if [[ "$line" == XCURSOR_SIZE=* ]]; then
                val="${line#XCURSOR_SIZE=}"
                if [[ "$val" =~ ^[1-9][0-9]*$ ]]; then
                    printf '%s\n' "$val"
                    return 0
                fi
            fi
        done < "$conf"
    fi
    printf '%s\n' "${HAKU_CURSOR_SIZE:-24}"
}

apply_cursor_everywhere() {
    local cursor_theme="$1" cursor_size="$2" reload_compositor="${3:-0}"
    local helper config_dir="${XDG_CONFIG_HOME:-$HOME/.config}" directory temporary failed=0
    local schema=org.gnome.desktop.interface
    if command -v gsettings >/dev/null 2>&1 && gsettings list-schemas | grep -qx "$schema"; then
        gsettings set "$schema" cursor-theme "$cursor_theme" || { asset_warning 'Cannot set cursor-theme' || failed=1; }
        gsettings set "$schema" cursor-size "$cursor_size" || { asset_warning 'Cannot set cursor-size' || failed=1; }
    fi
    helper="$(resolve_settings_helper)" || return 1
    python3 "$helper" cursor "$cursor_theme" "$cursor_size" || return 1

    directory="$config_dir/environment.d"
    mkdir -p "$directory" || return 1
    temporary="$(mktemp "$directory/90-hakuspace-cursor.conf.XXXXXX")" || return 1
    if ! printf 'XCURSOR_THEME=%s\nXCURSOR_SIZE=%s\n' "$cursor_theme" "$cursor_size" > "$temporary" ||
            ! chmod 0644 "$temporary" ||
            ! mv -f "$temporary" "$directory/90-hakuspace-cursor.conf"; then
        rm -f "$temporary"
        return 1
    fi

    local default_dir="$HOME/.icons/default"
    if [[ ! -L "$default_dir" && ! -L "$default_dir/index.theme" ]]; then
        mkdir -p "$default_dir" || return 1
        temporary="$(mktemp "$default_dir/index.theme.XXXXXX")" || return 1
        if ! printf '[Icon Theme]\nName=Default\nComment=Default Cursor Theme\nInherits=%s\n' "$cursor_theme" > "$temporary" ||
                ! chmod 0644 "$temporary" ||
                ! mv -f "$temporary" "$default_dir/index.theme"; then
            rm -f "$temporary"
            return 1
        fi
    fi

    local labwc_dir="$config_dir/labwc"
    if [[ -d "$labwc_dir" ]]; then
        local labwc_env_dir="$labwc_dir/environment.d"
        mkdir -p "$labwc_env_dir" || return 1
        temporary="$(mktemp "$labwc_env_dir/90-hakuspace-cursor.env.XXXXXX")" || return 1
        if ! printf 'XCURSOR_THEME=%s\nXCURSOR_SIZE=%s\n' "$cursor_theme" "$cursor_size" > "$temporary" ||
                ! chmod 0644 "$temporary" ||
                ! mv -f "$temporary" "$labwc_env_dir/90-hakuspace-cursor.env"; then
            rm -f "$temporary"
            return 1
        fi
    fi

    if [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
        if command -v systemctl >/dev/null 2>&1; then
            systemctl --user set-environment \
                "XCURSOR_THEME=$cursor_theme" \
                "XCURSOR_SIZE=$cursor_size" \
                "HYPRCURSOR_THEME=$cursor_theme" \
                "HYPRCURSOR_SIZE=$cursor_size" >/dev/null 2>&1 || true
        fi
        if command -v dbus-update-activation-environment >/dev/null 2>&1; then
            dbus-update-activation-environment --systemd \
                "XCURSOR_THEME=$cursor_theme" \
                "XCURSOR_SIZE=$cursor_size" \
                "HYPRCURSOR_THEME=$cursor_theme" \
                "HYPRCURSOR_SIZE=$cursor_size" >/dev/null 2>&1 || true
        fi
    fi
    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && command -v hyprctl >/dev/null 2>&1; then
        hyprctl setcursor "$cursor_theme" "$cursor_size" || { asset_warning 'Hyprland cursor activation failed' || failed=1; }
    fi
    local rt_dir="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/hakuspace"
    if [[ -d "$rt_dir" && -w "$rt_dir" ]]; then
        printf '%s\n' "$cursor_theme" > "$rt_dir/cursor-changed" 2>/dev/null || true
    fi
    if [[ "$reload_compositor" == 1 ]]; then
        local gen_style="$HAKU_BIN_DIR/gen_style.sh" reload_cfg="$HAKU_BIN_DIR/reload_config.sh"
        [[ -x "$gen_style" ]] || gen_style="$SCRIPT_DIR/gen_style.sh"
        [[ -x "$reload_cfg" ]] || reload_cfg="$SCRIPT_DIR/../lib/reload_config.sh"
        if [[ -x "$gen_style" ]]; then
            "$gen_style" >/dev/null 2>&1 || true
        fi
        if [[ -x "$reload_cfg" ]]; then
            "$reload_cfg" >/dev/null 2>&1 || true
        fi
    fi
    return "$failed"
}

effective_mode() {
    local backend="" settings
    if [[ -f "$HOME/.local/state/hakuspace/state/[shell].backend" ]]; then
        read -r backend < "$HOME/.local/state/hakuspace/state/[shell].backend"
    fi
    if [[ "$backend" == classic ]]; then
        echo light
        return
    fi
    if [[ "$backend" != hikai ]]; then
        echo dark
        return
    fi
    local hikai_ctl="$HAKU_BIN_DIR/hikai_settings_ctl.py"
    [[ -f "$hikai_ctl" ]] || hikai_ctl="$SCRIPT_DIR/../hikai/hikai_settings_ctl.py"
    if [[ -f "$hikai_ctl" ]]; then
        settings="$(python3 "$hikai_ctl" read)" || return 1
        jq -er '.values.appearance.colorMode | select(. == "dark" or . == "light")' <<< "$settings"
        return $?
    fi
    printf 'appearance: Hikai settings controller unavailable\n' >&2
    return 1
}
# Share icon discovery and managed-target validation across every operation.
resolve_icons_helper() {
    local candidate
    for candidate in "$HAKU_BIN_DIR/appearance_icons.py" "$SCRIPT_DIR/appearance_icons.py"; do
        if [[ -f "$candidate" ]]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    printf 'appearance: icon resolver unavailable\n' >&2
    return 1
}

icon_resolution() {
    local helper
    helper="$(resolve_icons_helper)" || return 1
    python3 "$helper" "$HAKU_ICON_THEME" "$HAKU_ICON_ACCENT_MODE"
}

icon_directory() {
    icon_resolution | jq -er '.directory // empty'
}

icons_installed() { [[ "$HAKU_ICON_THEME" == system ]] || icon_directory >/dev/null; }
cursor_installed() { cursor_directory >/dev/null; }

# Paths and variants come from the same validated resolver snapshot.
icon_accent_targets() {
    local path variant
    while IFS=$'\t' read -r path variant; do
        if [[ "$variant" == light ]]; then
            printf '%s\t%s\n' "$path" "$ACCENT_LIGHT"
        else
            printf '%s\t%s\n' "$path" "$ACCENT_DARK"
        fi
    done < <(jq -r '.targets[] | [.directory, .variant] | @tsv' <<< "$1")
}

icon_accent_status() {
    local resolution policy engine result path accent
    resolution="$(icon_resolution)" || { echo error; return; }
    policy="$(jq -r '.policy' <<< "$resolution")"
    if [[ "$policy" != active ]]; then
        printf '%s\n' "$policy"
        return
    fi
    engine="$(resolve_engine)" || { echo error; return; }
    while IFS=$'\t' read -r path accent; do
        if python3 "$engine" apply --theme-dir "$path" --accent "$accent" --no-backup --dry-run >/dev/null 2>&1; then
            continue
        else
            result=$?
        fi
        if [[ "$result" == 4 ]]; then echo not-applicable; else echo error; fi
        return
    done < <(icon_accent_targets "$resolution")
    echo active
}

status() {
    if [[ -f "$HAKU_BIN_DIR/haku_theme.sh" ]]; then
        source "$HAKU_BIN_DIR/haku_theme.sh" || return 1
    else
        source "$SCRIPT_DIR/../lib/haku_theme.sh" || return 1
    fi
    printf 'gtk_theme=%s\nicon_theme=%s\ncursor_theme=%s\ncursor_size=%s\naccent=%s\n' \
        "$HAKU_GTK_THEME" "$HAKU_ICON_THEME" "$HAKU_CURSOR_THEME" "$HAKU_CURSOR_SIZE" "$(theme_state_value accent)"
    if appearance_is_managed_icons "$HAKU_ICON_THEME"; then
        echo icon_theme_mode=managed
    else
        echo icon_theme_mode=external
    fi
    printf 'icon_accent_mode=%s\nicon_accent_status=%s\n' "$HAKU_ICON_ACCENT_MODE" "$(icon_accent_status)"
    printf 'icon_accent_dark=%s\nicon_accent_light=%s\n' "$ACCENT_DARK" "$ACCENT_LIGHT"
    local mode backend
    mode="$(effective_mode)" || return 1
    backend="$(effective_backend)"
    if visual_ecosystem_enabled "$backend"; then
        echo visual_ecosystem=on
    else
        echo visual_ecosystem=off
    fi
    for component in gtk icons cursor; do
        if visual_ecosystem_component_enabled "$component" "$backend"; then
            printf 'visual_ecosystem_%s=on\n' "$component"
        else
            printf 'visual_ecosystem_%s=off\n' "$component"
        fi
    done
    printf 'effective_mode=%s\ngtk_theme_effective=%s\nicon_theme_effective=%s\n' \
        "$mode" "$(appearance_gtk_theme_for_mode "$mode" "$backend")" "$(appearance_icon_theme_for_mode "$mode" "$backend")"
    local component
    for component in gtk_installed icons_installed cursor_installed; do
        if "$component"; then printf '%s=yes\n' "$component"; else printf '%s=no\n' "$component"; fi
    done
}

verify() {
    local component failed=0
    for component in gtk_installed icons_installed cursor_installed; do
        case "$component" in
            gtk_installed) appearance_is_managed_gtk "$HAKU_GTK_THEME" || continue ;;
            icons_installed) appearance_is_managed_icons "$HAKU_ICON_THEME" || continue ;;
        esac
        if ! "$component"; then
            printf 'appearance: missing %s\n' "$component" >&2
            failed=1
        fi
    done
    resolve_engine >/dev/null || failed=1
    return "$failed"
}

sync_accent() (
    if ! visual_ecosystem_component_enabled icons "$(effective_backend)"; then
        echo icon_accent_status=disabled
        return 0
    fi
    local resolution policy engine accent result path helper lock_root lock_fd permissions
    resolution="$(icon_resolution)" || return 1
    policy="$(jq -r '.policy' <<< "$resolution")"
    case "$policy" in
        disabled|not-applicable) printf 'icon_accent_status=%s\n' "$policy"; return 0 ;;
        missing) asset_warning "$HAKU_ICON_THEME appearance pair unavailable; icons unchanged"; return $? ;;
    esac
    source "$HAKU_BIN_DIR/haku_theme.sh" || return 1
    # Keep the pair lock ephemeral and reload canonical colors after waiting.
    lock_root="${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}/hakuspace-$UID}"
    if [[ -n "${XDG_RUNTIME_DIR:-}" ]]; then lock_root+="/hakuspace"; fi
    for path in "$lock_root" "$lock_root/appearance"; do
        (umask 077; mkdir -p "$path") || return 1
        permissions="$(stat -c %a -- "$path")" || return 1
        if [[ -L "$path" || ! -O "$path" ]] || (( (8#$permissions & 8#022) != 0 )); then
            printf 'appearance: unsafe runtime lock directory\n' >&2
            return 2
        fi
    done
    if [[ -L "$lock_root/appearance/icon-accent.lock" ]]; then
        printf 'appearance: unsafe runtime lock file\n' >&2
        return 2
    fi
    exec {lock_fd}> "$lock_root/appearance/icon-accent.lock" || return 1
    flock -x "$lock_fd" || return 1
    theme_load_state || return 1
    resolution="$(icon_resolution)" || return 1
    policy="$(jq -r '.policy' <<< "$resolution")"
    case "$policy" in
        disabled|not-applicable) printf 'icon_accent_status=%s\n' "$policy"; return 0 ;;
        missing) asset_warning "$HAKU_ICON_THEME appearance pair unavailable; icons unchanged"; return $? ;;
    esac
    engine="$(resolve_engine)" || return 1
    # Preflight the full target set before the first atomic SVG replacement.
    while IFS=$'\t' read -r path accent; do
        [[ "$accent" =~ ^#[0-9a-fA-F]{6}$ ]] || { printf 'appearance: invalid canonical accent\n' >&2; return 2; }
        if python3 "$engine" apply --theme-dir "$path" --accent "$accent" --no-backup --dry-run >/dev/null; then
            continue
        else
            result=$?
        fi
        if [[ "$result" == 4 ]]; then echo icon_accent_status=not-applicable; return 0; fi
        return "$result"
    done < <(icon_accent_targets "$resolution")
    while IFS=$'\t' read -r path accent; do
        if python3 "$engine" apply --theme-dir "$path" --accent "$accent" --no-backup; then
            continue
        else
            result=$?
        fi
        printf 'appearance: icon accent engine failed (%s); core theme preserved; retry sync-accent\n' "$result" >&2
        return "$result"
    done < <(icon_accent_targets "$resolution")
    helper="$(resolve_icons_helper)" || return 1
    python3 "$helper" cleanup
)

apply() {
    local mode="${1:-}" mode_only="${2:-0}" backend="${3:-}" force_managed="${4:-0}" helper
    local backend_explicit=0
    [[ -n "$backend" ]] && backend_explicit=1
    local change_gtk=0 change_icons=0 change_cursor=0
    local eco_gtk=0 eco_icons=0 eco_cursor=0
    local previous_cursor="${CURRENT_CURSOR_THEME:-$HAKU_CURSOR_THEME}"
    if [[ -z "$backend" ]]; then
        if [[ "$mode_only" == 1 && "$mode" == light ]]; then
            backend=hikai
        else
            backend="$(effective_backend)"
        fi
    fi
    if ! visual_ecosystem_enabled "$backend"; then
        echo appearance_status=disabled
        return 0
    fi
    visual_ecosystem_component_enabled gtk "$backend" && eco_gtk=1
    visual_ecosystem_component_enabled icons "$backend" && eco_icons=1
    visual_ecosystem_component_enabled cursor "$backend" && eco_cursor=1
    if [[ "$eco_gtk" == 0 && "$eco_icons" == 0 && "$eco_cursor" == 0 ]]; then
        echo appearance_status=disabled
        return 0
    fi
    [[ -n "$mode" ]] || mode="$(effective_mode)" || return 1
    [[ "$mode" == dark || "$mode" == light ]] || { echo 'appearance: mode must be dark or light' >&2; return 2; }
    if [[ "$eco_cursor" == 1 ]] && { [[ "$mode_only" != 1 || "$backend_explicit" == 1 || "$force_managed" == 1 ]]; } && ! [[ "$HAKU_CURSOR_THEME" =~ ^[a-zA-Z0-9_.-]+$ && "$HAKU_CURSOR_SIZE" =~ ^[1-9][0-9]*$ ]]; then
        asset_warning 'Invalid cursor theme/size; appearance unchanged'
        return $?
    fi
    if [[ "$eco_gtk" == 1 ]]; then
        if [[ "$force_managed" == 1 ]]; then
            HAKU_GTK_THEME="$(appearance_family_for_backend "$backend" gtk)"
        fi
        if appearance_is_managed_gtk "$HAKU_GTK_THEME"; then change_gtk=1; fi
    fi
    if [[ "$eco_icons" == 1 ]]; then
        if [[ "$force_managed" == 1 ]]; then
            HAKU_ICON_THEME="$(appearance_family_for_backend "$backend" icons)"
        fi
        if appearance_is_managed_icons "$HAKU_ICON_THEME"; then change_icons=1; fi
    fi
    if [[ "$eco_cursor" == 1 ]]; then
        if [[ "$force_managed" == 1 ]]; then
            HAKU_CURSOR_THEME="$(appearance_family_for_backend "$backend" cursor)"
        fi
        if appearance_is_managed_cursor "$HAKU_CURSOR_THEME"; then
            change_cursor=1
        fi
    fi
    local HAKU_GTK_THEME="$(appearance_gtk_theme_for_mode "$mode" "$backend")"
    local HAKU_ICON_THEME="$(appearance_icon_theme_for_mode "$mode" "$backend")"
    local HAKU_CURSOR_THEME="$HAKU_CURSOR_THEME"
    if [[ "$change_cursor" == 1 ]]; then
        local candidate_cursor
        candidate_cursor="$(appearance_cursor_theme_for_mode "$mode" "$backend" "$HAKU_CURSOR_THEME")"
        if HAKU_CURSOR_THEME="$candidate_cursor" cursor_installed; then
            HAKU_CURSOR_THEME="$candidate_cursor"
        elif [[ "$backend_explicit" == 1 || "$force_managed" == 1 ]]; then
            HAKU_CURSOR_THEME="$candidate_cursor"
        fi
    fi
    if { [[ "$change_gtk" == 1 ]] && ! gtk_installed; } ||
            { [[ "$change_icons" == 1 ]] && ! icons_installed; } ||
            { [[ ( "$backend_explicit" == 1 || "$force_managed" == 1 ) && "$change_cursor" == 1 ]] && ! cursor_installed; }; then
        asset_warning "Missing assets for $mode; appearance unchanged"
        return $?
    fi
    if [[ "$mode_only" == 1 && "$change_gtk" == 0 && "$change_icons" == 0 && "$change_cursor" == 0 ]]; then
        echo appearance_status=external
        return 0
    fi
    if [[ "$change_gtk" == 1 || "$change_icons" == 1 ]]; then
        helper="$(resolve_settings_helper)" || return 1
        local gtk='' icons='' directory=''
        if [[ "$change_gtk" == 1 ]]; then gtk="$HAKU_GTK_THEME"; directory="$(gtk_directory)"; fi
        if [[ "$change_icons" == 1 ]]; then icons="$HAKU_ICON_THEME"; fi
        python3 "$helper" "$gtk" "$icons" "$mode" "$directory" || return 1
    fi
    local apply_cursor=0
    if [[ "$eco_cursor" == 1 ]]; then
        if [[ "$mode_only" != 1 ]]; then
            apply_cursor=1
        elif [[ ( "$backend_explicit" == 1 || "$force_managed" == 1 ) && "$change_cursor" == 1 ]]; then
            apply_cursor=1
        elif [[ "$change_cursor" == 1 && "$previous_cursor" != "$HAKU_CURSOR_THEME" ]] && cursor_installed; then
            apply_cursor=1
        fi
    fi
    local setting value component failed=0
    local schema=org.gnome.desktop.interface
    local have_settings=0
    if command -v gsettings >/dev/null 2>&1 && gsettings list-schemas | grep -qx "$schema"; then
        have_settings=1
    else
        asset_warning 'gsettings interface schema unavailable' || failed=1
    fi
    for setting in gtk-theme icon-theme; do
        case "$setting" in
            gtk-theme) [[ "$change_gtk" == 1 ]] || continue; value="$HAKU_GTK_THEME"; component=gtk_installed ;;
            icon-theme) [[ "$change_icons" == 1 ]] || continue; value="$HAKU_ICON_THEME"; component=icons_installed ;;
        esac
        if ! "$component"; then
            asset_warning "Cannot activate missing $component" || failed=1
        elif [[ "$have_settings" == 1 ]]; then
            gsettings set "$schema" "$setting" "$value" || { asset_warning "Cannot set $setting" || failed=1; }
        fi
    done
    if [[ "$apply_cursor" == 1 ]] && cursor_installed; then
        local reload_compositor=0
        if [[ "$change_cursor" == 1 && "$previous_cursor" != "$HAKU_CURSOR_THEME" && "$mode_only" == 1 && "$backend" != classic ]]; then
            reload_compositor=1
        fi
        apply_cursor_everywhere "$HAKU_CURSOR_THEME" "$HAKU_CURSOR_SIZE" "$reload_compositor" || failed=1
    fi
    # Strict setup/recovery verifies managed selection rather than trusting successful writes.
    if [[ "${HAKUSPACE_STRICT_ASSETS:-0}" == 1 && ( "$change_gtk" == 1 || "$change_icons" == 1 ) ]]; then
        helper="$(resolve_settings_helper)" || return 1
        local selected
        selected="$(python3 "$helper" current --strict)" || return 1
        if { [[ "$change_gtk" == 1 ]] && [[ "$(jq -r '.gtk' <<< "$selected")" != "$HAKU_GTK_THEME" ]]; } ||
                { [[ "$change_icons" == 1 ]] && [[ "$(jq -r '.icons' <<< "$selected")" != "$HAKU_ICON_THEME" ]]; }; then
            printf 'appearance: activation not confirmed: expected GTK=%s icons=%s; selected=%s\n' \
                "$HAKU_GTK_THEME" "$HAKU_ICON_THEME" "$selected" >&2
            failed=1
        fi
    fi
    return "$failed"
}

inspect_cmd() {
    local helper
    helper="$(resolve_settings_helper)" || return 1
    python3 "$helper" inspect
}

set_gtk_cmd() {
    local theme="${1:-}" directory mode helper
    directory="$(gtk_theme_exists "$theme")" || { printf 'appearance: GTK theme not found: %s\n' "$theme" >&2; return 2; }
    mode="$(effective_mode 2>/dev/null || echo dark)"
    [[ "$mode" == dark || "$mode" == light ]] || mode=dark
    helper="$(resolve_settings_helper)" || return 1
    python3 "$helper" "$theme" "" "$mode" "$directory" || return 1
    if command -v gsettings >/dev/null 2>&1 && gsettings list-schemas | grep -qx org.gnome.desktop.interface; then
        gsettings set org.gnome.desktop.interface gtk-theme "$theme" || true
    fi
}

set_icons_cmd() {
    local theme="${1:-}" mode helper
    icon_theme_exists "$theme" >/dev/null || { printf 'appearance: icon theme not found: %s\n' "$theme" >&2; return 2; }
    mode="$(effective_mode 2>/dev/null || echo dark)"
    [[ "$mode" == dark || "$mode" == light ]] || mode=dark
    helper="$(resolve_settings_helper)" || return 1
    python3 "$helper" "" "$theme" "$mode" "" || return 1
    if command -v gsettings >/dev/null 2>&1 && gsettings list-schemas | grep -qx org.gnome.desktop.interface; then
        gsettings set org.gnome.desktop.interface icon-theme "$theme" || true
    fi
}

set_cursor_cmd() {
    local theme="${1:-}" size="${2:-}"
    cursor_theme_exists "$theme" >/dev/null || { printf 'appearance: cursor theme not found: %s\n' "$theme" >&2; return 2; }
    if [[ -z "$size" ]]; then
        size="$(read_current_cursor_size)"
    fi
    if ! [[ "$size" =~ ^[0-9]+$ ]] || (( size < 16 || size > 64 )); then
        printf 'appearance: cursor size must be an integer between 16 and 64\n' >&2
        return 2
    fi
    apply_cursor_everywhere "$theme" "$size" 1
}

set_cursor_size_cmd() {
    local size="${1:-}" theme
    if ! [[ "$size" =~ ^[0-9]+$ ]] || (( size < 16 || size > 64 )); then
        printf 'appearance: cursor size must be an integer between 16 and 64\n' >&2
        return 2
    fi
    theme="$(read_current_cursor_theme)"
    if [[ -z "$theme" ]]; then
        printf 'appearance: no active cursor theme found\n' >&2
        return 2
    fi
    set_cursor_cmd "$theme" "$size"
}

# Explicit consent may select installed managed assets without changing the shell backend.
activate() {
    local component="$1" backend mode helper selected expected actual
    backend="$(effective_backend)"
    case "$component" in
        gtk) HAKU_GTK_THEME=Hikaide ;;
        cassettk) HAKU_GTK_THEME=Cassettk ;;
        symbols) HAKU_ICON_THEME=Hikaide-Symbols ;;
        cassetton) HAKU_ICON_THEME=Cassetton ;;
        *) echo 'appearance: activate expects gtk, cassettk, symbols or cassetton' >&2; return 2 ;;
    esac
    mode="$(effective_mode)" || return 1
    HAKUSPACE_STRICT_ASSETS=1 apply "$mode" 1 "$backend" || return 1
    helper="$(resolve_settings_helper)" || return 1
    selected="$(python3 "$helper" current --strict)" || return 1
    case "$component" in
        gtk|cassettk)
            expected="$(appearance_gtk_theme_for_mode "$mode" "$backend")"
            actual="$(jq -r '.gtk' <<< "$selected")" ;;
        symbols|cassetton)
            expected="$(appearance_icon_theme_for_mode "$mode" "$backend")"
            actual="$(jq -r '.icons' <<< "$selected")" ;;
    esac
    if [[ "$actual" != "$expected" ]]; then
        printf 'appearance: activation not confirmed: expected %s, selected %s\n' "$expected" "$actual" >&2
        return 1
    fi
}

load_selected_themes || exit 1

case "${1:-}" in
    status) status ;;
    selection) printf '%s\n' "$SELECTED_THEMES" ;;
    inspect) inspect_cmd ;;
    set-gtk) [[ $# == 2 ]] || { echo "Usage: appearance_ctl.sh set-gtk THEME" >&2; exit 2; }; set_gtk_cmd "$2" ;;
    set-icons) [[ $# == 2 ]] || { echo "Usage: appearance_ctl.sh set-icons THEME" >&2; exit 2; }; set_icons_cmd "$2" ;;
    set-cursor) [[ $# -ge 2 && $# -le 3 ]] || { echo "Usage: appearance_ctl.sh set-cursor THEME [SIZE]" >&2; exit 2; }; set_cursor_cmd "$2" "${3:-}" ;;
    set-cursor-size) [[ $# == 2 ]] || { echo "Usage: appearance_ctl.sh set-cursor-size SIZE" >&2; exit 2; }; set_cursor_size_cmd "$2" ;;
    activate) [[ $# == 2 ]] || exit 2; activate "$2" ;;
    verify) verify ;;
    apply)
        shift
        force_managed=0
        if [[ "${1:-}" == --force-managed ]]; then
            force_managed=1
            shift
        fi
        [[ $# == 0 ]] || { echo "Usage: appearance_ctl.sh apply [--force-managed]" >&2; exit 2; }
        apply "" 0 "" "$force_managed"
        ;;
    apply-mode)
        shift
        mode="${1:-}"
        backend=""
        force_managed=0
        shift || true
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --force-managed) force_managed=1 ;;
                hikai|classic) [[ -z "$backend" ]] && backend="$1" || { echo "Usage: appearance_ctl.sh apply-mode dark|light [hikai|classic] [--force-managed]" >&2; exit 2; } ;;
                *) echo "Usage: appearance_ctl.sh apply-mode dark|light [hikai|classic] [--force-managed]" >&2; exit 2 ;;
            esac
            shift
        done
        [[ -n "$mode" ]] || { echo "Usage: appearance_ctl.sh apply-mode dark|light [hikai|classic] [--force-managed]" >&2; exit 2; }
        apply "$mode" 1 "$backend" "$force_managed"
        ;;
    sync-accent) sync_accent ;;
    *) echo 'Usage: appearance_ctl.sh {status|selection|inspect|verify|activate gtk|cassettk|symbols|cassetton|set-gtk THEME|set-icons THEME|set-cursor THEME [SIZE]|set-cursor-size SIZE|apply [--force-managed]|apply-mode dark|light [hikai|classic] [--force-managed]|sync-accent}' >&2; exit 2 ;;
esac
