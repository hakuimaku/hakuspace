#!/usr/bin/env bash
# HAKU-DESC: Provides a shell function that normalizes valid hex accents or returns a white fallback.
# HAKU-META: {"v":1,"scope":"lib","kind":"library","domain":"appearance","interface":"accent_color.sh"}
# HAKU-TAGS: accent, colors, validation

# Validate seeds without changing their brightness before pair derivation.
accent_color_or_fallback() {
    local color="${1:-}"
    if [[ "$color" =~ ^#[0-9a-fA-F]{6}$ ]]; then
        printf '%s\n' "${color,,}"
    else
        printf '%s\n' '#ffffff'
    fi
}
