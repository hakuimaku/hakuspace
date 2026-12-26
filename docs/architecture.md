# How Does HakuSpace Work?

See the Vietnamese version: [VN_architecture](./vietnamese/VN_architecture.md).

Here is a quick overview for *you* to understand what's in my dotfiles and how they get installed on your machine.

## Repo Layout

```text
hakuspace (root)
├── assets/                    # External assets; not copied to your machine
├── docs/                      # Docs and guides
├── nix/                       # NixOS config and flake templates
├── scripts/                   # Helper modules for the installer/updater
│
├── install.sh                 # First-time install script
├── update.sh                  # Update script
├── link.sh                    # Link specific config modules
├── unlink.sh                  # Safely remove HakuSpace symlinks
├── packages.sh                # Install specific package groups
├── rollback.sh                # Restore from a backup script
├── doctor.sh                  # Checks for broken symlinks and issues
│
└── src/
    ├── core/                  # HakuSpace scripts; linked/copied flat to ~/.local/bin
    ├── home/                  # Main directory with all the dotfiles
    │   ├── .config/           # Config files for ~/.config (quickshell, hypr, niri, waybar, ...)
    │   ├── .local/            # Local configurations and desktop entries for ~/.local
    │   ├── .themes/           # Custom themes for ~/.themes
    │   ├── Templates/         # Document templates for ~/Templates
    │   ├── .nanorc / .zshrc   # Managed home dotfiles
    │   └── hakucfg/           # Templates for your personal configs
    │
    └── packages/              # Package lists for installation
```

Normal visual installation uses temporary source clones that are removed after
build/validation/installation, including failures and trapped interruption. Installed
GTK, icons and cursors remain available independently. Developers can instead
configure `HAKU_CURSOR_SOURCE`, `HAKU_GTK_THEME_SOURCE`, `HAKU_ICON_THEME_SOURCE`
(and Classic `CASSETTK_SOURCE`, `CASSETTON_SOURCE`, `CASSETTSOR_SOURCE`)
at unrelated paths; these local sources are kept intact and their Git lifecycle
remains under developer control. See [visual installation and development](visual-setup.md).
`hakuspace-archive` is wallpaper-only. Existing local or nested repositories are
never deleted by temporary-source cleanup. Centralized state holds only explicit
development source intent and pending appearance recovery.

## Two Desktop Shells: `Hikai` & `Classic`

HakuSpace comes with two desktop shell modes that you can switch between anytime without losing your theme or settings:

- **Hikai (Quickshell):** HakuSpace's Quickshell-based shell mode (full integration on Hyprland, Niri, and MangoWM; LabWC is Classic-first and runs Hikai with limited WM integration and a non-bug advisory to return to Classic). See [Hikai](hikai.md) for its architecture and design contracts.
- **Classic (Waybar + Rofi + SwayNC):** The original script-powered setup. It stays right there as a rock-solid classic experience or fallback whenever you want it (open the selector via `backend_switcher.sh` or run `haku_backend.sh --toggle`).

To make both shells work together without duplicating logic, the scripts inside `src/core/` are organized into 5 flat directories by shell scope and role (deployed flat into `$HAKU_BIN_DIR`, defaulting to `~/.local/bin`):
- **`classic/`**: Classic-only Waybar/Rofi/SwayNC adapters and controllers.
- **`hikai/`**: Hikai-only Quickshell controllers and settings stores.
- **`shared/`**: Cross-shell domain logic (`*_ctl.sh`, `*.py`), theming/wallpaper engines, and desktop utilities.
- **`facade/`**: The familiar commands bound to your hotkeys (like `record.sh`, `wallpaper_select.sh`, or `statusbar_manager.sh`). They route to the active shell or explicit headless operations.
- **`lib/`**: Shared sourced libraries and state/cache schemas (`haku_*.sh`, `haku_*.py`).

## How Are Dotfiles Managed?

HakuSpace uses a **Hybrid System**: you can choose between **Deep Symlinking** or **Classic Copying**.
(It doesn't use Stow or Git worktrees).

- `src/home/` acts like your home directory. This is the **BASE** config.
- `~/.local/state/hakuspace/` holds generated runtime layers (`theme/*` styles, `niri-animation.kdl`, and `dynamic/` display configs for Hyprland, Niri, and MangoWM).
- `~/hakucfg/` is where you put your personal overrides (`setting.sh`, `config/*`, `hikai/*`, and `wm/hyprland-custom.lua`, `wm/niri-custom.kdl`, `wm/mango-custom.conf`). This is the **USER CUSTOM** layer and always holds highest precedence (on MangoWM, `mango-display.conf` is sourced after `mango-custom.conf` because MangoWM `monitor_rule` uses first-match precedence). LabWC uses a rendered `rc.xml.template` and has no `~/hakucfg/wm/` custom override file.
- Depending on your choice during `install.sh`, your base configs are either symlinked (edits sync instantly) or copied (edits stay local).

## How Do I Use These Dotfiles?

### `install.sh` (First-time Setup)
- This is the main script to get everything running. The automatic installer is Arch/yay-focused. Under the hood, it coordinates the helper scripts in `scripts/` step by step:
  - **Phase 1: Selection & Preparation:** Asks for your preferred Window Manager(s) (Hyprland, Niri, MangoWM, or Labwc) and deployment mode (Symlink or Copy).
  - **Phase 2: Dependencies & Packages:** Checks for `yay`, reads the text files in `src/packages/`, and installs the package groups for your selected WMs. (NixOS-specific integration in step 4.1 is detected separately when `nixos-rebuild` is present; Fedora and NixOS setups are currently legacy/unsupported).
  - **Phase 3: Deployment:**
    - Creates base directories and links or copies everything from `src/home/.config/` and `src/core/` to your machine (using `scripts/registry.sh` as the single list of targets).
    - Handles the `ONCE_CONFIGS` group (always copied, never symlinked).
    - Initializes your custom `~/hakucfg` space from the template.
  - **Phase 4: Post-install & Verification:** Installs optional visual software using temporary downloads (`scripts/setup.sh setup`) and wallpapers (`scripts/assets.sh`) separately, initializes state, syncs `~/hakucfg`, applies desktop defaults (`scripts/desktop_defaults.sh`), configures your shell and display manager (plus `scripts/nixos.sh rebuild` if NixOS was selected), and runs `scripts/doctor.sh`.

### `update.sh` (Applying Updates)
- Run this whenever you pull fresh code from GitHub.
  - **Phase 1: Repository Update & Migrations:** Prompts you to choose between LATEST (`main` branch) or STABLE (latest tag) to update the repository, runs package migrations (`scripts/pkg_migrate.sh`) and missing-package repairs (`scripts/packages.sh --repair-missing --profile update`, skipping `OPTIONAL` packages), and plans/applies release migrations (`scripts/migrate.sh`).
  - **Phase 2: Mode Detection & Lazy Backup:** Heuristically scans your currently deployed files to detect Symlink or Copy mode and allocates a `~/.backup/` folder written lazily whenever an existing target is overwritten.
  - **Phase 3: Smart Sync & Visual / Asset Prompts:**
    - Redeploys all configs and scripts based on your mode while **skipping** `ONCE_CONFIGS` to preserve GUI tweaks (like Thunar or btop settings).
    - **`~/hakucfg` is preserved by default:** Missing template files are seeded, and version-mismatched `setting.sh` is only replaced after user confirmation (with an automatic backup).
    - **Visuals & wallpapers:** Checks installed visual components via `scripts/setup.sh`, retries pending activation, prompts to repair missing components or optionally refresh/rebuild visuals (preserving configured dev overrides; see [visual setup](visual-setup.md)), and optionally updates wallpapers via `scripts/assets.sh`.
    - Updates desktop defaults (`desktop_defaults.sh --update`), reloads active services (`scripts/reload.sh all`), completes release migrations, and finishes with `scripts/doctor.sh`.

### `link.sh`, `unlink.sh` & `packages.sh` (Modular Controls)
- Don't want to run the full installer? You can manage individual pieces whenever you want:
  - **`packages.sh`:** Install only the package groups you care about (e.g., `./packages.sh core niri`).
  - **`link.sh`:** Link a single module (e.g., `./link.sh quickshell core`) or all common base configs and core scripts (`./link.sh --all`; pass WM modules explicitly, e.g., `./link.sh --all niri`).
  - **`unlink.sh`:** Cleanly removes symlinks that belong to HakuSpace without ever deleting your real files or app data.

### `rollback.sh` (The Undo Button)
- Run this if an update breaks your system.
  - **Phase 1: Selection & Pre-rollback Safety:** Lists available backups in `~/.backup/` (defaults to newest), guards live Hyprland Floating Mode sessions before touching managed files, and saves current managed files into a `Rollback_Backup_*` safety snapshot.
  - **Phase 2: Safe Cleanup:** Carefully removes current HakuSpace symlinks (preserving `ONCE_CONFIGS`) to prevent accidental dereferencing into the Git repo.
  - **Phase 3: Restoration:** Copies files from the chosen backup back to `~/.config`, `~/.local/bin`, managed home files (`~/.nanorc`, `~/.zshrc`), and desktop entries.

### `doctor.sh` (The Health Checker)
- A read-only diagnostic tool for both Symlink and Copy deployments.
  - **Deployment & Symlink Scan:** Checks `~/.config`, `~/.local/bin`, and managed home targets for missing links/files, broken symlinks, or overwritten symlinks.
  - **Metadata, State & Runtime Checks:** Validates the core catalog and Settings attestations (`core_metadata.py`), runtime state (`state.sh check`), `~/hakucfg` structure (`hakucfg.sh check`), release migration status (`migrate.sh --audit`), and runtime packages (`packages.sh --audit-runtime`).

## Dive Deeper (Table of Contents)

To fully understand how HakuSpace works under the hood, read through our detailed documentation:

1. **[Management](management.md)**: Hybrid deployment (Symlink vs Copy), release migrations, modular install, and safe uninstallation.
2. **[Visual Setup](visual-setup.md)**: Managed GTK, icon, and cursor suites, Visual Ecosystem toggles, and developer source overrides.
3. **[Hikai Architecture](hikai.md)**: Quickshell shell contracts, surfaces, services, and performance rules ([Settings Schema](core/settings-schema.md)).
4. **[Core Libraries](core/lib.md)** & **[Core Structure](../src/core/README.md)**: Foundational libraries, metadata catalog, and backend/WM abstractions.
5. **[Runtime State](core/state.md)** & **[Disposable Cache](core/cache.md)**: Canonical state keys, dynamic display layers, and cache namespace.
6. **[Theming Engine](core/theme.md)**: Wallpaper color extraction, Light/Dark & Classic schemes, and icon accent syncing.
7. **[System Management](core/sys.md)** & **[Hyprland Floating Mode](core/hyprland-floating.md)**: Lock screen, idle policy, safe exit, and opt-in Hyprland floating workflow.
8. **[Utilities](core/util.md)**, **[Haku Menu](core/menu.md)** & **[Mini-Apps](core/app.md)**: Capture, display control, backend switching, menus, Desktop Icons/Widgets, and Cava.
9. **Legacy references:** [Fedora Guide](fedora_guide.md) · [NixOS Integration](nixos.md) (legacy/unsupported).
