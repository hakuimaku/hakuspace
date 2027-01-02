#!/usr/bin/env bash
# HakuSpace Core Scripts Deployment Module
# Deploys src/core flatly into ~/.local/bin

set -e

if [[ -z "${HAKU_DIR:-}" ]]; then
    HAKU_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." &> /dev/null && pwd)"
fi

source "$HAKU_DIR/scripts/variables.sh"
source "$HAKU_DIR/scripts/functions.sh"
source "$HAKU_DIR/scripts/filesystem.sh"
source "$HAKU_DIR/scripts/runtime.sh"

check_core_catalog() (
    if [[ ! -d "$SOURCE_CORE" ]]; then
        log_warn "Source directory not found: $SOURCE_CORE"
        return 1
    fi
    local -a files=()
    mapfile -d '' -t files < <(registry_core_files)
    local validator="$HAKU_DIR/scripts/core_metadata.py"
    printf '%s\0' "${files[@]}" | python3 "$validator" "$SOURCE_CORE" --check-source-catalog
)

deploy_core() (
    local mode="${1:-symlink}"
    local skip_backup="${2:-0}"

    if [[ ! -d "$SOURCE_CORE" ]]; then
        log_warn "Source directory not found: $SOURCE_CORE"
        return 1
    fi

    [[ "$mode" == copy || "$mode" == symlink ]] || return 2
    log_info "Deploying core scripts to $DEST_BIN (mode: $mode)..."

    if [[ -L "$DEST_BIN" ]]; then
        log_error "Refusing to replace redirected bin directory: $DEST_BIN"
        return 1
    fi
    ensure_dir "$DEST_BIN" || return 1
    local bin_lock
    exec {bin_lock}<"$DEST_BIN" || return 1
    flock -x "$bin_lock" || return 1

    local -a files=()
    mapfile -d '' -t files < <(registry_core_files)
    local validator="$HAKU_DIR/scripts/core_metadata.py"
    printf '%s\0' "${files[@]}" | python3 "$validator" "$SOURCE_CORE" --check-source-catalog || return 1

    local file dst saved_manifest=0 manifest="$DEST_BIN/$CORE_CATALOG_NAME"
    local manifest_rel="${manifest#"$HOME"/}"
    local backup_manifest="$BACKUP_DIR/${manifest_rel#/}"
    local receipt="$DEST_BIN/$CORE_SETTINGS_ATTESTATION"
    local receipt_rel="${receipt#"$HOME"/}"
    local owner_receipt="$DEST_BIN/$CORE_SETTINGS_OWNER_ATTESTATION"
    local owner_rel="${owner_receipt#"$HOME"/}"
    local providers_receipt="$DEST_BIN/$CORE_SETTINGS_PROVIDERS_ATTESTATION"
    local providers_rel="${providers_receipt#"$HOME"/}"
    if [[ -L "$manifest" || ( -e "$manifest" && ! -f "$manifest" ) ]]; then
        log_error "Refusing to replace nonregular core manifest: $manifest"
        return 1
    fi
    for dst in "$receipt" "$owner_receipt" "$providers_receipt"; do
        if [[ -L "$dst" || ( -e "$dst" && ! -f "$dst" ) ]]; then
            log_error "Refusing to replace nonregular settings attestation: $dst"
            return 1
        fi
    done
    local -a unchanged_existing=()
    for file in "${files[@]}"; do
        dst="$DEST_BIN/${file##*/}"
        chmod +x "$file" || return 1
        # Unchanged copies need neither replacement nor another backup.
        if [[ "$mode" == copy && -f "$dst" && -x "$dst" && ! -L "$dst" ]] && cmp -s "$file" "$dst"; then
            unchanged_existing+=("$dst")
            continue
        fi
        if [[ -L "$dst" && "$mode" == symlink && "$(readlink "$dst")" == "$(realpath "$file")" ]]; then
            unchanged_existing+=("$dst")
            continue
        fi
        if [[ $saved_manifest -eq 0 && -f "$manifest" ]]; then
            mkdir -p "$(dirname "$backup_manifest")" || return 1
            if [[ ! -e "$backup_manifest" ]]; then
                cp -p -- "$manifest" "$backup_manifest" || return 1
            fi
            saved_manifest=1
        fi
        if [[ -e "$dst" || -L "$dst" ]]; then
            # Preserve existing content at managed names before replacing it.
            backup_item "$dst" || return 1
        fi
        if [[ "$mode" == "copy" ]]; then
            copy_file "$file" "$dst" 1 || return 1
        else
            ln -s "$(realpath "$file")" "$dst" || return 1
            log_symlink "$file => $dst"
        fi
    done

    if [[ $saved_manifest -eq 1 && ${#unchanged_existing[@]} -gt 0 ]]; then
        local existing_rel backup_existing
        for dst in "${unchanged_existing[@]}"; do
            existing_rel="${dst#"$HOME"/}"
            backup_existing="$BACKUP_DIR/${existing_rel#/}"
            if [[ ! -e "$backup_existing" && ! -L "$backup_existing" ]]; then
                mkdir -p "$(dirname "$backup_existing")" || return 1
                cp -a -- "$dst" "$backup_existing" || return 1
            fi
        done
    fi

    printf '%s\0' "${files[@]}" | python3 "$validator" "$SOURCE_CORE" \
        --deployed-bin "$DEST_BIN" --deploy-mode "$mode" --publish-manifest \
        --manifest-backup "$backup_manifest" --settings-backup "$BACKUP_DIR/${receipt_rel#/}" \
        --settings-owner-backup "$BACKUP_DIR/${owner_rel#/}" \
        --settings-providers-backup "$BACKUP_DIR/${providers_rel#/}" || return 1

    log_ok "Core scripts deployed successfully to $DEST_BIN"
)

# CLI Handling
MODE="${HAKUSPACE_DEPLOY_MODE:-symlink}"
SKIP_BACKUP=0
CHECK_ONLY=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --mode)
            MODE="$2"
            shift 2
            ;;
        --skip-backup)
            SKIP_BACKUP=1
            shift
            ;;
        --check)
            CHECK_ONLY=1
            shift
            ;;
        --help|-h)
            echo "Usage: $0 [--mode symlink|copy] [--skip-backup] [--check]"
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    if [[ "$CHECK_ONLY" -eq 1 ]]; then
        check_core_catalog
    else
        deploy_core "$MODE" "$SKIP_BACKUP"
    fi
fi
