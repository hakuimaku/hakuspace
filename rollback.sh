#!/usr/bin/env bash
set -u

HAKU_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &> /dev/null && pwd)"
source "$HAKU_DIR/scripts/variables.sh"
source "$HAKU_DIR/scripts/functions.sh"

BACKUP_PREFIX="Backup_"
BACKUP_GLOB="$HOME/.backup/${BACKUP_PREFIX}"*

# Rollback only considers backups created by HakuSpace, not unrelated folders
# that may also exist under ~/.backup.
print_rollback_header() {
    print_divider
    echo -e "${C_BOLD}>>> CONFIG ROLLBACK <<<${C_RESET}"
    echo -e "Restore files from a previous HakuSpace backup."
    print_divider
}

get_backup_dirs() {
    local backup_dir
    for backup_dir in $BACKUP_GLOB; do
        [[ -d "$backup_dir" ]] || continue
        basename "$backup_dir"
    done | sort -r
}

select_backup_dir() {
    local backup_names=()
    local backup_name
    local choice

    while IFS= read -r backup_name; do
        [[ -n "$backup_name" ]] && backup_names+=("$backup_name")
    done < <(get_backup_dirs)

    if [[ "${#backup_names[@]}" -eq 0 ]]; then
        log_warn "No backup directories found in $HOME."
        exit 0
    fi

    if [[ "${#backup_names[@]}" -eq 1 ]]; then
        SELECTED_BACKUP="$HOME/.backup/${backup_names[0]}"
        log_info "Using the only available backup: ${backup_names[0]}"
        return 0
    fi

    ui_print "Available backups (newest first):"
    for i in "${!backup_names[@]}"; do
        ui_printf "  [%d] %s\n" "$((i + 1))" "${backup_names[$i]}"
    done
    ui_print ""
    ui_prompt "Choose backup [1-${#backup_names[@]}] (default: 1, newest): " choice
    choice="${choice:-1}"

    if [[ ! "$choice" =~ ^[0-9]+$ ]] || (( choice < 1 || choice > ${#backup_names[@]} )); then
        log_error "Invalid backup choice."
        exit 1
    fi

    SELECTED_BACKUP="$HOME/.backup/${backup_names[$((choice - 1))]}"
}

# MANAGED_DESTINATIONS contains the home paths controlled by HakuSpace.
# Rollback moves existing entries from this list into Rollback_Backup_*
# before restoring the selected backup. Paths outside this list are preserved.
add_managed_destination() {
    MANAGED_DESTINATIONS+=("$1")
}

is_once_config() {
    registry_is_once_config "$1"
}

build_managed_destinations() {
    MANAGED_DESTINATIONS=()
    while IFS= read -r dest; do
        [[ -z "$dest" ]] && continue
        add_managed_destination "$dest"
    done < <(registry_get_managed_destinations)
}

clear_managed_destinations() {
    local destination

    # Move current files into a rollback backup before restoring old files so
    # the rollback itself can be undone if the selected backup is unsuitable.
    for destination in "${MANAGED_DESTINATIONS[@]}"; do
        if [[ ! -e "$destination" && ! -L "$destination" ]]; then
            continue
        fi

        if [[ -d "$destination" && ! -L "$destination" ]]; then
            # Clean inner deep symlinks first to avoid garbage rollback backups
            while IFS= read -r -d '' link; do
                local target
                target="$(readlink "$link")"
                if [[ "$target" == *"/hakuspace/src/"* ]]; then
                    rm -f "$link" || return 1
                fi
            done < <(find "$destination" -type l -print0)

            # If the directory is now empty, just remove it
            rmdir "$destination" 2>/dev/null && continue
        elif [[ -L "$destination" ]]; then
            local target
            target="$(readlink "$destination")"
            if [[ "$target" == *"/hakuspace/src/"* ]]; then
                rm -f "$destination" || return 1
                continue
            fi
        fi

        if [[ -e "$destination" || -L "$destination" ]]; then
            backup_item "$destination" || return 1
            [[ ! -e "$destination" && ! -L "$destination" ]] || return 1
        fi
    done
}

restore_item() {
    local source_item
    local relative_path
    local destination

    source_item="$1"
    relative_path="${source_item#$SELECTED_BACKUP/}"
    destination="$HOME/$relative_path"

    # Prevent symlink dereferencing by removing HakuSpace symlinks first
    if [[ -L "$destination" ]]; then
        local target
        target="$(readlink "$destination")"
        if [[ "$target" == *"/hakuspace/src/"* ]]; then
            rm -f "$destination" || return 1
        fi
    fi

    if [[ -L "$source_item" ]]; then
        ensure_dir "$(dirname "$destination")" || return 1
        ln -sfn "$(readlink "$source_item")" "$destination" || return 1
    elif [[ -d "$source_item" ]]; then
        ensure_dir "$destination" || return 1
        local prev_shopt
        prev_shopt="$(shopt -p dotglob nullglob)"
        shopt -s dotglob nullglob
        for item in "$source_item"/*; do
            restore_item "$item" || { eval "$prev_shopt"; return 1; }
        done
        eval "$prev_shopt"
    else
        ensure_dir "$(dirname "$destination")" || return 1
        # Force remove if it's still a symlink to prevent cp dereferencing
        if [[ -L "$destination" ]]; then
            rm -f "$destination" || return 1
        fi
        cp -f "$source_item" "$destination" || return 1
    fi

    ((restored_count+=1))
}

restore_backup() {
    # This safety backup is created by backup_item while existing destinations
    # are cleared, and is intentionally kept separate from the source backup.
    local BACKUP_DIR="$HOME/.backup/Rollback_Backup_$(date +%Y-%m-%d_%H-%M-%S)"
    local source_item
    local child_item
    local relative_path
    local restored_count=0

    build_managed_destinations
    clear_managed_destinations || return 1

    while IFS= read -r -d '' source_item; do
        relative_path="${source_item#$SELECTED_BACKUP/}"

        # Config and local backups contain multiple managed entries. Restore
        # their children so unrelated files in those directories are not
        # copied back over the user's current state.
        if [[ "$relative_path" == ".config" || "$relative_path" == ".local" ]]; then
            while IFS= read -r -d '' child_item; do
                if [[ "$relative_path" == ".config" ]] && is_once_config "$child_item"; then
                    continue
                fi
                restore_item "$child_item" || return 1
            done < <(find "$source_item" -mindepth 1 -maxdepth 1 -print0)
        else
            if [[ "$relative_path" == .config/* ]] && is_once_config "$source_item"; then
                continue
            fi
            restore_item "$source_item" || return 1
        fi
    done < <(find "$SELECTED_BACKUP" -mindepth 1 -maxdepth 1 -print0)

    if [[ "$restored_count" -gt 0 && -d "$BACKUP_DIR" ]]; then
        log_backup "Current files saved to $BACKUP_DIR"
    fi
}

mode_state="$HOME/.local/state/hakuspace/hyprland-mode"
if [[ ${1:-} == --restore-quiesced ]]; then
    [[ $# -eq 4 && "$2" == "$HOME/.backup/Backup_"* && "${2#"$HOME/.backup/"}" != */*
        && -d "$2" && "$3" =~ ^[0-9]+$ && "$4" =~ ^[0-9a-f]{32}$
        && "/proc/$$/fd/$3" -ef "$mode_state/transition.lock" ]] || exit 1
    grep -Eq '^lock:[[:space:]]+[0-9]+: FLOCK[[:space:]]+ADVISORY[[:space:]]+WRITE[[:space:]]' \
        "/proc/$$/fdinfo/$3" || exit 1
    jq -e --arg token "$4" '.phase == "pending" and .token == $token' \
        "$mode_state/installation-rollback.json" >/dev/null || exit 1
    SELECTED_BACKUP=$2
    restore_backup
    exit $?
fi

print_rollback_header
select_backup_dir

log_info "Selected backup: $SELECTED_BACKUP"
if ! ask_yes_no "===> Restore this backup now?"; then
    log_skip "Rollback cancelled."
    exit 0
fi

if [[ -e "$mode_state" || -L "$mode_state" || -e "$DEST_BIN/hyprland_mode_ctl.sh" || -L "$DEST_BIN/hyprland_mode_ctl.sh" ]]; then
    "$SOURCE_CORE/shared/hyprland_mode_ctl.sh" _rollback-installation "$SELECTED_BACKUP" || {
        log_error "Rollback stopped. Resolve the Window Mode error and retry."
        exit 1
    }
else
    restore_backup || exit 1
fi

echo ""
print_divider
log_ok "Rollback completed. Reload your session if necessary."
print_divider
