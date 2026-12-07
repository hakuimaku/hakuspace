#!/usr/bin/env bash
# HakuSpace Desktop Defaults Module
# Applies default desktop preferences (GNOME dark theme, Thunar templates, default MIME apps).

set -e

if [[ -z "${HAKU_DIR:-}" ]]; then
    HAKU_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." &> /dev/null && pwd)"
fi

source "$HAKU_DIR/scripts/variables.sh"
source "$HAKU_DIR/scripts/functions.sh"

desktop_entry_exists() {
    local id="${1:-}"
    [[ -n "$id" ]] || return 1

    local search_dirs="$HOME/.local/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
    local dir
    local IFS=':'
    for dir in $search_dirs; do
        [[ -n "$dir" ]] || continue
        if [[ -f "$dir/applications/$id" ]]; then
            return 0
        fi
    done
    return 1
}

find_installed_desktop_entry() {
    local candidate
    for candidate in "$@"; do
        if [[ "$candidate" == "hakuspace-nano.desktop" ]]; then
            command -v kitty >/dev/null 2>&1 && command -v nano >/dev/null 2>&1 || continue
        fi
        if desktop_entry_exists "$candidate"; then
            echo "$candidate"
            return 0
        fi
    done
    return 1
}

resolve_templates_dir() {
    local dir=""
    if command -v xdg-user-dir >/dev/null 2>&1; then
        dir="$(xdg-user-dir TEMPLATES 2>/dev/null || true)"
    fi
    # xdg-user-dir falls back to $HOME when XDG_TEMPLATES_DIR is unset or disabled.
    if [[ -z "$dir" || "$dir" == "$HOME" ]]; then
        dir="$HOME/Templates"
    fi
    echo "$dir"
}

seed_thunar_templates() {
    local dry_run="${1:-0}"
    local src_dir="$HOME_SRC_DIR/Templates"
    [[ -d "$src_dir" ]] || return 0

    local dst_dir
    dst_dir="$(resolve_templates_dir)"

    if [[ "$dry_run" -eq 1 ]]; then
        log_info "DRY RUN: would seed missing Thunar templates into $dst_dir"
        return 0
    fi

    mkdir -p "$dst_dir"

    local added=0
    local src name dst
    shopt -s nullglob
    for src in "$src_dir"/*; do
        [[ -f "$src" ]] || continue
        name="$(basename "$src")"
        dst="$dst_dir/$name"
        if [[ ! -e "$dst" ]]; then
            cp "$src" "$dst"
            added=$((added + 1))
        fi
    done
    shopt -u nullglob

    if [[ "$added" -gt 0 ]]; then
        log_ok "Seeded $added Thunar document template(s) in $dst_dir."
    else
        log_ok "Thunar document templates already present in $dst_dir."
    fi
}

get_user_mime_default() {
    local mime="${1:-}"
    local mimeapps="${XDG_CONFIG_HOME:-$HOME/.config}/mimeapps.list"
    [[ -f "$mimeapps" ]] || return 1

    local in_defaults=0 line val candidate
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        case "$line" in
            "[Default Applications]")
                in_defaults=1
                continue
                ;;
            \[*\])
                in_defaults=0
                continue
                ;;
        esac
        if [[ "$in_defaults" -eq 1 && "$line" == "$mime="* ]]; then
            val="${line#*=}"
            local IFS=';'
            for candidate in $val; do
                [[ -n "$candidate" ]] || continue
                if desktop_entry_exists "$candidate"; then
                    echo "$candidate"
                    return 0
                fi
            done
        fi
    done < "$mimeapps"
    return 1
}

set_mime_default_if_missing() {
    local desktop_id="${1:-}"
    shift || true
    [[ -n "$desktop_id" ]] || return 0

    local mime
    for mime in "$@"; do
        # Check user's mimeapps.list directly because xdg-mime query falls back to mimeinfo.cache.
        if ! get_user_mime_default "$mime" >/dev/null; then
            xdg-mime default "$desktop_id" "$mime" 2>/dev/null || true
        fi
    done
}

apply_mime_defaults() {
    local dry_run="${1:-0}"

    if [[ "$dry_run" -eq 1 ]]; then
        log_info "DRY RUN: would configure missing XDG default applications (file manager, editor, image, media, archive, browser)"
        return 0
    fi

    if ! command -v xdg-mime >/dev/null 2>&1; then
        log_warn "xdg-mime not available. Skipping default applications setup."
        return 0
    fi

    if command -v update-desktop-database >/dev/null 2>&1 && [[ -d "$HOME/.local/share/applications" ]]; then
        update-desktop-database "$HOME/.local/share/applications" 2>/dev/null || true
    fi

    local configured=()
    local app

    if command -v thunar >/dev/null 2>&1 && desktop_entry_exists "thunar.desktop"; then
        xdg-mime default thunar.desktop inode/directory 2>/dev/null || true
        set_mime_default_if_missing "thunar.desktop" x-scheme-handler/file
        configured+=("file-manager:thunar.desktop")
    else
        log_warn "Thunar not available. Skipping default file manager setup."
    fi

    if app="$(find_installed_desktop_entry \
        com.microsoft.VSCode.desktop \
        code.desktop \
        visual-studio-code.desktop \
        org.xfce.mousepad.desktop \
        hakuspace-nano.desktop)"; then
        set_mime_default_if_missing "$app" \
            text/plain \
            text/markdown \
            text/x-markdown \
            text/x-shellscript \
            text/x-python \
            text/css \
            text/csv \
            text/xml \
            application/json \
            application/schema+json \
            application/x-shellscript \
            application/x-yaml \
            application/toml \
            application/xml \
            application/javascript \
            application/x-theme \
            application/x-zerosize
        configured+=("editor:$app")
    fi

    if app="$(find_installed_desktop_entry imv-dir.desktop imv.desktop)"; then
        set_mime_default_if_missing "$app" \
            image/png \
            image/jpeg \
            image/webp \
            image/gif \
            image/bmp \
            image/svg+xml \
            image/tiff \
            image/avif \
            image/jxl \
            image/heif
        configured+=("image:$app")
    fi

    if app="$(find_installed_desktop_entry mpv.desktop)"; then
        set_mime_default_if_missing "$app" \
            video/mp4 \
            video/x-matroska \
            video/webm \
            video/quicktime \
            video/x-msvideo \
            video/mpeg \
            video/ogg \
            video/x-flv \
            video/3gpp \
            audio/mpeg \
            audio/flac \
            audio/ogg \
            audio/wav \
            audio/x-wav \
            audio/aac \
            audio/mp4 \
            audio/opus \
            audio/webm \
            audio/x-matroska
        configured+=("media:$app")
    fi

    if app="$(find_installed_desktop_entry org.gnome.FileRoller.desktop)"; then
        set_mime_default_if_missing "$app" \
            application/zip \
            application/x-zip-compressed \
            application/x-7z-compressed \
            application/x-rar \
            application/vnd.rar \
            application/x-tar \
            application/gzip \
            application/x-compressed-tar \
            application/x-bzip2 \
            application/x-bzip-compressed-tar \
            application/x-xz \
            application/x-xz-compressed-tar \
            application/zstd \
            application/x-zstd-compressed-tar
        configured+=("archive:$app")
    fi

    if app="$(find_installed_desktop_entry \
        zen.desktop \
        firefox.desktop \
        chromium.desktop \
        brave-browser.desktop \
        google-chrome.desktop \
        com.google.Chrome.desktop)"; then
        set_mime_default_if_missing "$app" \
            x-scheme-handler/http \
            x-scheme-handler/https \
            text/html \
            application/xhtml+xml \
            application/pdf
        configured+=("browser:$app")
    fi

    if [[ ${#configured[@]} -gt 0 ]]; then
        log_ok "Configured default applications (${configured[*]})."
    fi
}

STATE_MARKER="${XDG_STATE_HOME:-$HOME/.local/state}/hakuspace/thunar-defaults-synced"

mark_thunar_defaults_synced() {
    mkdir -p "$(dirname "$STATE_MARKER")"
    touch "$STATE_MARKER"
}

apply_desktop_defaults() {
    local dry_run="${1:-0}"

    if [[ "$dry_run" -eq 1 ]]; then
        log_info "DRY RUN: would configure GNOME color-scheme"
        seed_thunar_templates 1
        apply_mime_defaults 1
        return 0
    fi

    # Set GNOME dark color scheme
    if command -v gsettings >/dev/null 2>&1; then
        gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark' 2>/dev/null || true
        log_ok "Set GNOME color scheme to prefer-dark."
    else
        log_warn "gsettings not available. Skipping GNOME color scheme setup."
    fi

    seed_thunar_templates 0
    apply_mime_defaults 0
    mark_thunar_defaults_synced
}

# One-time additive sync for existing users during update.sh without resetting color-scheme.
apply_update_defaults() {
    local dry_run="${1:-0}"

    if [[ -f "$STATE_MARKER" ]]; then
        log_skip "Thunar templates and default apps already synced."
        return 0
    fi

    if [[ "$dry_run" -eq 1 ]]; then
        seed_thunar_templates 1
        apply_mime_defaults 1
        return 0
    fi

    seed_thunar_templates 0
    apply_mime_defaults 0
    mark_thunar_defaults_synced
}

case "${1:-}" in
    --dry-run)
        apply_desktop_defaults 1
        ;;
    --update)
        apply_update_defaults 0
        ;;
    --update-dry-run)
        apply_update_defaults 1
        ;;
    --help|-h)
        echo "Usage: $0 [--dry-run | --update | --update-dry-run]"
        exit 0
        ;;
    *)
        apply_desktop_defaults 0
        ;;
esac
