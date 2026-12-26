# Visual installation and development

See the Vietnamese version: [VN_visual-setup](./vietnamese/VN_visual-setup.md).

HakuSpace installs both visual families through `scripts/setup.sh`: Hikai
(`Haku Cursor`, `Hikaide` GTK, `Hikaide-Symbols`) and Classic (`Cassettk` GTK,
`Cassetton` icons, `Cassettsor` cursor). Normal users retain only installed assets: source repositories
are shallow-cloned at their latest default branch into private temporary staging,
built, validated and installed, then removed. Success, clone/build/install/verify
failure and trapped INT/TERM all clean that staging. No source checkout or source
cache is kept under HOME.

```bash
./scripts/setup.sh setup
./scripts/setup.sh status
./scripts/setup.sh verify
```

Staging uses a writable user-owned `$XDG_RUNTIME_DIR` when available, otherwise
`${TMPDIR:-/tmp}`. Cleanup only removes directories created by this invocation;
existing local repositories are not adopted or deleted. GTK, icons and cursor
files already installed under `~/.themes` and `~/.icons` remain available after
source cleanup. `hakuspace-archive` and `scripts/assets.sh` supply wallpapers only.

`update.sh` checks installed visual files after deploying dotfiles (including
after a reboot), preserves configured development source overrides, and asks
before installing or repairing any missing upstream component. If a configured
development-source component is missing, it can be applied via `setup.sh apply`.
When all 6 components verify OK, `update.sh` skips per-component repair prompts
and still offers an optional `"Check for updates and rebuild/replace visual ecosystem components?"`
prompt (`scripts/setup.sh update`). GTK, icon
and default Haku cursor (`Haku-Dark` / `Haku-Light`) installations require both dark
and light variants. These checks use installed
files rather than the deleted temporary sources or ownership metadata alone.
`./scripts/setup.sh verify <component>` performs this read-only component check.
To refresh installed assets explicitly, run `./scripts/setup.sh update [component]`;
this fetches current disposable sources even when assets are already installed.
There is no retained Git history or installed-revision manifest to compare.
`./scripts/setup.sh apply <component>` installs one component, using temporary
sources when no development source was configured.

## Installation, selection and activation

Installed assets and selected themes are separate states. Installing GTK/icons does
not silently replace Adwaita or a third-party choice. Setup asks separately whether
to activate each of the four GTK/icon components (`Hikaide`, `Cassettk`,
`Hikaide-Symbols`, `Cassetton`) for the current mode when an external theme is
selected. Declining, including
noninteractive EOF, preserves that component's selected theme and native settings.
Later updates also require confirmation before replacing an external theme.

An already selected managed family follows the existing mode policy: Classic uses
`Cassettk` (GTK), `Cassetton` (icons) and `Cassettsor` (cursor); Hikai follows its
saved Light/Dark preference across `Hikaide`, `Hikaide-Symbols` and `Haku-*`.
Activation never changes the shell backend or the saved Hikai preference. Unrelated
GTK keys/comments and custom CSS are preserved; when a managed GTK4 CSS override
symlink is present, it switches between `Hikaide*` and `Cassettk`.

When switching between Hikai and Classic, or toggling Hikai Dark/Light mode when
the target managed cursor variant is installed (`Haku-Dark` / `Haku-Light` ↔
`Cassettsor`), HakuSpace updates `gsettings`, `~/.icons/default/index.theme`,
GTK 3/4 `settings.ini` (cursor keys `gtk-cursor-theme-name` / `gtk-cursor-theme-size`
are always written; GTK/icon theme names update when managed families are active),
`~/.config/environment.d/90-hakuspace-cursor.conf`,
`~/.config/labwc/environment.d/90-hakuspace-cursor.env`, the `systemd --user`
and D-Bus activation environments, plus the WM style configs (`niri-style.kdl`,
`hyprland-style.lua`, `mangowm-style.conf`) and reloads the active compositor
(`hyprctl setcursor` + `hyprctl reload`, `niri msg action load-config-file`,
`mmsg dispatch reload_config`, or `labwc --reconfigure`).

For assets already installed, `appearance_ctl.sh` provides explicit activation and
manual picker commands without downloading:

```bash
./src/core/shared/appearance_ctl.sh activate gtk
./src/core/shared/appearance_ctl.sh activate cassettk
./src/core/shared/appearance_ctl.sh activate symbols
./src/core/shared/appearance_ctl.sh activate cassetton
./src/core/shared/appearance_ctl.sh inspect
./src/core/shared/appearance_ctl.sh set-gtk <THEME>
./src/core/shared/appearance_ctl.sh set-icons <THEME>
./src/core/shared/appearance_ctl.sh set-cursor <THEME> [SIZE]
./src/core/shared/appearance_ctl.sh set-cursor-size <SIZE>
./src/core/shared/appearance_ctl.sh apply --force-managed
```

## Visual Ecosystem & Appearance Controls in Hikai Settings

In Hikai Settings, appearance synchronization can be toggled cleanly without
editing files by hand:

- **`Settings → Ecosystem → Visual Ecosystem`**: Master switch (`visualEcosystem`)
  plus per-component sync toggles for GTK (`visualEcosystemGtk`), Icons
  (`visualEcosystemIcons`), and Cursor (`visualEcosystemCursor`). Turning a
  toggle off stops automatic family/mode switching for that component while
  leaving the others managed.
- **Manual GTK / Icon / Cursor pickers**: Picking a theme or cursor directly
  (backed by `appearance_ctl.sh set-gtk` / `set-icons` / `set-cursor` /
  `set-cursor-size`) automatically turns off only that component's Visual
  Ecosystem sync toggle so your custom selection survives future Dark↔Light and
  Classic↔Hikai switches. Re-enabling the toggle runs `apply --force-managed` to
  restore managed sync.
- **Dark↔Light color mode & Hyprbar**: Toggling Hikai Dark/Light mode syncs
  `DesktopColorScheme`, managed GTK/icon/cursor variants, and (on Hyprland)
  `Settings → WM → Hyprbar` (`hyprbarFollowColorMode`, `hyprbarColorMode`).

`setup.sh status` reports component `installed=yes|no`, `gtk_theme_selected`,
`icon_theme_selected`, and `activation_pending` separately. Selection is read from
GSettings, with native GTK settings as the fallback when GSettings is unavailable.
`appearance_verified` checks assets/deployment and does not itself confirm activation.
A successful activation requires both settings application and strict GSettings
readback of the requested selection, including managed Light/Dark changes during strict setup or
recovery. Failed, timed-out or invalid readback cannot be confirmed by matching
`settings.ini` values. Inspection may still report those persisted names, while
activation remains unverified and pending. A settings backend that ignores a
successful write does not confirm activation. Failures retain the installed assets and pending activation
intent; they do not report the batch as successfully applied.

The result distinguishes **installed**, **selected**, **applied**, and **session
pending**. Successful reconciliation prints the selected GTK/icon names and notes
that already running applications/session may cache styles and cursors. Reboot is
not the success criterion: settings synchronization and selection readback happen
before that message.

## Local development sources

Developers may provide their own source directories at independent absolute paths:

| Component | Source variable |
| --- | --- |
| `cursor` | `HAKU_CURSOR_SOURCE` |
| `gtk` | `HAKU_GTK_THEME_SOURCE` |
| `symbols` | `HAKU_ICON_THEME_SOURCE` |
| `cassettk` | `HAKU_CASSETTK_SOURCE` (fallback: `CASSETTK_SOURCE`) |
| `cassetton` | `HAKU_CASSETTON_SOURCE` (fallback: `CASSETTON_SOURCE`) |
| `cassettsor` | `HAKU_CASSETTSOR_SOURCE` (fallback: `CASSETTSOR_SOURCE`) |

```bash
HAKU_CURSOR_SOURCE="$HOME/src/haku-cursor" \
HAKU_GTK_THEME_SOURCE="/mnt/themes/hikade-gtk-theme" \
HAKU_ICON_THEME_SOURCE="$HOME/repos/hikaide-symbols" ./scripts/setup.sh setup

./scripts/setup.sh path symbols
./scripts/setup.sh apply cursor
./scripts/setup.sh apply gtk
./scripts/setup.sh apply symbols
./scripts/setup.sh apply all
```

Explicit and remembered development sources are used in place and **never deleted,
pulled, reset, stashed or switched to another branch** by HakuSpace. `setup` and
`apply` build their current contents, including dirty changes; non-Git source
directories are allowed. Explicit `setup.sh update` skips these overrides; developers
manage their own Git updates and run `apply` when ready. Each upstream retains
its own build/validation/install commands and managed destination guards.

Environment paths take precedence over remembered source intent. Successful
setup/apply remembers only explicit paths under
`~/.local/state/hakuspace/state/[system].visual-sources.json`, keyed by `cursor`,
`gtk`, `symbols`, `cassettk`, `cassetton` and `cassettsor`. Temporary source paths are never saved. Remove a remembered
key to return that component to disposable downloads. `status`, `path` and
`workspace` do not write that state. Without a retained development source, `path`
reports that none is configured. Legacy `appearance.env` is never executed.

Git metadata and installed assets are inspected live. No `assets/installed.env`
or other visual installation manifest is read or written. Installed assets are
marked for reconciliation through `[system].visual-reconcile.pending`, which also
retains explicitly confirmed GTK/icon activation intent. Successful source-core
appearance reconciliation clears it. If activation failed, a subsequent
`update` retries activation and returns without downloading/rebuilding sources;
`verify` also retries pending activation. The dotfile updater performs this
recovery once before considering component downloads and skips new downloads in
that recovery pass. Run `scripts/setup.sh update` again to explicitly fetch
new sources afterward. Light/Dark/Classic selection, XDG discovery and stateless
icon accents remain independent of the disposable source lifetime.

## VS Code multi-root workspace

Workspace generation is a development tool, not part of normal installation.
Configure retained Git source paths first, then run:

```bash
./scripts/setup.sh workspace
./scripts/setup.sh workspace /custom/path/HakuSpace.code-workspace
```

The default output is `~/HakuSpace.code-workspace`. It includes the HakuSpace
repository root, the three required Hikai development repositories (`cursor`,
`gtk`, `symbols`), and any configured Classic repositories (`cassettk`,
`cassetton`, `cassettsor` — up to 7 roots total), then prints a
`code <workspace-file>` command without executing it.
Missing development sources are reported without downloading anything. Existing
workspace settings and extra folders are preserved; differing or invalid files
must be edited manually or moved aside before regeneration.

The workspace groups independent projects for editing and search without coupling
their Git or update lifecycles. `install.sh` offers optional visual installation
and wallpapers as separate steps and does not generate a development workspace.

Former `hakuspace/ecosystem/<repo>` directories are only detected and warned about;
they are never moved, reused or deleted automatically. Review/back up local work
before handling old repositories manually.
