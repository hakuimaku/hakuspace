# Utility Scripts (`src/core/shared` & `src/core/facade`)

While the theming engine makes HakuSpace look aesthetically pleasing, the utility scripts inside `src/core/shared/` and `src/core/facade/` make it actually useful! These scripts automate daily tasks, manage background services, and interact with your Window Manager.

Here is a detailed breakdown of what each utility script does under the hood:

## System & Workspace Management

### `clean.sh` (The Housekeeper)
Over time, applications dump a lot of cache and system logs that silently eat up your storage space.
- **What it does:** It forcefully wipes out everything in your `~/.cache` folder, intelligently clears unneeded package files based on your distro (gracefully handling `yay`, `dnf`, and `nix-collect-garbage`), and vacuums up `systemd` journal logs that are older than two weeks.
- **Safety:** It prompts for your confirmation (`y/n`) in the terminal before nuking anything, ensuring you don't accidentally wipe data while you're working.

### `open_browser.sh` & `open_config.sh` (Quick Access)
Shortcuts designed to get you into your workflow faster.
- **`open_browser.sh`:** Queries your `xdg-mime` settings to find your default web browser and launches it. If it can't definitively find one, it falls back to a generic `xdg-open https:` command to let the system handle the routing.
- **`open_config.sh`:** Gathers the paths to all your crucial config folders (Waybar, Rofi, Kitty, SwayNC, Cava, etc.) and seamlessly opens them all simultaneously inside a single VS Code window (`code -n`). It intelligently detects your current Window Manager (Hyprland, Niri, Mango, or Labwc) and opens its specific config folder too!

### `fix_icon_theme.sh` (Icon Theme Fixer)
Keeps your file manager and application icons looking consistent.
- **What it does:** Scans your `~/.icons` directory for installed icon themes and automatically fixes missing or incorrectly named file type icons (like shell scripts, Python, or Ruby files) by creating the appropriate symlinks based on a predefined mapping. 
- **Cache Rebuilding:** Automatically rebuilds the icon cache using `gtk-update-icon-cache` for each processed theme so your system recognizes the new icons immediately.

## Media & Screen Capture

### `screenshot.sh`
A robust wrapper around your Wayland screen capture tools.
- **What it does:** Uses tools like `grim` and `slurp` to let you capture full screens, specific areas, or active windows. It automatically pipes the image directly to your clipboard while simultaneously saving a timestamped, high-res PNG into your `~/Pictures` folder.

### Screen recording
Screen recording keeps the long-standing `record.sh` keybind command, but selection and capture lifecycle are now separated.

- **`record.sh` (compatibility facade):** with no arguments (or `--screen`), stops an active recording or opens the selected shell's recording frontend targeting `-w screen`; `--select` (or `--portal`) opens the frontend targeting `-w portal`. It also exposes explicit `--status`, `--list-modes`, `--list-sources`, `--start`, and `--stop` commands for headless callers.
- **`record_ctl.sh` (headless backend):** owns `gpu-screen-recorder` (default `-w screen`, or `-w portal` with `--target portal` where timer waits for `-write-first-frame-ts` so selection time is excluded), physical source discovery, native audio mixing (`-a`), timer/state files, and stop/cleanup. Stable mode IDs are `system-audio`, `mic-system`, and `no-audio`.
- **`record_rofi.sh` (Classic frontend):** owns only the mode and microphone/source menus, then delegates the selected stable IDs to `record_ctl.sh`.

Recordings still default to `~/Videos`, and invoking the public facade again while recording still sends the normal interrupt/cleanup path.

### Monitor mode & scale (`display_ctl.py`)
Hikai's **Settings → Display → Monitor** delegates output queries and changes to the UI-free controller `src/core/hikai/display_ctl.py` (`status` / `apply <output> <mode> <scale>`):
- **Dynamic live apply (no full WM reload):** Applies immediately via `hyprctl eval 'hl.monitor(...)'` on Hyprland (falling back to `hyprctl keyword monitor` on legacy builds), `niri msg output` with exact millihertz mode lookup on Niri, and `wlr-randr` with exact millihertz mode lookup on MangoWM.
- **Verification & 3-layer dynamic persistence:** Verifies the live output state before atomically writing validated config fragments under `~/.local/state/hakuspace/dynamic/` (`display.json` plus `hyprland-display.lua` checked with `luac -p`, `niri-display.kdl` checked with `niri validate -c`, or `mango-display.conf` checked with `mango -p -c`). User overrides in `~/hakucfg/wm/` retain highest precedence (on MangoWM, `mango-display.conf` is sourced after `mango-custom.conf` because `monitor_rule` uses first-match precedence).
- **LabWC:** Intentionally excluded from Hikai display management; LabWC is Classic-first and Hikai displays an explanatory notice instead.

### Screen sharing
Wired display projection separates display inspection and compositor changes from shell UI behind `display_share.sh`:

- **`display_share.sh` (compatibility facade):** opens Classic Rofi (`display_share_rofi.sh`) or Hikai's native `ActionMenu` (`displayShare` flow), and exposes `--status`, `--apply`, `--rollback` (TTY-safe recovery back to PC Screen Only), and `--stop-mirror` for headless callers.
- **`display_share_ctl.py` (headless backend):** inspects connected outputs across Hyprland (`hyprctl`), Niri (`niri msg`), and wlroots compositors such as MangoWM and LabWC (`wlr-randr`), exposes the four projection modes (`pc-only`, `duplicate`, `extend`, `second-only`), uses native Hyprland mirroring for `duplicate`, and manages a detached `wl-mirror` process on compositors without native output mirroring.
- **`display_share_rofi.sh` (Classic frontend):** displays the active WM and connected display summary alongside the four projection modes in Rofi, delegating selection back to `display_share_ctl.py`.

## Quality of Life Toggles

### Clipboard history
Clipboard history is split into a headless controller and frontends while keeping the existing public command stable.
- `clipboard_ctl.sh` owns `cliphist` history actions and the `wl-paste` watcher lifecycle. Its explicit commands are `ensure-watchers`, `list`, `copy`, and `wipe`; it does not own picker UI.
- `clipboard_rofi.sh` is the Classic picker. It asks the controller to ensure watchers, displays the raw history rows, then sends the selected row back to `copy`.
- `clipboard_menu.sh` remains the compatibility facade used by existing keybinds. With no arguments, it opens the selected shell's history frontend. Passing `--wipe` clears the history via `clipboard_ctl.sh`, and headless callers can use `--ensure-watchers`, `--list`, and `--copy`.

### `nightlight_toggle.sh`
Saves your eyes during late-night coding sessions.
- **What it does:** Detects your current Window Manager and turns on a blue-light filter. It natively uses `hyprsunset` if you are on Hyprland, and intelligently falls back to `gammastep` for Niri, Labwc, and Mango. 
- **Customization:** It reads the `NIGHT_LIGHT_TEMPERATURE` variable from your `~/hakucfg/setting.sh` file, allowing you to define exactly how warm you want your screen to be (defaulting to 4000K).

### `warp_toggle.sh`
A quick VPN switch.
- **What it does:** Uses the Cloudflare `warp-cli` to toggle your WARP connection on and off, routing your internet traffic through their private network for privacy and speed directly from a keybind or a Waybar module.

### Status bar management
Status bar management separates the public command from each shell's controller.

- **`statusbar_manager.sh` (compatibility facade):** preserves the startup/keybind CLI (`--cycle`, `--select`, `--reload`, `--toggle`). In Hikai, `--cycle` cycles between status bar layouts (Topbar <-> Leftbar), while `--toggle` returns success without changing Classic Waybar/Taskbar preferences or starting or stopping Waybar. In Classic, it forwards toggle/reload/startup operations to Waybar.
- **`waybar_ctl.sh` (Classic backend):** owns Classic Waybar lifecycle (`start/stop/toggle/reload/startup/status`) for the single retro topbar configuration.

Source-tree organization does not change the flat `~/.local/bin` deployment contract.

### Shell backend switching (`backend_switcher.sh`, `haku_backend.sh`, `backend_rofi.sh`)
Switching between **Classic** (Waybar/Rofi/SwayNC) and **Hikai** (Quickshell) is routed through `facade/backend_switcher.sh` to either Hikai's `ActionMenu` (`BackendPage.qml`) or Classic's `classic/backend_rofi.sh`, while `shared/haku_backend.sh` orchestrates the actual cutover, notification/idle handoff, style regeneration, and `--recover` fallback. On LabWC sessions, both `backend_rofi.sh` (via Rofi `-mesg` and item hints) and Hikai's `BackendPage.qml` advise staying on Classic mode due to limited WM integration without hard-blocking explicit selection.

### Login shell switching
Login-shell switching provides two primary interaction modes via `shell_switcher.sh`:

- **Terminal Mode:** When executed directly in an interactive terminal, `shell_switcher.sh` toggles between the two supported login shells (`fish` <-> `zsh`) or switches to an explicitly supplied shell (`shell_switcher.sh <shell>`). If administrative authorization is required, `sudo` credentials are prompted directly in the terminal, and the shell process enters the selected shell upon completion.
- **Global Switcher (Layer Mode):** When invoked outside a terminal (such as from HakuMenu, application launchers, or with `--global`/`-g`), `shell_switcher.sh` opens an interactive layer picker (Quickshell picker under Hikai, Rofi under Classic). If authorization is needed, the password prompt is requested at the layer, and once successfully changed, a layer confirmation prompt asks whether to restart the session (Log out, Reboot, or Later) to apply changes.
- **`shell_ctl.sh` (headless backend):** discovers supported `fish`/`zsh` installs, reports the passwd login shell, registers a selected binary in `/etc/shells` when required, and performs `chsh`. It never opens Rofi or asks for credentials. Non-interactive authorization that cannot proceed returns exit status `77`.
- **`shell_rofi.sh` (layer frontend):** owns the layer picker presentation (Quickshell / Rofi), layer sudo password input, and session restart confirmation flow. Headless `--print` returns the resolved path.

The NixOS guard remains in the backend: login shells on NixOS must still be configured declaratively.

### Desktop shortcut tools
Desktop-shortcut discovery and mutation are separated from the Classic picker while keeping `gen_shortcut.sh` compatible.

- **`gen_shortcut.sh` (compatibility facade):** preserves custom shortcut creation, `-a/--add`, legacy `-q/--query`, and `-m/--menu`. Headless callers can use `--list [keyword]` or explicit `--create <name> <exec> [icon]`.
- **`shortcut_ctl.sh` (headless backend):** discovers `.desktop` entries across the existing system/user Flatpak/Snap paths, copies/trusts an existing entry, or creates a new one. It has no Rofi/picker dependency.
- **`shortcut_rofi.sh` (Classic frontend):** owns the `Add Shortcut` Rofi menu and sends the selected `.desktop` path to the backend.

This keeps the desktop-icons `Add Shortcut` integration compatible while exposing shortcut operations independently of Classic UI.

### Dockbar control

`dockbar_manager.sh` exposes `--status`, `--toggle`, `--enable`, and `--disable`. It updates the persistent `[desktop].dockbar.requested` request without launching a separate UI process. See [Hikai](../hikai.md) for shell architecture.

### Temp Note shortcut

`temp_note.sh` is the public toggle command for the scratch note in Hikai. In Classic, it reports that the operation is unsupported.

---
**Previous:** [System Management](sys.md) | **Next:** [Haku Menu](menu.md)
