#!/usr/bin/env bash
# HakuSpace Installation Orchestrator
# Orchestrates modules under scripts/ without direct deployment logic.

set -e
# Keep the ERR trap working inside functions, so a failure anywhere under
# run() still prints the log, backup and rollback summary.
set -E

HAKU_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &> /dev/null && pwd)"
INSTALL_ARGS=("$@")

usage() {
    cat <<EOF
Usage: ./install.sh [options] [wm...]

Options:
  --wm <list>        Window manager(s): hyprland, niri, mango, labwc, all
                     (same as passing them as bare arguments)
  --mode <name>      Deployment mode: symlink (default) or copy
  --dry-run          Print every step that would run; change nothing
                     (never prompts; defaults to --wm all / --mode symlink)
  --no-wallpapers    Skip the optional wallpaper archive download
  -y, --yes          Accept every prompt, including prompts inside child
                     scripts (unattended install)
  --no-tui           Skip the control deck; run the plain CLI installer
  -h, --help         Show this help

Examples:
  ./install.sh                                # control deck (no arguments needed)
  ./install.sh --dry-run                      # preview, touches nothing
  ./install.sh --dry-run --wm niri --mode copy
  ./install.sh --wm niri --mode symlink
  ./install.sh -y --wm all
EOF
}

ASSUME_YES=0
DRY_RUN=0
NO_TUI=0
NO_WALLPAPERS=0
WM_ARGS=()
MODE_ARG=""
DEPLOY_MODE=""
WM_LIST=""
WM_IS_PREVIEW_DEFAULT=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        -y|--yes)
            ASSUME_YES=1
            shift
            ;;
        --no-tui)
            NO_TUI=1
            shift
            ;;
        --no-wallpapers)
            NO_WALLPAPERS=1
            shift
            ;;
        --wm)
            [[ $# -ge 2 && -n "$2" ]] || { echo "--wm needs a value" >&2; exit 2; }
            WM_ARGS+=("$2")
            shift 2
            ;;
        --wm=*)
            WM_ARGS+=("${1#*=}")
            shift
            ;;
        --mode)
            [[ $# -ge 2 && -n "$2" ]] || { echo "--mode needs a value" >&2; exit 2; }
            MODE_ARG="$2"
            shift 2
            ;;
        --mode=*)
            MODE_ARG="${1#*=}"
            shift
            ;;
        --)
            shift
            WM_ARGS+=("$@")
            break
            ;;
        -*)
            echo "Unknown option: $1 (try --help)" >&2
            exit 2
            ;;
        *)
            WM_ARGS+=("$1")
            shift
            ;;
    esac
done

# Checkout sanity first, so a partial clone fails with its own message instead
# of a misleading argument error from a missing child script.
[[ -d "$HAKU_DIR/src" ]] || { echo "Incomplete checkout: $HAKU_DIR/src missing. Re-clone HakuSpace." >&2; exit 1; }

# Validation happens before anything else: an invalid flag must not install a
# package helper, bootstrap a venv, or create a log.
if [[ -n "$MODE_ARG" ]]; then
    case "${MODE_ARG,,}" in
        1|s|symlink)
            DEPLOY_MODE="symlink"
            ;;
        2|c|copy)
            DEPLOY_MODE="copy"
            ;;
        *)
            echo "Invalid --mode '$MODE_ARG'. Expected 'symlink' or 'copy'." >&2
            exit 2
            ;;
    esac
fi
if (( ${#WM_ARGS[@]} )); then
    if ! WM_LIST="$("$HAKU_DIR/scripts/select_wm.sh" --validate "${WM_ARGS[@]}")"; then
        echo "Invalid --wm value (expected hyprland, niri, mango, labwc or all)." >&2
        exit 2
    fi
elif (( DRY_RUN )); then
    WM_LIST="$("$HAKU_DIR/scripts/select_wm.sh" --validate all)"
    WM_IS_PREVIEW_DEFAULT=1
fi

# The log recorder re-enters install.sh inside a PTY; remember how the caller
# was actually invoked so a piped run never auto-launches the control deck.
if [[ -z "${HAKUSPACE_STDIN_TTY:-}" ]]; then
    if [[ -t 0 && -t 1 ]]; then
        HAKUSPACE_STDIN_TTY=1
    else
        HAKUSPACE_STDIN_TTY=0
    fi
fi
export HAKUSPACE_STDIN_TTY

# Fail loudly instead of dying mid-deploy with no context.
on_error() {
    local rc=$?
    # Command substitutions inherit the trap; let the top-level shell report.
    if (( BASH_SUBSHELL > 0 )); then
        exit "$rc"
    fi
    local what="${FAILED_STEP:-${BASH_COMMAND}}"
    what="${what% }"
    echo "" >&2
    echo "  Installation stopped: '${what}' exited ${rc}." >&2
    [[ -n "${HAKUSPACE_LOG_FILE:-}" ]] && echo "  Log:    ${HAKUSPACE_LOG_FILE}" >&2
    [[ -n "${BACKUP_DIR:-}" ]] && echo "  Backup: ${BACKUP_DIR}" >&2
    echo "  Revert with: ${HAKU_DIR}/rollback.sh" >&2
    exit "$rc"
}
trap on_error ERR

# Preflight: refuse the setups that are known to fail later anyway.
if (( ! DRY_RUN )); then
    [[ "${EUID}" -ne 0 ]] || { echo "Run as your normal user, not root." >&2; exit 1; }
fi
[[ -d "$HAKU_DIR/src" ]] || { echo "Incomplete checkout: $HAKU_DIR/src missing. Re-clone HakuSpace." >&2; exit 1; }
[[ -w "$HOME" ]] || { echo "HOME ($HOME) is not writable." >&2; exit 1; }

# Bare ./install.sh opens the Textual control deck; any argument keeps the CLI.
if (( ! DRY_RUN && ! NO_TUI )) && (( ${#INSTALL_ARGS[@]} == 0 )) && [[ "$HAKUSPACE_STDIN_TTY" == 1 ]]; then
    tui_python=""
    for candidate in "$HAKU_DIR/.venv/bin/python" python3; do
        command -v "$candidate" >/dev/null 2>&1 || continue
        "$candidate" -c 'import textual' >/dev/null 2>&1 && { tui_python="$candidate"; break; }
    done
    if [[ -n "$tui_python" ]]; then
        exec "$tui_python" "$HAKU_DIR/scripts/hakudeck.py"
    fi
    # First bare run: provision the deck's venv once, then never again.
    if command -v python3 >/dev/null 2>&1; then
        echo "Setting up the control deck (Textual) in .venv ..." >&2
        if python3 -m venv "$HAKU_DIR/.venv" >/dev/null 2>&1 \
           && "$HAKU_DIR/.venv/bin/pip" install --quiet --disable-pip-version-check textual==8.2.8; then
            exec "$HAKU_DIR/.venv/bin/python" "$HAKU_DIR/scripts/hakudeck.py"
        fi
    fi
    echo "Control deck unavailable (needs python3 + Textual); running the CLI installer." >&2
    echo "  Manual setup: python3 -m venv .venv && .venv/bin/pip install textual==8.2.8" >&2
fi

# Every child prompt must answer itself when the caller asked for no prompts.
if (( ASSUME_YES )); then
    export HAKUSPACE_ASSUME_YES=1
fi

if (( DRY_RUN )); then
    echo "DRY RUN: printing every step, changing nothing."
else
    command -v script >/dev/null 2>&1 || { echo "Missing util-linux 'script' (needed for run logging)." >&2; exit 1; }
    source "$HAKU_DIR/scripts/run_log.sh"
    start_run_log install "${INSTALL_ARGS[@]}"
fi

# 1. Initialize Runtime Context & Helpers
source "$HAKU_DIR/scripts/variables.sh"
source "$HAKU_DIR/scripts/runtime.sh"
source "$HAKU_DIR/scripts/functions.sh"
source "$HAKU_DIR/scripts/registry.sh"

print_header ">>> CONFIG INSTALLER <<<" "Press CTRL+C to cancel at any time."

# Single choke point for side effects, so --dry-run cannot leak a write.
# The explicit `|| return` keeps the failure associated with this command, not
# with the inner argv, so the ERR trap names the step that broke.
run() {
    if (( DRY_RUN )); then
        local out=""
        printf -v out '%q ' "$@"
        echo "  [dry-run] ${out% }"
    else
        "$@" || {
            local rc=$?
            printf -v FAILED_STEP '%q ' "$@"
            return "$rc"
        }
    fi
}

# Prompt helper that honours --yes and --dry-run.
confirm() {
    if (( DRY_RUN )); then
        echo "  [dry-run] would ask: ${1:-} -> yes"
        return 0
    fi
    (( ASSUME_YES )) && return 0
    ask_yes_no "$@"
}

# 2. System Dependencies first: answer questions only once the toolchain exists.
step_title "1 - SYSTEM DEPENDENCIES"
run "$HAKU_DIR/scripts/dependencies.sh"

# 3. Window Manager & Deployment Mode Selection
step_title "2 - SELECTION & PREPARATION"
if [[ -z "$WM_LIST" ]]; then
    WM_LIST="$("$HAKU_DIR/scripts/select_wm.sh")"
elif (( WM_IS_PREVIEW_DEFAULT )); then
    log_info "Preview default: all window managers (pass --wm to narrow)."
fi
read -ra SELECTED_WMS <<< "$WM_LIST"
(( ${#SELECTED_WMS[@]} > 0 )) || die "No window manager selected."
log_ok "Selected Window Manager(s): $(registry_format_wm_list "${SELECTED_WMS[@]}")"

if [[ -n "$DEPLOY_MODE" ]]; then
    log_ok "Deployment mode: ${DEPLOY_MODE}"
elif (( DRY_RUN )); then
    DEPLOY_MODE="symlink"
    log_info "Preview default: symlink mode (pass --mode copy to preview copy)."
else
    DEPLOY_MODE="$("$HAKU_DIR/scripts/deploy_mode.sh" select)"
fi
export HAKUSPACE_DEPLOY_MODE="$DEPLOY_MODE"

# 4. Install Packages (Install Profile)
step_title "3 - INSTALL PACKAGES"
# --plan is read-only, so it runs for real even under --dry-run: the preview
# has to show the groups it asks about.
"$HAKU_DIR/scripts/packages.sh" --profile install "${SELECTED_WMS[@]}" --plan
echo ""
if confirm "Install the package groups shown above?"; then
    run "$HAKU_DIR/scripts/packages.sh" --profile install "${SELECTED_WMS[@]}"
else
    log_skip "Skipping package installation."
fi

# 5. Base Directories
step_title "4 - DIRECTORIES"
run "$HAKU_DIR/scripts/directories.sh"

# 6. NixOS Integration (Install phase)
if [[ -n "$(command -v nixos-rebuild 2>/dev/null)" ]]; then
    step_title "4.1 - NIXOS CONFIGURATION"
    run "$HAKU_DIR/scripts/nixos.sh" install
fi

# 7. Deploy Dotfiles
step_title "5 - DEPLOY DOTFILES CONFIGURATIONS"
# Always deploy ONCE configs first
run "$HAKU_DIR/scripts/once_configs.sh"

if [[ "$DEPLOY_MODE" == "symlink" ]]; then
    log_info "Deploying configurations using Symlink mode..."
    run "$HAKU_DIR/scripts/link.sh" --all
    for wm in "${SELECTED_WMS[@]}"; do
        run "$HAKU_DIR/scripts/link.sh" "$wm"
    done
    run "$HAKU_DIR/scripts/core.sh" --mode symlink
else
    log_info "Deploying configurations using Legacy Copy mode..."
    run "$HAKU_DIR/scripts/legacy_copy.sh" install "${SELECTED_WMS[@]}"
fi

# 8. Independent visual sources and optional wallpaper archive.
step_title "6 - VISUAL ECOSYSTEM & WALLPAPERS"
echo "  • Visual source downloads are removed after setup; configured development sources are preserved."
echo "  • Wallpaper archive: $(shorten_path "$ARCHIVE_DIR")"
if confirm "Install/update the HakuSpace visual ecosystem?"; then
    run "$HAKU_DIR/scripts/setup.sh" setup
else
    log_skip "Skipping visual ecosystem setup."
fi
if (( NO_WALLPAPERS )); then
    log_skip "Skipping wallpapers (--no-wallpapers)."
elif confirm "Install/update HakuSpace wallpapers?"; then
    run "$HAKU_DIR/scripts/assets.sh"
else
    log_skip "Skipping wallpapers."
fi

# 9. State & User Environment Setup
step_title "7 - FINAL SYSTEM & DESKTOP SETUP"
run "$HAKU_DIR/scripts/state.sh" init
run "$HAKU_DIR/scripts/hakucfg.sh" sync
run "$HAKU_DIR/scripts/shell_setup.sh"

# NixOS rebuild if on NixOS
if [[ -n "$(command -v nixos-rebuild 2>/dev/null)" ]]; then
    run "$HAKU_DIR/scripts/nixos.sh" rebuild
fi

run "$HAKU_DIR/scripts/display_manager.sh"
run "$HAKU_DIR/scripts/desktop_defaults.sh"

# 10. Run Diagnostics (advisory: the summary prints even when checks fail,
# then the script exits with doctor's own status so callers see the failure)
step_title "8 - SYSTEM DIAGNOSTICS"
DOCTOR_RC=0
if (( DRY_RUN )); then
    run "$HAKU_DIR/scripts/doctor.sh"
else
    "$HAKU_DIR/scripts/doctor.sh" || DOCTOR_RC=$?
    if (( DOCTOR_RC != 0 )); then
        log_warn "Diagnostics reported issues (exit ${DOCTOR_RC}); review the output above."
    fi
fi

echo ""
print_divider
if (( DRY_RUN )); then
    echo -e "${C_BOLD}${C_CYAN}  Dry run complete. Nothing was changed.${C_RESET}"
else
    echo -e "${C_BOLD}${C_GREEN}  All done! Please restart your pc to apply changes!${C_RESET}"
    echo -e "${C_MAGENTA}  Backup folder for this run: $BACKUP_DIR${C_RESET}"
    if (( DOCTOR_RC != 0 )); then
        echo -e "${C_YELLOW}  Diagnostics finished with issues (exit ${DOCTOR_RC}).${C_RESET}"
    fi
fi
print_divider

(( DOCTOR_RC == 0 )) || exit "$DOCTOR_RC"
