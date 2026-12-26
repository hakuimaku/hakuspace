# The Core Libraries (src/core/lib)

The `src/core/lib/` directory is the foundational layer of HakuSpace. Unlike the utilities or menu scripts that you trigger directly, the files in this folder are **libraries** - they are designed to be sourced (included) by other scripts to share common functions, variables, and state management.

Think of them as the glue that holds the various pieces of the theming engine and window manager integrations together.

Here is a detailed breakdown of the libraries:

## Theming & State Management

### `haku_state.sh` / `haku_state.py` (Runtime State Paths)
These registries resolve explicit keys such as `shell.backend` and `cava.position` to owner-prefixed filenames under `~/.local/state/hakuspace/state/`. Path lookup is read-only. Installation/update, session startup, the Quickshell supervisor, and backend transitions run the safe filename migration before state is read or initialized. See [Runtime state](state.md) for the schema and upgrade behavior.

### `haku_theme.sh` (The State Manager)
This is the single most important library for the HakuSpace theming engine. It defines the rules for how theme data is stored and retrieved.
- **The Source of Truth:** Instead of letting every script guess what the current accent color or font size is, this library establishes a strict state model. The canonical state is stored securely in `~/.local/state/hakuspace/state/[theme].appearance.env`.
- **Loading & Saving:** It provides `theme_load_state()` to load the current `ACCENT_COLOR`, `FONT_FAMILY`, and `FONT_SIZE` into memory, and `theme_save_state()` to write changes back to the disk atomically (using a temporary file and `mv` to prevent data corruption if the system crashes mid-write).
- **One-Way Rendering:** It strictly enforces that the generated `.css` and `.conf` files in the theme directory are *output only*. Scripts must never read those files to figure out the theme; they must always query the state manager.
- **Defaults:** It acts as the fallback mechanism. If a variable is missing or corrupted, it automatically provides safe defaults (e.g., `#ffffff` for accent color, `monospace` for fonts).

### `accent_color.sh` (The Color Validator)
A small but critical mathematical utility used during the wallpaper color extraction process.
- **What it does:** It provides a single function: `accent_color_or_fallback`.
- **The Math:** When you pass a Hex color code to this function (e.g., `#1a1a1a`), it calculates the WCAG relative luminance to accurately determine the visual brightness of the color (accounting for how the human eye perceives different wavelengths).
- **The Fallback:** If the perceived luminance is too low (meaning the color is dangerously dark and would make your text unreadable against dark backgrounds), the script rejects the color and returns a safe fallback (usually solid white `#ffffff`). This WCAG-based calculation is vastly superior to naive RGB addition!

### `haku_cache.sh` / `haku_cache.py` (Disposable Cache Paths)
Resolves disposable cache directories under `${XDG_CACHE_HOME:-$HOME/.cache}/hakuspace` without creating files on lookup. See [Disposable cache](cache.md) for the cache namespace contract.

### `haku_memory.py` & `desktop_grid.py` (Shared Runtime Helpers)
`haku_memory.py` provides shared process/memory accounting helpers for Hikai maintenance and diagnostics. `desktop_grid.py` provides shared desktop cell geometry math used by both standalone Desktop Icons and Hikai's native Desktop Widgets so icons and widgets share one non-overlapping grid.

### `haku_appearance.sh` (Appearance Defaults and Mode Mapping)
This library defines the built-in GTK/icon/cursor families and maps managed families by shell backend and color mode: Hikai switches between Dark (`Hikaide`, `Hikaide-Symbols`, `Haku-Dark`) and Light (`Hikaide-Light`, `Hikaide-Symbols-Light`, `Haku-Light`), while Classic maps managed families to its retro suite (`Cassettk`, `Cassetton`, `Cassettsor`). Third-party themes remain external and their icon accents are never modified. Cursor defaults remain `Haku-Dark`, size 24.

## Shell Backend & Picker Abstraction

### `haku_backend_lib.sh` (The Shell Switchboard)
Because HakuSpace lets you switch between **Classic** (Waybar/Rofi/SwayNC) and **Hikai** (Quickshell), scripts need an easy way to know which shell is currently active.
- **What it does:** Reads and manages the `~/.local/state/hakuspace/state/[shell].backend` file, and provides simple helper functions like `haku_backend_get()`, `haku_qs_mode()`, and `haku_qs_alive()`.
- **IPC helper:** `haku_qs_ipc` wraps requests to the selected Quickshell runtime and logs errors to `${XDG_RUNTIME_DIR}/hakuspace/qs.log`. Callers use the helper instead of duplicating invocation and error handling. See [Hikai](../hikai.md) for shell architecture.

### `haku_pick.sh` (The Universal Menu Prompt)
This frontend helper provides a common selection interface for scripts.
- **What it does:** Accepts options on standard input and writes the selected value to standard output.
- **Routing:** Delegates selection to the active shell frontend. Callers use the result without depending on the frontend's UI or transport details. Headless backends must not invoke it.

## Window Manager Abstraction

### `haku_wm.sh` / `haku_wm.py` (Unified Compositor Detection)
Provides canonical compositor detection (`hyprland`, `niri`, `mango`, `labwc`, `unknown`) and display names shared across Bash and Python scripts in `src/core/`. Live compositor socket/instance variables (`HYPRLAND_INSTANCE_SIGNATURE`, `NIRI_SOCKET`, `MANGO_INSTANCE_SIGNATURE`) take precedence, followed by case-insensitive token/substring matching across `XDG_CURRENT_DESKTOP` and `XDG_SESSION_DESKTOP`.

### `reload_config.sh` (The Universal Reloader)
HakuSpace supports four different Window Managers (Hyprland, Niri, MangoWM, and Labwc), which means applying a configuration change normally requires four different commands. This script abstracts that complexity away.
- **What it does:** Detects the active compositor through `haku_wm.sh` (`haku_detect_wm`).
- **Execution:** 
  - If you're on Hyprland, it runs `hyprctl reload`.
  - On Niri, it runs `niri msg action load-config-file`.
  - On MangoWM, it triggers `mmsg dispatch reload_config`.
  - On Labwc, it executes `labwc --reconfigure`.
- **Why it matters:** Because of this library, other scripts (like theme switchers or setting toggles) don't need to care about which Window Manager you are using. They just call `reload_config.sh` and trust that the system will handle it correctly!

---
**Previous:** [Management](../management.md) | **Next:** [Theming Engine](theme.md)
