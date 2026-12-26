# Developer configuration

| Need to change | Edit |
| --- | --- |
| Spacing, padding, radius factors, palette, UI Kit sizing/border/hover tokens, tooltip & dropdown-arrow tokens, workarea edge emphasis, typography fallbacks, TopBar/Dock/OSD/HakuMenu/Dashboard/Action Layer/Task Manager/Agent layout bounds | `Design.qml` |
| Animation durations, factors and easing curves | `Motion.qml` |
| Shared icon glyphs, battery icon/state helpers, and Task Manager icon map | `UiCatalog.js` → Icons & Task Manager |
| HakuMenu tabs, status-bar layout options, and fixed General/Theme items | `UiCatalog.js` → HakuMenu |
| Theme options, accent/font-size presets, Power actions, Record modes, Display/Screen Share modes, Shell backend options | `UiCatalog.js` → Action Menu |
| Sidebar tools and Control Center quick actions | `UiCatalog.js` → Sidebar |
| Dashboard widget identity, titles and ordering | `UiCatalog.js` → Dashboard |
| Wallpaper kinds and video quality profiles | `UiCatalog.js` → Wallpaper |
| Settings category groups, rows, search metadata, WM/shell availability gating, status-bar preview metadata, Hikai config-editor filters, and reset descriptors | `SettingsCatalog.js` |
| Shell preference defaults and schema version | `Defaults.js` |
| Internal Hikai memory thresholds, warmup, sampling and cooldowns | `Memory.js` |
| Shared UI controls, variants, and semantic token cheat-sheet | `../components/ui/README.md` |
| Runtime state, IO, validation and persistence | `../services/` |

`Theme` and `HAnimation` remain the public runtime facades. Components keep
using them; presentation components may import the JavaScript catalogs directly.
Derived motion bindings remain in `HAnimation` so runtime overrides retain their
existing behavior. Shell wipe timings remain available through `Theme`.
Keep this directory static: no service imports, processes, file watchers or
runtime state. Generated theme overrides and settings drafts stay in services.
Data discovered or changed at runtime does not belong in `config/`: keep clipboard
records, notifications, process/device/font lists, wallpaper files, window models
and temporary UI state with their existing owners.

Dashboard widget implementations are mapped by stable `key` in
`components/dashboard/DashboardWidgetHost.qml`. Add a local Component mapping when
adding a new widget descriptor. Power/Record/Sidebar action execution and visibility
rules stay in their existing QML handlers and services.

`Defaults.shellDefaults()` returns a fresh nested snapshot on every call.
Python retains its standalone defaults, which must stay in parity with the backend
and Settings reset metadata.
