# The Theming Engine in HakuSpace

HakuSpace's theming engine turns wallpaper or manual color choices into shared theme state, generated application styles and consumer updates.

In this document, we'll take a deep dive into how the theming engine and the smart Accent Color extraction mechanism actually work under the hood. Theme controllers and rendering/apply helpers live under `src/core/shared/`, while shared state and theme libraries live under `src/core/lib/`.

## The Complete Workflow

Whenever you change your wallpaper (whether you trigger it manually via `wallpaper_select.sh` or automatically through `random_wallpaper.sh`), the system kicks off a sequence of scripts to update your entire desktop's look. Here is the step-by-step breakdown:

### 1. Setting the Wallpaper (`wallpaper_set.sh`)

Images use awww in both modes. Hikai coordinates selection through wallpaper IPC and replaces video playback with Quickshell; see [Native Hikai wallpaper](#native-hikai-wallpaper).
Everything starts when you pick a new image. The system calls `wallpaper_set.sh`, which is responsible for physically displaying the wallpaper on your screen. 
- If you select a static image (`.png`, `.jpg`, `.gif`), it uses `awww` to render it. 
- If you pick a video wallpaper (`.mp4`), Classic uses `mpvpaper` and Hikai uses native Quickshell playback.
- This script creates blurred cache versions of the wallpaper, which are used later for elements like the Niri overview backdrop or Rofi backgrounds.
- **Persistent selection:** Classic and Hikai share `state_path("desktop.wallpaper.current.json")` (`~/.local/state/hakuspace/state/[desktop].wallpaper.current.json`). The legacy cache pointer is imported once and removed; no compatibility pointer is written. On Classic startup or mode entry, `wallpaper_resume.sh` starts awww and reapplies the saved image or video through `wallpaper_set.sh`.

### 2. Extracting the Colors (`get_accent_color.py`)
If you have the automatic color extraction enabled (which is controlled by the `ACCENT_COLOR_BASED_ON_WALLPAPER=true` flag inside your `~/hakucfg/setting.sh` file), the system calls our Python script: `get_accent_color.py`.
- This script leverages the `colorthief` library to analyze the wallpaper image and generate a palette of colors.
- It doesn't just pick a random color! It uses a specific algorithm based on your chosen `ACCENT_COLOR_MODE`. By default, it uses the **`vivid`** mode, which calculates the mathematical brightness and saturation of the extracted colors to find the most visually striking and readable option.
- Other available modes include **`dominant`** (the most common color in the image), **`brightest`** (the lightest color), and **`saturated`** (the most colorful option).

### 3. Safety Checks and Validation (`accent_color.sh`)
Not every color pulled from an image is suitable for a user interface. For example, if your wallpaper is very dark, the Python script might extract a deep gray or black. If we applied that to your fonts or UI outlines, you wouldn't be able to read anything!
- To prevent this, the extracted color is passed through a validation function called `accent_color_or_fallback`.
- This function double-checks the brightness of the color. If the selected color is deemed too dark or invalid, it rejects it and safely falls back to a predefined default color (`THEME_DEFAULT_ACCENT`). This ensures your UI is always readable and aesthetically pleasing.

### 4. Generating the Theme (`gen_style.sh`)
Once we have the perfect, validated Hex color code (e.g., `#ff6699`), it is handed to `theme_ctl.sh set-accent`, which saves canonical state and calls `gen_style.sh`. This is the workhorse of the theming engine.
- The script takes the Hex code and translates it into various color formats (RGB, RGBA) so different applications can understand it.
- It renders application-specific outputs from the same canonical state. Generated styles are output only; consumers must not use them to overwrite user preferences. Read the renderer source for its current output formats and targets.

### 5. Applying the Changes Live (`apply_style.sh`)
Generating the config files isn't enough; the applications need to know that their configs have changed. That's where `apply_style.sh` comes in.
- This script wakes up all the relevant applications and tells them to reload their configurations on the fly.
- Consumers either watch generated styles or receive a reload request through the apply helpers. `reload_config.sh` handles Window Manager reloads; each application adapter owns its update mechanism.

### 6. Automated Wallpaper Transitions (`random_wallpaper.sh`)
For those who want a dynamic desktop, `random_wallpaper.sh` automatically cycles through your wallpapers at a defined interval (`WALL_INTERVAL` in `setting.sh`).
- **Context-Aware Selection:** The script is smart enough to detect your current wallpaper mode. In Classic, if it detects that `mpvpaper` is actively running, it assumes you are in "lively mode" and will exclusively pick random video wallpapers (`.mp4`) from your `$WALL_MPV_DIR`. If `mpvpaper` is not running, Classic falls back to static images in `$WALL_DIR`. Hikai derives the video/image choice from native current state instead of process existence.
- **Accent Color Synchronization:** Just like manual selection, it triggers the entire color extraction pipeline. When transitioning between video wallpapers, it cleverly extracts the new accent color from generated thumbnail previews (under `${XDG_CACHE_HOME:-$HOME/.cache}/hakuspace/wallpaper/thumbnails/classic/`) to ensure your desktop UI changes color synchronously with the video, without any stutter.

## Customizing the Theming Engine

We've designed this system to be highly customizable. If you want to tweak how it behaves, you have several options:

1. **Disable Auto-Theming:** If you prefer a static color scheme that doesn't change with your wallpaper, simply open `~/hakucfg/setting.sh` and set `ACCENT_COLOR_BASED_ON_WALLPAPER=false`.
2. **Change the Extraction Mode:** Don't like the vivid colors? Open `~/hakucfg/setting.sh` and change `ACCENT_COLOR_MODE` to `dominant`, `brightest`, or `saturated` to suit your taste.
3. **Pick a Color Manually:** Sometimes you just want to choose the color yourself. You can run the `accent_color_picker.sh` script to open a graphical color picker. Whatever color you select there will immediately be sent through `theme_ctl.sh set-accent`, applied to your desktop, and synchronized through the HakuSpace internal icon accent engine according to `HAKU_ICON_THEME` and `HAKU_ICON_ACCENT_MODE`!
4. **Classic Color Schemes:** In Classic mode, `classic_palette.py` maps the extracted/selected `ACCENT_SEED` (via hue and saturation with hysteresis) — or a manual scheme selection via `theme_ctl.sh set-palette <auto|red|orange|yellow|green|blue|indigo|violet|gray|colorful>` — into one of 9 fixed opaque retro schemes (`colorful` is manual-only and adds per-module role accents in `palette.css`/`palette.rasi` while the 8 monochrome schemes alias them back to base tokens) rendered to `~/.local/state/hakuspace/theme/classic/` (`palette.css`, `palette.rasi`, `hyprlock-palette.conf`). Waybar, Rofi, SwayNC, Hyprlock, Classic AppBar, and Classic Cava consume these tokens directly.

## Visual Ecosystem (Icons, GTK & Cursor Sync)

Beyond just changing your terminal and status bar colors, HakuSpace comes with its own matching visual suite - **[Haku Cursor](https://github.com/hakuimaku/haku-cursor)**, **[Hikaide GTK](https://github.com/hakuimaku/hikade-gtk-theme)**, and **[Hikaide-Symbols](https://github.com/hakuimaku/hikaide-symbols)** - installed from temporary source downloads; see [visual installation and development](../visual-setup.md). `./scripts/setup.sh setup` builds/validates/installs them and removes those downloads; explicitly configured development sources are preserved; `hakuspace-archive` supplies wallpapers only through `./scripts/assets.sh`.

`update.sh` checks installed visual components after deploying dotfiles, retries pending activation, prompts to repair missing components, and offers an optional prompt to refresh/rebuild visual components via `./scripts/setup.sh` (preserving configured development source overrides).
The following commands are optional tools for visual maintenance and development.

Use `./scripts/setup.sh status` to inspect source locations and dirty state,
`./scripts/setup.sh update` to explicitly fetch/install current temporary sources,
or `./scripts/setup.sh apply symbols` to install one component. Configured
`HAKU_*_SOURCE` development checkouts are built in place for setup/apply and never
pulled or deleted. Existing local repositories remain untouched by staging cleanup.

HakuSpace derives repository revisions, dirty state and installed assets live.
Only explicit source locations are remembered through registered centralized state;
no separate installation manifest is read or written. Pending appearance activation
is retained in `[system].visual-reconcile.pending` and retried by setup/update/verify
without fetching sources again just to reactivate appearance. Reconciliation
uses current source core once per batch and preserves Light/Dark/Classic mapping,
XDG discovery and stateless accent sync. Installed assets remain usable independently
of the wallpaper archive or source checkouts.

Even better: your folder and system icons in `Hikaide-Symbols` automatically change color to match your active accent color! Here is how that pipeline works behind the scenes:

```text
Theme UI / wallpaper / CLI → theme_ctl
                                  → save canonical state ([theme].appearance.env)
                                  → gen_style
                                  → appearance_ctl sync-accent → haku_icon_accent.py
                                  → apply_style / reload consumers (desktop icons, WM, etc.)
```

### 1. The Theme & Appearance Controllers (`theme_ctl.sh` & `appearance_ctl.sh`)
Instead of having random scripts edit theme files directly, everything goes through two central controllers:
- **`theme_ctl.sh`**: The main entry point whenever you change your accent color, font, or font size.
  - Running `theme_ctl.sh set-accent '#AC7994'` saves the new color to `~/.local/state/hakuspace/state/[theme].appearance.env`, renders the new styles via `gen_style.sh`, asks `appearance_ctl.sh sync-accent` to recolor your icons first (via `haku_icon_accent.py`), and *then* reloads all desktop consumers via `apply_style.sh` so your apps immediately see the newly recolored icons.
  - Running `theme_ctl.sh apply` reconciles everything in the same safe order: renders style, synchronizes icons, and reloads consumers.
  - Changing only your font (`set-font`) or size (`set-size`) skips icon recoloring so it stays fast.
- **`appearance_ctl.sh`**: Manages your GTK theme, icon theme, and mouse cursor settings.

```bash
~/.local/bin/appearance_ctl.sh status
~/.local/bin/appearance_ctl.sh verify
~/.local/bin/appearance_ctl.sh apply
~/.local/bin/theme_ctl.sh set-accent '#AC7994'
~/.local/bin/theme_ctl.sh apply
```

### Native application mode selection & Visual Ecosystem controls

`appearance_ctl.sh apply-mode light|dark [backend]` selects the existing asset pair without rebuilding, extracting wallpaper colors, recoloring SVGs, or saving Hikai preferences:

| Shell & effective mode | GTK | Icons | Cursor |
| --- | --- | --- | --- |
| Hikai Dark | `Hikaide` | `Hikaide-Symbols` | `Haku-Dark` |
| Hikai Light | `Hikaide-Light` | `Hikaide-Symbols-Light` | `Haku-Light` |
| Classic (retro) | `Cassettk` | `Cassetton` | `Cassettsor` |

`apply` resolves Classic to `Cassettk` / `Cassetton` / `Cassettsor` (with `prefer-light` for Classic retro GTK) and Hikai to its validated saved `appearance.colorMode`. `DesktopColorScheme` applies Hikai dark/light names live when `shell.appearance.colorMode` changes. Custom theme names are preserved, and `HAKU_ICON_THEME=system` skips icon selection.

In Hikai **Settings → Ecosystem**, **Visual Ecosystem** provides a master toggle (`visualEcosystem`) and per-component toggles (`visualEcosystemGtk`, `visualEcosystemIcons`, `visualEcosystemCursor`) governing which managed components track theme/mode changes. Picking a manual GTK, icon, or cursor theme (`appearance_ctl.sh set-gtk | set-icons | set-cursor | set-cursor-size`) automatically disables that component's ecosystem toggle so future mode or shell switches leave the manual choice intact; re-enabling the toggle runs `appearance_ctl.sh apply-mode <mode> --force-managed` (and `sync-accent` for icons). On Hyprland, **Settings → WM → Hyprbar** lets titlebar colors follow Hikai's color mode (`hyprbarFollowColorMode`) or pin an explicit dark/light mode (`hyprbarColorMode`).

GTK3/GTK4 native settings are synchronized without changing fonts or user CSS. Existing managed Hikaide GTK4 links follow the selected theme. Both Hikaide names keep `gtk-application-prefer-dark-theme=0`: the theme name carries the appearance, so a persistent dark preference cannot accidentally select the Light theme's dark fallback. An already-running portal backend that cached old GTK settings may need one reload after upgrading; do not interrupt an open chooser.

### 2. Appearance selection and policy

The controller reads the active desktop GTK and icon theme names, with native GTK settings as a fallback. The shared defaults and family mapping live in `src/core/lib/haku_appearance.sh`; no separate appearance override file is loaded.

- Mode changes affect GTK only while `Hikaide` or `Hikaide-Light` is active, and icons only while `Hikaide-Symbols` or `Hikaide-Symbols-Light` is active. A custom selection in either component is preserved independently.
- Icon accent sync requires an active, recognized managed Hikaide-Symbols family. Third-party icon themes are never recolored, including when a legacy command environment sets `HAKU_ICON_ACCENT_MODE=on`. Both `auto` and `on` retain this managed-family restriction; `off` disables recoloring.
- `HAKU_ICON_THEME=system` remains an explicit script-level opt-out from icon changes.
- Icon discovery searches `${XDG_DATA_HOME:-$HOME/.local/share}/icons`, `~/.icons`, `/usr/local/share/icons`, then `/usr/share/icons`. Empty/unset `HAKU_ICON_DIR` uses this order; a nonempty value selects that root exclusively. Activation, metadata checks, status and accent targets share this resolver.
- Only writable, user-owned managed installations with the expected theme name and Hikaide metadata are recolored. System installations are activation-only; escaped symlinks and invalid/missing pair metadata cannot authorize writes. Multiple valid user installations produce a warning and all receive the canonical Dark/Light accents.
- Cursor defaults are `Haku-Dark`, size 24 (Classic maps managed cursors to `Cassettsor`). Mode-only operations also switch a managed Haku cursor between Dark and Light variants when the target variant is installed. Cursor updates always synchronize `gsettings`, `~/.icons/default/index.theme`, GTK 3/4 `settings.ini`, `~/.config/environment.d/90-hakuspace-cursor.conf`, `~/.config/labwc/environment.d/90-hakuspace-cursor.env`, `systemd --user` / D-Bus environment, and WM style outputs (`niri-style.kdl`, `hyprland-style.lua`, `mangowm-style.conf`).

### 3. The Built-in Icon Recoloring Engine (`haku_icon_accent.py`)
Located at `src/core/shared/haku_icon_accent.py` (and linked to `~/.local/bin/haku_icon_accent.py`), this pure-Python script safely updates SVG accent colors in your icon theme without needing any external dependencies.
Managed Hikaide-Symbols uses stateless accent reconciliation: Dark receives `ACCENT_DARK`, Light receives `ACCENT_LIGHT`, and `[theme].appearance.env` remains the source of truth. Sync uses `apply --no-backup`; it validates patched SVGs before atomic replacement, leaves matching files untouched, and creates no backup, receipt or current-accent state. Interrupted multi-file writes may leave mixed accents; rerun `appearance_ctl.sh sync-accent` to converge. Mode changes only select the installed variants.

Locks live under `${XDG_RUNTIME_DIR}/hakuspace/appearance/`, falling back to `${TMPDIR:-/tmp}/hakuspace-$UID/appearance/`. Successful managed reconciliation removes only legacy Hikaide backup entries identified by their theme, installation path, backend and hashed directory key; unrelated or unverified entries remain.

Generic usage retains checksum-verified backup/restore by default. Backups live under `${XDG_STATE_HOME:-$HOME/.local/state}/icon-accent`; `--state-dir PATH` selects a different backup root. Combining `--state-dir` with `--no-backup` is rejected. Stateless mode never constructs a backup manager and cannot restore previous artwork.

```bash
# Inspect managed artwork or reconcile both variants from canonical state:
python3 ~/.local/bin/haku_icon_accent.py --icons-dir ~/.icons status Hikaide-Symbols
~/.local/bin/appearance_ctl.sh sync-accent
# Generic, explicitly requested recoloring retains backups:
python3 ~/.local/bin/haku_icon_accent.py --icons-dir ~/.icons set '#89B4FA' --theme Example
python3 ~/.local/bin/haku_icon_accent.py --icons-dir ~/.icons restore Example
# Direct stateless use with a resolved path:
python3 ~/.local/bin/haku_icon_accent.py apply --theme-dir ~/.icons/Hikaide-Symbols --accent '#89B4FA' --no-backup
```

> [!NOTE]
> After icons are recolored, simply reopen your file manager or apps to see the fresh icons (HakuSpace won't forcefully kill your open Thunar windows).

---

## Headless Backend Split (Wallpaper & Niri Animations)

Wallpaper and animation operations use public facades, frontend adapters and headless controllers. This keeps the domain logic available independently of presentation. See [Hikai](../hikai.md) for shell architecture.

### Wallpaper Control (`wallpaper_select.sh` / `wallpaper_ctl.sh`)
- **`wallpaper_select.sh` (Facade):** The command bound to `SUPER + Y` and `SUPER + SHIFT + Y`. It opens the right wallpaper picker for your current shell mode, while keeping flags like `--static`, `--lively`, and `--exit` working as usual.
- **`wallpaper_rofi.sh` (Classic UI):** Builds the Rofi grid menu with thumbnails when you're in Classic mode.
- **`wallpaper_ctl.sh` (Headless Backend):** Discovers static/video wallpapers, generates missing video previews, applies the chosen wallpaper, and triggers accent extraction. It exposes explicit commands and JSON output for structured queries:

```bash
wallpaper_ctl.sh list-static --json
wallpaper_ctl.sh list-lively --json
wallpaper_ctl.sh apply-static <id-or-path>
wallpaper_ctl.sh apply-lively <id-or-path>
wallpaper_ctl.sh stop-lively
wallpaper_ctl.sh current --json
wallpaper_ctl.sh status --json
wallpaper_ctl.sh ensure-thumbnails
```

### Native Hikai Wallpaper

Hikai coordinates awww image application and per-output Qt Multimedia video surfaces through `WallpaperService.qml`. One managed Quickshell child owns all native video windows and decoders while video is active, independently of menu visibility. After awww commits an image, that child exits and releases its Qt/FFmpeg heap, image cache and graphics resources. Images allocate no native wallpaper renderer. The main shell keeps only output registration and small diagnostic records; it does not load Qt Multimedia. A private runtime socket carries selection/policy snapshots and readiness acknowledgements, preserving the per-output commit barrier. Closing the parent connection also closes the child. Both media kinds still run `wallpaper_set.sh` to generate the usual `walpaper_wide_gen.jpg`, `walpaper_box_gen.jpg` and Niri backdrop. Its right-edge wallpaper sidebar is independent of playback and uses cached still previews in a vertical carousel. Top-left and bottom-left flares join the Rounded Screen ceiling and floor. Only the TopBar’s right module lane hides on the requested output until closing finishes; left/center modules, OSD and tooltips retain their usual behavior. Theme → Change Wallpaper closes HakuMenu normally and opens the wallpaper sidebar independently from the right edge. The sidebar retains its opening/closing Bezier motion and the controls retain their own morph effects.

Use Up/Down or the wheel to browse, Ctrl + arrow keys to switch Images / Videos, Alt + arrows in Videos to cycle Low Memory / Screen / Original, and Enter to apply. The Images tab hides video quality controls; existing All filter preferences open Images. Buttons morph without brightening their background on hover. Wallpaper Settings uses the same morph controls with a moving selection surface. Selection outlines are omitted from the preview and type/quality strips. Build all videos prepares the whole collection using the selected profile, including videos hidden by search or filters, without applying a wallpaper. Clear cache removes unused video proxies while protecting active/prepared selections.

The quality section expands when Videos is selected and collapses when returning to Images, animating only inside the stable drawing window. Wallpaper preferences live under **Settings → Wallpaper** inside Hikai's grouped category sidebar.

The compact heading sits above search. Library choices are tabs with a moving underline; video quality uses separate cards with frame-rate/resolution details and a moving HakuMenu selection surface. Button backgrounds expand and round on hover, contract on press, then recover on release. The footer omits the shortcut guide.

An existing shell that already loaded the old in-process decoder needs one full Quickshell restart to discard that heap. Measurements report shell memory separately from `totalRssKiB` / `totalPssKiB`, which include the renderer. Process isolation adds an engine/startup cost while video is active; combined PSS is more useful than summed RSS because shared library pages can appear in both processes.

Wallpaper preferences live in `~/hakucfg/hikai/hikai-wallpaper.json` under Settings → Wallpaper. Screen is the default for new/reset preferences and targets the largest output at up to 60 fps, preserving lower source frame rates; existing saved profile choices are retained. Low Memory builds bounded 720p/24 fps proxies; Original uses the source. Proxies, still thumbnails, Classic previews and backdrop images live under `${XDG_CACHE_HOME:-$HOME/.cache}/hakuspace/wallpaper/`, leaving original media unchanged. This directory is disposable; see the [cache contract](cache.md). Missing proxy tools do not prevent explicit Original playback through Qt.

The Python controller prepares a candidate with `select`. Video commits after native surfaces report a valid frame; image commits after awww applies it successfully, then releases any native video. Failed preparation or application retains the preceding wallpaper. Fullscreen pause and decoder unload affect native video per output. Current and diagnostic records use `[desktop].wallpaper.current.json` and `[desktop].wallpaper.runtime.json`; random rotation uses managed current state in Hikai.

Classic keeps its existing awww/mpvpaper flow. Native handoff stops the legacy video process once when Hikai takes background ownership; returning to Classic restores the compatibility selection.

### Niri Animation Switcher (`niri_animation_switcher.sh` / `niri_animation_ctl.sh`)
- **`niri_animation_switcher.sh` (Facade):** Opens the animation picker for the selected shell mode.
- **`niri_animation_rofi.sh` (Classic UI):** Displays the Rofi menu for Niri animation presets.
- **`niri_animation_ctl.sh` (Headless Backend):** Reads and updates `niri-animation.kdl` (`list [--json]`, `get <mode>`, `set <mode> <option-id>`) and validates the KDL config safely.

---
**Previous:** [Core Libraries](lib.md) | **Next:** [System Management](sys.md)

## Hikai Light Mode and dual accents

**Settings → Look → Theme** toggles Dark or Light in Hikai and commits
`appearance.colorMode` in `~/hakucfg/hikai/hikai-shell.json` immediately through
`SettingsCoordinator`. The main shell synchronizes
`org.gnome.desktop.interface color-scheme` (`prefer-light` or `prefer-dark`) with
the active mode. Switching to Classic applies Classic's retro GTK/icon/cursor
suite (`Cassettk` / `Cassetton` / `Cassettsor`) and `prefer-light` while keeping
Hikai's saved `appearance.colorMode` intact; returning to Hikai restores it without
reanalyzing the wallpaper. Renderer children do not write desktop preferences.
Surface tones use `ink`, `dark`, `soft`, and `slate` across both Dark and Light palettes.

`theme_ctl.sh set-accent HEX` accepts a seed. Manual selection and wallpaper extraction
share `accent_palette.py`, which preserves hue/saturation while adjusting lightness
for at least 4.5:1 contrast on dark surfaces and 7:1 on light surfaces.
Grayscale seeds stay grayscale. `theme_ctl.sh apply` refreshes the saved variants
from their existing seed, so contrast adjustments do not require wallpaper analysis.
Canonical `[theme].appearance.env` uses `THEME_STATE_VERSION=2`, `ACCENT_SEED`,
`ACCENT_DARK`, `ACCENT_LIGHT`, `FONT_FAMILY`, and `FONT_SIZE`. Existing single-accent
state migrates atomically on load, retaining typography. Generated files are never
read to recover canonical state.

Legacy `ACCENT_COLOR` is a runtime alias for `ACCENT_DARK`; `theme_ctl.sh get accent`
continues to return that dark-compatible color. Classic/global renderers and icon
accent synchronization use it. `quickshell.json` contains `accentDark` and `accentLight`;
`Theme.qml` chooses between them reactively, so mode changes do not rewrite generated
files or invoke ColorThief.

## Dual-mode WM, Kitty & Btop state rendering

`gen_style.sh` always renders both `theme/hikai/` and `theme/classic/` variants regardless of which shell is currently active, then atomically publishes the active backend's files to the shared `THEME_RENDER_DIR` state paths (`hyprland-style.lua`, `niri-style.kdl`, `mangowm-style.conf`, `kitty-style.conf`) and `~/.config/btop/themes/HakuBtop.theme`. It also updates Labwc (`~/.themes/hakulab/labwc/themerc` and `~/.config/labwc/rc.xml` from `rc.xml.template`) via `classic_palette.py render-labwc`. Backend transitions in `haku_backend.sh` invoke `gen_style.sh` and reload the active WM and Kitty sockets under the transition cover.

- **Window Manager state (`hyprland-style.lua`, `niri-style.kdl`, `mangowm-style.conf`):** Each WM loads its single state file before user `*-custom` overrides. The `hikai` state uses `$ACCENT_COLOR` for WM focus/active borders and retains Hikai's rounded/translucent rules; the `classic` state uses the active Classic scheme's `select_bg` accent for borders (falling back to `$ACCENT_COLOR` if unavailable), sets zero gaps/rounding, disables blur and shadows, and forces window/layer opacity rules to `1.0`.
- **Kitty & Btop:** Kitty includes `theme/kitty-style.conf` after its base defaults and before `~/hakucfg/config/kitty.conf`. In Hikai, `kitty-style.conf` and `HakuBtop.theme` follow `$ACCENT_COLOR`; in Classic, `kitty-style.conf` uses `background_opacity 1.0` with the active scheme's `kitty-palette.conf`, while `HakuBtop.theme` uses a fixed Classic palette independent of accent color changes.

## Kitty in Hikai Light

The main shell synchronizes Kitty with the live Light mode, surface and accent draft.
The managed `theme/kitty-mode.conf` supplies light background, contrast-correct ANSI
colors, cursor, selection and tab colors. Dark and Classic clear this override so
Kitty resumes its active `kitty-style.conf` and custom colors. In `kitty.conf`, the
`kitty-mode.conf` include follows `~/hakucfg/config/kitty.conf`, while fonts, key
bindings and user opacity remain under their existing owners. Open Kitty instances
reload through their existing remote-control sockets; new terminals read the same
override. Changing only a surface or mode does not extract wallpaper colors or rewrite
the custom Kitty configuration.

In Hikai, Cava Underbar uses opaque wave/capsule colors matching its attachment surface, with the crest sharing the body's color while keeping its stable, click-through window.
