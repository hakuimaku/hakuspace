# Runtime state

Persistent feature state lives in `~/.local/state/hakuspace/state/`. Each filename begins with its owner's `[domain]` prefix. Renaming changes neither stored values nor feature defaults.

| Key | Filename |
| --- | --- |
| `shell.backend` | `[shell].backend` |
| `shell.memory-maintenance.json` | `[shell].memory-maintenance.json` |
| `shell.haku-space.enabled` | `[shell].haku-space.enabled` |
| `desktop.waybar.requested` | `[desktop].waybar.requested` |
| `desktop.appbar.enabled` | `[desktop].appbar.enabled` |
| `desktop.taskbar.requested` | `[desktop].taskbar.requested` |
| `desktop.dockbar.requested` | `[desktop].dockbar.requested` |
| `desktop.icons.enabled` | `[desktop].icons.enabled` |
| `desktop.icons.positions.json` | `[desktop].icons.positions.json` |
| `desktop.wallpaper.current.json` | `[desktop].wallpaper.current.json` |
| `desktop.wallpaper.runtime.json` | `[desktop].wallpaper.runtime.json` |
| `desktop.widgets.layout.json` | `[desktop].widgets.layout.json` |
| `theme.appearance.env` | `[theme].appearance.env` |
| `theme.classic.palette` | `[theme].classic.palette` |
| `theme.classic.palette.effective` | `[theme].classic.palette.effective` |
| `system.visual-sources.json` | `[system].visual-sources.json` |
| `system.visual-reconcile.pending` | `[system].visual-reconcile.pending` |
| `system.idle-inhibit.enabled` | `[system].idle-inhibit.enabled` |
| `system.nightlight.enabled` | `[system].nightlight.enabled` |
| `system.display-projection.json` | `[system].display-projection.json` |
| `cava.enabled` | `[cava].enabled` |
| `cava.position` | `[cava].position` |
| `cava.dynamic-position` | `[cava].dynamic-position` |
| `cava.color-mode` | `[cava].color-mode` |
| `cava.height` | `[cava].height` |
| `migration.hikai-layout-v11.json` | `[migration].hikai-layout-v11.json` |
| `migration.hikai-chrome-v6.json` | `[migration].hikai-chrome-v6.json` |

Bash consumers source `haku_state.sh` and call `haku_state_path KEY`. Always quote the returned path: brackets are shell glob characters. Python consumers import `state_path(KEY)` from `haku_state.py`; it returns a `pathlib.Path`. QML watchers and menu indicators use the readonly state properties in `Env.qml`. Resolving a path does not create state or validate/change its value.

Installation/update, early session startup, the Quickshell supervisor, and the backend CLI invoke `haku_state_migrate.py` before reading state or initializing defaults. Migration serializes against other state migrations with a directory lock and opens directories and entries without following symlinks. It preserves existing bytes and permissions, publishes canonical files without replacing an existing entry, and removes identical legacy duplicates. A canonical file always wins a conflict; the different legacy value is retained under `~/.local/state/hakuspace/migration-backup/state-naming-v1/` with a warning. Existing backups are never overwritten. Unsafe entries stop migration with a visible error, so startup does not replace missing canonical state with defaults after a failed upgrade.

The current Haku Space preference takes priority over its two older aliases. The obsolete Taskbar autohide file has no active writer; migration archives it and the desktop context menu no longer reads it. No canonical autohide preference is created.

Generated `niri-animation.kdl`, `theme/`, and `dynamic/` display outputs (`display.json`, `hyprland-display.lua`, `niri-display.kdl`, `mango-display.conf`) stay outside the runtime `state/` namespace. `/tmp/random_wallpaper_status` also keeps its existing path.


Theme appearance state uses `THEME_STATE_VERSION=2` with `ACCENT_SEED`, `ACCENT_DARK`,
`ACCENT_LIGHT`, `FONT_FAMILY`, and `FONT_SIZE`. `haku_theme.sh` atomically upgrades
legacy `ACCENT_COLOR` state while retaining typography. The runtime `ACCENT_COLOR`
alias selects `ACCENT_DARK` for Classic/global consumers. Hikai's independent
`appearance.colorMode` preference lives in `~/hakucfg/hikai/hikai-shell.json`,
not in an additional runtime state key. `theme.classic.palette` stores the user's
Classic color scheme request (`auto` or one of the 9 scheme IDs), while
`theme.classic.palette.effective` caches the derived scheme ID used for hue/saturation
hysteresis.

Visual setup stores only explicit source locations in `system.visual-sources.json`
and an operational activation retry flag in `system.visual-reconcile.pending`.
Git revisions, dirty status and installed asset presence are derived live; no
separate visual installation manifest is used. See [visual setup](../visual-setup.md).

Wallpaper selection and desktop icon positions are persistent state. Legacy cache entries are imported before startup/default initialization or direct component access, then removed. Existing canonical data wins; conflicting legacy bytes are archived in the existing migration backup directory. Cache imports use private file permissions. Deleting the [HakuSpace cache](cache.md) preserves both preferences.
