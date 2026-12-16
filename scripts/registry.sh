#!/usr/bin/env bash
# HakuSpace Central Target Registry
# Single source of truth for managed dotfiles, configs, and system targets.

if [[ -z "${HAKU_DIR:-}" ]]; then
    HAKU_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." &> /dev/null && pwd)"
fi

# Ensure paths from variables.sh are set if not already defined
if [[ -z "${SOURCE_CONFIG:-}" ]]; then
    source "$HAKU_DIR/scripts/variables.sh"
fi

# ==============================================================================
# STATIC CONFIGURATION LISTS & POLICIES
# ==============================================================================

# Names of configs deployed only once (not updated by update.sh or symlinked)
ONCE_CONFIG_NAMES=(
    "Thunar"
    "xfce4"
    "mpv"
    "btop"
    "cava"
    "mimeapps.list"
)

# Full paths in source tree for backward compatibility
ONCE_CONFIGS=(
    "$SOURCE_CONFIG/Thunar"
    "$SOURCE_CONFIG/xfce4"
    "$SOURCE_CONFIG/mpv"
    "$SOURCE_CONFIG/btop"
    "$SOURCE_CONFIG/cava"
    "$SOURCE_CONFIG/mimeapps.list"
)

# Names of configs in $SOURCE_CONFIG that require custom/WM-specific handling
SKIP_CONFIG_NAMES=(
    "hypr"
    "niri"
    "mango"
    "labwc"
    "gtk-3.0"
)

# Full paths in source tree for backward compatibility
SKIP_CONFIGS=(
    "$SOURCE_CONFIG/hypr"
    "$SOURCE_CONFIG/niri"
    "$SOURCE_CONFIG/mango"
    "$SOURCE_CONFIG/labwc"
    "$SOURCE_CONFIG/gtk-3.0"
)

# Canonical Window Manager names
CANONICAL_WMS=("hyprland" "niri" "mango" "labwc")

# ==============================================================================
# PREDICATES & LOOKUPS
# ==============================================================================

registry_is_once_config() {
    local target="${1:-}"
    local base
    base="$(basename "$target")"

    local item
    for item in "${ONCE_CONFIG_NAMES[@]}"; do
        if [[ "$item" == "$base" || "$SOURCE_CONFIG/$item" == "$target" ]]; then
            return 0
        fi
    done
    return 1
}

registry_is_skip_config() {
    local target="${1:-}"
    local base
    base="$(basename "$target")"

    local item
    for item in "${SKIP_CONFIG_NAMES[@]}"; do
        if [[ "$item" == "$base" || "$SOURCE_CONFIG/$item" == "$target" ]]; then
            return 0
        fi
    done
    return 1
}

registry_canonical_wm_name() {
    local input="${1:-}"
    case "${input,,}" in
        1|hypr|hyprland)
            echo "hyprland"
            ;;
        2|niri)
            echo "niri"
            ;;
        3|mango|mangowm)
            echo "mango"
            ;;
        4|labwc)
            echo "labwc"
            ;;
        *)
            return 1
            ;;
    esac
}

registry_wm_display_name() {
    local input="${1:-}"
    case "${input,,}" in
        1|hypr|hyprland)
            echo "Hyprland"
            ;;
        2|niri)
            echo "Niri"
            ;;
        3|mango|mangowm)
            echo "MangoWM"
            ;;
        4|labwc)
            echo "Labwc"
            ;;
        *)
            echo "$input"
            ;;
    esac
}

registry_format_wm_list() {
    local formatted=()
    local wm
    for wm in "$@"; do
        formatted+=("$(registry_wm_display_name "$wm")")
    done
    local IFS=", "
    echo "${formatted[*]}"
}

# ==============================================================================
# CONFIG MAPPINGS (Formatted as source|destination)
# ==============================================================================

# Base common configs (auto-discovered normal configs + independent special files)
registry_get_common_configs() {
    # 1. Auto-discovered items in $SOURCE_CONFIG
    local item
    for item in "$SOURCE_CONFIG"/*; do
        [[ -e "$item" ]] || continue
        if registry_is_once_config "$item"; then
            continue
        fi
        if registry_is_skip_config "$item"; then
            continue
        fi
        local name
        name="$(basename "$item")"
        echo "$item|$DEST_CONFIG/$name"
    done

    # 2. Hyprland independent files (hypridle, hyprlock)
    echo "$SOURCE_CONFIG/hypr/hypridle.conf|$DEST_CONFIG/hypr/hypridle.conf"
    echo "$SOURCE_CONFIG/hypr/hyprlock.conf|$DEST_CONFIG/hypr/hyprlock.conf"
    echo "$SOURCE_CONFIG/hypr/cassette.svg|$DEST_CONFIG/hypr/cassette.svg"
    echo "$SOURCE_CONFIG/hypr/cassette.png|$DEST_CONFIG/hypr/cassette.png"

    # 3. GTK3 Classic Thunar color override (keep user settings.ini and bookmarks untouched)
    echo "$SOURCE_CONFIG/gtk-3.0/thunar-classic.css|$DEST_CONFIG/gtk-3.0/thunar-classic.css"

    # 4. Home root dotfiles
    echo "$HOME_SRC_DIR/.nanorc|$HOME/.nanorc"
    echo "$HOME_SRC_DIR/.zshrc|$HOME/.zshrc"

    # 5. Local desktop entries
    echo "$HOME_SRC_DIR/.local/share/applications/hakuspace-nano.desktop|$HOME/.local/share/applications/hakuspace-nano.desktop"
}

# Once configs (install-only copy)
registry_get_once_configs() {
    local item
    for item in "${ONCE_CONFIG_NAMES[@]}"; do
        echo "$SOURCE_CONFIG/$item|$DEST_CONFIG/$item"
    done
}

# WM-specific configs
registry_get_wm_configs() {
    local wm="${1:-}"
    local canonical
    canonical="$(registry_canonical_wm_name "$wm")" || return 1

    case "$canonical" in
        hyprland)
            echo "$SOURCE_CONFIG/hypr/config|$DEST_CONFIG/hypr/config"
            echo "$SOURCE_CONFIG/hypr/hyprland.lua|$DEST_CONFIG/hypr/hyprland.lua"
            ;;
        niri)
            echo "$SOURCE_CONFIG/niri|$DEST_CONFIG/niri"
            ;;
        mango)
            echo "$SOURCE_CONFIG/mango|$DEST_CONFIG/mango"
            ;;
        labwc)
            echo "$SOURCE_CONFIG/labwc/autostart|$DEST_CONFIG/labwc/autostart"
            echo "$SOURCE_CONFIG/labwc/environment|$DEST_CONFIG/labwc/environment"
            echo "$SOURCE_CONFIG/labwc/menu.xml|$DEST_CONFIG/labwc/menu.xml"
            echo "$SOURCE_CONFIG/labwc/themerc-override|$DEST_CONFIG/labwc/themerc-override"
            echo "$SOURCE_CONFIG/labwc/rc.xml|$DEST_CONFIG/labwc/rc.xml.template"
            ;;
    esac
}

# Enumerate executable source files while excluding interpreter and tool caches.
registry_core_files() {
    local file
    if [[ -e "$HAKU_DIR/.git" ]]; then
        # Git's source catalog excludes ignored runtime artifacts, even executable-looking ones.
        while IFS= read -r -d '' file; do
            case "$file" in
                */__pycache__/*|*/.pytest_cache/*|*/.mypy_cache/*) continue ;;
                *.sh|*.py) [[ ! -f "$HAKU_DIR/$file" ]] || printf '%s\0' "$HAKU_DIR/$file" ;;
            esac
        done < <(git -C "$HAKU_DIR" ls-files -z --cached -- src/core)
    else
        # Source archives have no Git index but retain the same extension/cache policy.
        find "$SOURCE_CORE" -type d \( -name __pycache__ -o -name .pytest_cache -o -name .mypy_cache \) -prune -o \
            -type f \( -name '*.sh' -o -name '*.py' \) -print0
    fi
}

# Map the same executable catalog for deployment, diagnostics and rollback.
registry_get_core_scripts() {
    [[ -d "$SOURCE_CORE" ]] || return 0
    local file
    while IFS= read -r -d '' file; do
        echo "$file|$DEST_BIN/${file##*/}"
    done < <(registry_core_files)
}

# Managed destination paths (for rollback and doctor)
registry_get_managed_destinations() {
    # 1. Normal auto-discovered configs in $SOURCE_CONFIG
    local item
    for item in "$SOURCE_CONFIG"/*; do
        [[ -e "$item" ]] || continue
        if registry_is_once_config "$item"; then
            continue
        fi
        if registry_is_skip_config "$item"; then
            continue
        fi
        local name
        name="$(basename "$item")"
        echo "$DEST_CONFIG/$name"
    done

    # 2. Hypr targets
    echo "$DEST_CONFIG/hypr/config"
    echo "$DEST_CONFIG/hypr/hyprland.lua"
    echo "$DEST_CONFIG/hypr/hypridle.conf"
    echo "$DEST_CONFIG/hypr/hyprlock.conf"
    echo "$DEST_CONFIG/hypr/cassette.svg"
    echo "$DEST_CONFIG/hypr/cassette.png"

    # 3. Other WM targets
    echo "$DEST_CONFIG/niri"
    echo "$DEST_CONFIG/mango"
    echo "$DEST_CONFIG/labwc"

    # 4. Core scripts
    local src dst
    while IFS='|' read -r src dst; do
        echo "$dst"
    done < <(registry_get_core_scripts)
    echo "$DEST_BIN/$CORE_CATALOG_NAME"
    echo "$DEST_BIN/$CORE_SETTINGS_ATTESTATION"
    echo "$DEST_BIN/$CORE_SETTINGS_OWNER_ATTESTATION"
    echo "$DEST_BIN/$CORE_SETTINGS_PROVIDERS_ATTESTATION"

    # 5. GTK3 override file
    echo "$DEST_CONFIG/gtk-3.0/thunar-classic.css"

    # 6. Home dotfiles
    echo "$HOME/.nanorc"
    echo "$HOME/.zshrc"

    # 7. Local desktop entries
    echo "$HOME/.local/share/applications/hakuspace-nano.desktop"
}

# List all recognized module names for manual link / unlink
registry_list_modules() {
    # Auto-discovered modules
    local item
    for item in "$SOURCE_CONFIG"/*; do
        [[ -e "$item" ]] || continue
        local name
        name="$(basename "$item")"
        if registry_is_once_config "$item" || registry_is_skip_config "$item"; then
            continue
        fi
        echo "${name%.toml}"
    done

    # Window managers
    echo "hyprland"
    echo "niri"
    echo "mango"
    echo "labwc"

    # Special modules
    echo "hypridle"
    echo "hyprlock"
    echo "gtk-3.0"
    echo "nanorc"
    echo "zshrc"
    echo "applications"
    echo "core"
}

# Resolve a single module name to its source|destination mappings
registry_resolve_module() {
    local mod="${1:-}"
    case "${mod,,}" in
        hyprland|hypr)
            registry_get_wm_configs "hyprland"
            ;;
        niri)
            registry_get_wm_configs "niri"
            ;;
        mango|mangowm)
            registry_get_wm_configs "mango"
            ;;
        labwc)
            registry_get_wm_configs "labwc"
            ;;
        core)
            registry_get_core_scripts
            ;;
        hypridle)
            echo "$SOURCE_CONFIG/hypr/hypridle.conf|$DEST_CONFIG/hypr/hypridle.conf"
            ;;
        hyprlock)
            echo "$SOURCE_CONFIG/hypr/hyprlock.conf|$DEST_CONFIG/hypr/hyprlock.conf"
            echo "$SOURCE_CONFIG/hypr/cassette.svg|$DEST_CONFIG/hypr/cassette.svg"
            echo "$SOURCE_CONFIG/hypr/cassette.png|$DEST_CONFIG/hypr/cassette.png"
            ;;
        gtk-3.0|thunar-classic)
            echo "$SOURCE_CONFIG/gtk-3.0/thunar-classic.css|$DEST_CONFIG/gtk-3.0/thunar-classic.css"
            ;;
        nano|nanorc|.nanorc)
            echo "$HOME_SRC_DIR/.nanorc|$HOME/.nanorc"
            ;;
        zsh|zshrc|.zshrc)
            echo "$HOME_SRC_DIR/.zshrc|$HOME/.zshrc"
            ;;
        applications|hakuspace-nano)
            echo "$HOME_SRC_DIR/.local/share/applications/hakuspace-nano.desktop|$HOME/.local/share/applications/hakuspace-nano.desktop"
            ;;
        starship|starship.toml)
            echo "$SOURCE_CONFIG/starship.toml|$DEST_CONFIG/starship.toml"
            ;;
        *)
            # Check directory in $SOURCE_CONFIG
            if [[ -d "$SOURCE_CONFIG/$mod" ]]; then
                echo "$SOURCE_CONFIG/$mod|$DEST_CONFIG/$mod"
            elif [[ -f "$SOURCE_CONFIG/$mod" ]]; then
                echo "$SOURCE_CONFIG/$mod|$DEST_CONFIG/$mod"
            elif [[ -f "$SOURCE_CONFIG/$mod.toml" ]]; then
                echo "$SOURCE_CONFIG/$mod.toml|$DEST_CONFIG/$mod.toml"
            else
                return 1
            fi
            ;;
    esac
}

# ==============================================================================
# HAKUCFG & STATE ASSETS
# ==============================================================================

registry_get_hakucfg_files() {
    cat <<'EOF'
setting.sh
wm/mango-custom.conf
wm/niri-custom.kdl
wm/hyprland-custom.lua
config/taskbar-pin-apps
config/hypridle.conf
config/kitty.conf
config/shell.fish
config/hyprlock.conf
config/hakumenu-general.json
EOF
}

registry_get_state_files() {
    cat <<'EOF'
niri-animation.kdl
EOF
}

# ==============================================================================
# PACKAGES MAPPINGS
# ==============================================================================

registry_get_package_file() {
    local group="${1:-}"
    case "${group,,}" in
        core)
            echo "$PKG_CORE"
            ;;
        service)
            echo "$PKG_SERVICE"
            ;;
        optional)
            echo "$PKG_OPTIONAL"
            ;;
        hyprland|hypr)
            echo "$PKG_HYPRLAND"
            ;;
        niri)
            echo "$PKG_NIRI"
            ;;
        mango)
            echo "$PKG_MANGO"
            ;;
        labwc)
            echo "$PKG_LABWC"
            ;;
        *)
            return 1
            ;;
    esac
}
