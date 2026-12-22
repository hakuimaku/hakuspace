<div align="center">

# Haku Space
Wayland dotfiles and desktop shell for Hyprland / Niri / MangoWM / Labwc

**Classic** (Waybar / Rofi / SwayNC) + **Hikai** (Quickshell-native desktop experience)

*Haku (ハク) is the very highest Value, the manifestation of a wish. It means "the shape of a soul," "that which is irreplaceable."*
    <div align="right">
        <i>- Made in Abyss -</i>
    </div>

</div>

<p align="center">
    <a href="https://github.com/hyprwm/Hyprland"><img alt="Hyprland" src="https://img.shields.io/badge/-Hyprland-%23212121?style=for-the-badge&logo=wayland&logoColor=%23FFFFFF&labelColor=%23000000"></a>&nbsp;
    <a href="https://github.com/YaLTeR/niri"><img alt="Niri" src="https://img.shields.io/badge/-Niri-%23212121?style=for-the-badge&logo=wayland&logoColor=%23FFFFFF&labelColor=%23000000"></a>&nbsp;
    <a href="https://github.com/mangowm/mango"><img alt="MangoWM" src="https://img.shields.io/badge/-MangoWM-%23212121?style=for-the-badge&logo=wayland&logoColor=%23FFFFFF&labelColor=%23000000"></a>&nbsp;
    <a href="https://github.com/labwc/labwc"><img alt="Labwc" src="https://img.shields.io/badge/-Labwc-%23212121?style=for-the-badge&logo=wayland&logoColor=%23FFFFFF&labelColor=%23000000"></a>&nbsp;
    <br />
    <a href="https://github.com/hakuimaku/hakuspace/commits/main"><img alt="Last Commit" src="https://img.shields.io/github/last-commit/hakuimaku/hakuspace?style=for-the-badge&label=Last%20Commit&labelColor=%23000000&color=%23212121&logo=git&logoColor=%23FFFFFF"></a>&nbsp;
    <a href="https://github.com/hakuimaku/hakuspace/stargazers"><img alt="Stars" src="https://img.shields.io/github/stars/hakuimaku/hakuspace?style=for-the-badge&label=Stars&labelColor=%23000000&color=%23212121&logo=github&logoColor=%23FFFFFF"></a>&nbsp;
    <a href="https://github.com/hakuimaku/hakuspace"><img alt="Repo Size" src="https://img.shields.io/github/repo-size/hakuimaku/hakuspace?style=for-the-badge&label=Repo%20Size&labelColor=%23000000&color=%23212121&logo=github&logoColor=%23FFFFFF"></a>
</p>

| <img width="1920" height="1080" alt="Hikai topbar, HakuMenu, terminal and file manager" src="assets/screenshot/hikai-1.webp" /> | <img width="1920" height="1080" alt="Hikai leftbar, Dashboard, Temp Note and Task Manager overlay pills" src="assets/screenshot/hikai-3.webp" /> |
|--|--|
| <img width="1920" height="1080" alt="Classic retro topbar, Rofi launcher and SwayNC notification center" src="assets/screenshot/classic-1.webp" /> | <img width="1920" height="1080" alt="Classic desktop on Labwc with fastfetch terminal and file manager" src="assets/screenshot/classic-2.webp" /> |

<div align="center">

[Installation](#installation-guide) · [Shell Modes](#shell-modes) · [Update & Maintenance](#update--maintenance) · [Keybinding](#keybinding) · [Docs](#documentation) · [Troubleshooting](#troubleshooting)

[![Discord](https://img.shields.io/badge/Discord-7289DA?style=for-the-badge&logo=discord&logoColor=white)](https://discord.gg/Juuun8sXsN) [![TikTok](https://img.shields.io/badge/TikTok-000000?style=for-the-badge&logo=tiktok&logoColor=white)](https://www.tiktok.com/@hakuimaku2372)

</div>

- **Dual Shell Modes:** Switch anytime between **Classic** (`Waybar` / `Rofi` / `SwayNC` retro 9-scheme UI) and **Hikai** (`Quickshell` native shell).
- **Multi-WM Support:** Hyprland, Niri, MangoWM, and Labwc share the same scripts, state, theming, and `~/hakucfg` customization layer.
- **Hyprland Floating Mode:** Toggleable floating workflow with themed `hyprbars` titlebars (using [omarchy-hyprland-titlebars](https://github.com/omacom/omarchy-hyprland-titlebars) plugin), minimize/restore, keyboard and drag-to-edge snapping (plus top-center maximize), persistent window geometry, and Hikai's adaptive multi-row `Alt + Tab` window switcher.
- **Arch Linux Focused:** Actively developed and tested on **Arch Linux** (legacy [Fedora](docs/fedora_guide.md) and [NixOS](docs/nixos.md) guides are kept for reference only).
- **Safe & Modular:** Deep Symlink or Copy deployment, automatic backups before changes, and read-only diagnostics via `./doctor.sh`.

---

## Shell Modes

- **Hikai (Quickshell):** Integrated bar (`topbar` / `leftbar`), taskbar/dock, HakuMenu, dashboard, notifications, wallpaper browser/video renderer, image editor, and lock screen.
- **Classic (Waybar / Rofi / SwayNC):** Retro window-titlebar top bar, unified Rofi menus, `SYSTEM MONITOR` SwayNC, cassette `Hyprlock`, and a 9-scheme palette synced from your wallpaper (plus manual `colorful`).

Switch or check the active shell anytime:

```bash
~/.local/bin/backend_switcher.sh            # Open interactive selector
~/.local/bin/haku_backend.sh set hikai      # Switch to Hikai
~/.local/bin/haku_backend.sh set classic    # Switch to Classic
```

### Tensey Agent in Hikai

[Tensey Agent](https://github.com/hakuimaku/tensey-agent) is optional. Choose
**Settings → Agent → Clone** to get the main branch with Git. Hikai uses
Python 3.12+ to run the checkout directly. HakuSpace install, update and
doctor leave it alone. To check the source manually, run

```bash
cd "${XDG_DATA_HOME:-$HOME/.local/share}/hakuspace/tensey-agent"
python3 -I -B src/tensey_agent config schema
```

Stop the runtime and choose **Update** to pull fast-forward changes. If the
pull fails, **Clone again** asks for confirmation, checks the new source and
keeps the old checkout in a sibling directory. Resolve local changes before
updating. If you remove the checkout, reopen Agent settings and choose
**Clone** again. If main lacks direct Python launch support, use **Update**
once that support lands.

Models, server binaries, settings and history are separate from this checkout.
Point **Settings → Agent** at an existing GGUF and compatible llama-server.
The default data directory for these files is
`~/.local/share/tensey-agent`. Keep the systemd user manager and CPU sensors
available for local inference.

Open the status button for diagnostics and runtime controls. Sending the first
prompt creates a conversation when history is enabled. Use the history and
memory buttons to manage saved turns and shared notes. **Shared memory** shows
the profile's token capacity reported by Tensey Agent. You can edit the
profile while the model is stopped. New responses indicate when the profile
was included or skipped because of a context or tokenizer limit.
Settings reads the CLI
schema on open. **Apply** validates and saves the entire draft. A conflict
keeps the draft visible until you discard and reload. Restart the runtime
explicitly to apply startup changes.

<details>
<summary>Core stack & package lists</summary>

Package manifests: [pkg-core](src/packages/pkg-core.txt) · [pkg-service](src/packages/pkg-service.txt) · [pkg-optional](src/packages/pkg-optional.txt) · [pkg-hyprland](src/packages/pkg-hyprland.txt) · [pkg-niri](src/packages/pkg-niri.txt) · [pkg-mango](src/packages/pkg-mango.txt) · [pkg-labwc](src/packages/pkg-labwc.txt)

- **Shell / Bar / Launcher:** [Quickshell](https://quickshell.org/), [Waybar](https://github.com/alexays/waybar), [Rofi](https://github.com/davatorium/rofi), [SwayNC](https://github.com/ErikReider/SwayNotificationCenter)
- **Terminal & Prompt:** [Kitty](https://github.com/kovidgoyal/kitty), [Fish](https://fishshell.com/) + [Starship](https://starship.rs/)
- **Files, Media & Lock:** [Thunar](https://docs.xfce.org/xfce/thunar/start), [Awww](https://codeberg.org/LGFae/awww), `mpvpaper`, [Hyprlock](https://github.com/hyprwm/hyprlock), [Hypridle](https://github.com/hyprwm/Hypridle), [gpu-screen-recorder](https://git.dec05eba.com/gpu-screen-recorder/about/), [Ly](https://codeberg.org/fairyglade/ly#systemd)

</details>

---

## Installation Guide

> [!note]
> Requires an existing **Arch Linux** (or derivative) base with network, audio, Bluetooth, and GPU drivers already working.

```bash
# Clone latest git, run installer, and deploy to your home directory
git clone https://github.com/hakuimaku/hakuspace.git ~/hakuspace
cd ~/hakuspace
chmod +x install.sh
./install.sh
```

Restart and log in to **Hyprland**, **Niri**, **MangoWM**, or **Labwc**.

- Want manual step-by-step control or **Quickshell-only (Hikai)** on your own WM config? See [Manual / Modular Workflow](docs/management.md#5-manual--modular-workflow).
- Install or inspect the visual themes (`Haku-Dark` / `Hikaide` / `Hikaide-Symbols` + `Cassettk` / `Cassetton` / `Cassettsor`) independently anytime with `./scripts/setup.sh setup` and `./scripts/setup.sh status` (see [Visual Setup](docs/visual-setup.md)).
- Optional post-install extras: `yay -S waybar-cava` (Classic Waybar visualizer) and `xhost +si:localuser:root` (if root X11 GUI apps like `GParted` need display access).

---

## Update & Maintenance

```bash
cd ~/hakuspace
./update.sh                  # Pull, deploy, migrate, sync state, and run diagnostics
./doctor.sh                  # Read-only health check for symlinks, state, and hakucfg
./rollback.sh                # Restore a previous ~/.backup/Backup_* snapshot
./unlink.sh --all <wm>       # Safely remove managed symlinks (hyprland|niri|mango|labwc)
```

Personal overrides live in `~/hakucfg` and are never silently overwritten. For full details on deployment modes, migrations, visual themes, and safe uninstallation, see [Management & Deployment](docs/management.md).

---

## Keybinding

Common hotkeys across compositors (full configs: [Hyprland](src/home/.config/hypr/config/keybinding.lua) · [Niri](src/home/.config/niri/keybinds.kdl) · [MangoWM](src/home/.config/mango/bind.conf) · [Labwc](src/home/.config/labwc/rc.xml#L267)):

| Bind | Function | Bind | Function |
|---|---|---|---|
| `SUPER + Space` | App Launcher | `SUPER + Q` | Kitty Terminal |
| `SUPER + C` | Close Window | `SUPER + E` / `B` | File Manager / Browser |
| `SUPER + TAB` | Haku Menu | `SUPER + N` | Notification Center |
| `SUPER + V` / `SHIFT + V` | Clipboard / Wipe | `SUPER + /` | Emoji Menu |
| `SUPER + P` / `SHIFT + P` | Screenshot / Fullscreen | `SUPER + K` / `SHIFT + K` | Screen Recorder / Select Screen |
| `SUPER + Y` / `SHIFT + Y` | Wallpaper / Theme | `SUPER + T` | Cava Underbar |
| `SUPER + Z` / `SHIFT + Z` | Taskbar / Bar Mode (Hikai) | `SUPER + CTRL + Z` | Toggle Waybar (Classic) |
| `SUPER + SHIFT + E` / `Q` | Exit Session / Power Menu | `SUPER + 1..9` | Switch Workspace (`SHIFT` to move) |

<details>
<summary>Window-manager specific binds (Hyprland / Niri / MangoWM / Labwc)</summary>

| WM | Bind | Function |
|---|---|---|
| **Hyprland** | `SUPER + W / SHIFT + W` | Toggle Float / Toggle Hyprbars Titlebar |
| | `SUPER + F / Arrows` | Maximize / Snap Left·Right·Up·Down (Floating Mode) |
| | `ALT + TAB / SHIFT + TAB` | Window Switcher (Hikai) |
| | `SUPER + D / SHIFT + D` | Scroller Column Resize (`+0.1` / `-0.1`) |
| | `SUPER + L` / `X` / `F1` | Cycle Layout / Scratchpad / No-gap Mode |
| | `SUPER + U / = / -` | Cursor Zoom |
| **Niri** | `SUPER + G` / `M` / `ALT + F` | Overview / Maximize to Edges |
| | `SUPER + D / SHIFT + D` / `Mod + Shift + /` | Column Width (`±10%`) / Hotkey Overlay |
| **MangoWM** | `SUPER + G` / `ALT + TAB` / `D` | Overview / Proportion Preset |
| | `SUPER + ALT + R` / `CTRL + ALT + Delete` | Reload Config / Quit MangoWM |
| **Labwc** | `SUPER + M` / `S` / `D` / `F` | Maximize / Minimize / Show Desktop / Fullscreen |
| | `ALT + \`` / `ALT + Tab` / `ALT + WASD` / `SUPER + Arrows` | Client Menu / Cycle / Resize / Snap |

</details>

---

## Documentation

Full technical and developer documentation lives in `docs/` (Vietnamese translations in `docs/vietnamese/`):

- **Start here:** [Architecture Overview](docs/architecture.md) · [Management & Deployment](docs/management.md) · [Visual Setup](docs/visual-setup.md)
- **Hikai (Quickshell):** [Hikai Architecture](docs/hikai.md)
- **Core internals (`src/core/`):** [Core Structure](src/core/README.md) · [Libraries](docs/core/lib.md) · [Theming](docs/core/theme.md) · [State](docs/core/state.md) · [Cache](docs/core/cache.md) · [Menu](docs/core/menu.md) · [System](docs/core/sys.md) · [Utilities](docs/core/util.md) · [Mini-Apps](docs/core/app.md)
- **Legacy references:** [Fedora Guide](docs/fedora_guide.md) · [NixOS Integration](docs/nixos.md)

---

## Troubleshooting

- **Hikai fails to start:** Check `~/.local/bin/haku_backend.sh --verify` or recover to Classic with `~/.local/bin/haku_backend.sh --recover`. Runtime logs are under `${XDG_RUNTIME_DIR}/hakuspace/`; install/update transcripts are under `log/`.
- **Dark band on top edge when dragging Hyprland windows:** Caused by enabling `decoration.motion_blur` and `decoration.wobble` in [config.lua](src/home/.config/hypr/config/config.lua). Set both `enabled = false` to avoid it.
- **Broken links or config issues:** Run `./doctor.sh` (read-only diagnostics) or `./rollback.sh` to restore a backup.
- **Need help?** Open a GitHub issue or join [Discord](https://discord.gg/Juuun8sXsN).

---

## Contributing, Credits & License

- Personal dotfiles setup — PRs and forks are welcome.
- **Maintainer:** [hakuimaku](https://github.com/hakuimaku) · **Wallpapers:** [hakuspace-archive](https://github.com/hakuimaku/hakuspace-archive)
- **License:** MIT

### Community contributors

| Contributor | Contribution | References |
|---|---|---|
| [tspillow](https://github.com/tspillow) | Created the `tokyo` Waybar style, retired when Classic adopted the 8-scheme layout. | [`5267a4df`](https://github.com/hakuimaku/hakuspace/commit/5267a4df), [`4ea823c2`](https://github.com/hakuimaku/hakuspace/commit/4ea823c2) · [Last version](https://github.com/hakuimaku/hakuspace/tree/059575675bd2e5a064d18e6697d9b14155a64937/src/home/.config/waybar/tokyo) |
| [Arucaden](https://github.com/Arucaden) | Added auto-hide for Hikai's Top Bar, Left Bar, and Taskbar. Added a periodic prompt overlay for the auto-hidden Top Bar. Prevented overlapping screenshot captures and disabled shortcut repeat in Niri. | [PR #41](https://github.com/hakuimaku/hakuspace/pull/41), [PR #42](https://github.com/hakuimaku/hakuspace/pull/42), [PR #44](https://github.com/hakuimaku/hakuspace/pull/44) |
