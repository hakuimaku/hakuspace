# HakuSpace Quickshell Components Architecture

This directory contains the user interface surfaces, overlays, panels, and reusable components of HakuSpace Quickshell.

## 1. Global Hierarchy & Lifecycle

```text
shell.qml (ShellRoot)
  │
  ├── ../ipc/                            ← External CLI/Process IPC Handlers (Scope - non-visual container)
  │     ├── NavigationIpc.qml            (navigation, hakumenu, actionMenu, launcher)
  │     ├── MediaIpc.qml                 (imageEditor, wallpaper, cavaUnderbar)
  │     ├── SystemIpc.qml                (idle, health, shellTransition, windowNavigator, picker, shell, lock, level)
  │     ├── UtilityIpc.qml               (desktopWidgets, taskManager, settings, tempNote, notif, agent)
  │     ├── SettingsObservationIpc.qml   (hikaiSettingsObservation, hikaiGeometryObservation, hikaiChromeObservation, hikaiVisualObservation)
  │     └── SettingsMutationOwner.qml    (hikaiSettingsMutationOwner / hikaiSettingsMutationFixture)
  │
  ├── Resident & Shell-Level Hosts       ← Top-level chrome & persistent surface hosts
  │     ├── LockSession.qml              (components/lock/)
  │     ├── MemoryMaintenanceHost.qml    (LazyLoader)
  │     ├── RoundedScreen.qml
  │     ├── TopBar.qml                   (components/top/, components/bar/)
  │     ├── LeftBar.qml                  (components/top/, components/bar/)
  │     ├── Taskbar.qml                  (components/appbar/)
  │     ├── DockBar.qml                  (components/dock/)
  │     ├── CavaRendererHost             (components/cava/)
  │     ├── DesktopWidgetsWindow         (components/desktop/)
  │     ├── WallpaperSurface             (components/wallpaper/)
  │     ├── BarTransitionOverlay.qml     (components/motion/)
  │     └── ShellTransitionOverlay.qml   (components/motion/)
  │
  └── EphemeralSurfaces.qml              ← Lazy-loaded on-demand overlays (per screen)
        ├── ImageEditorOverlay           (components/imageeditor/)
        ├── AvatarEditorOverlay          (components/imageeditor/)
        ├── WallpaperEditorOverlay       (components/imageeditor/)
        ├── AvatarFileChooser            (components/imageeditor/)
        ├── HakuMenuPanel.qml            (components/hakumenu/)
        ├── NotificationPopupFlare.qml   (LazyLoader; on-demand Top flare bed)
        ├── NavigationPanel.qml          (components/sidebar/, components/dashboard/)
        ├── SettingsPanel.qml            (components/settings/)
        ├── DesktopWidgetDrawerPanel.qml (components/desktop/)
        ├── AgentTrigger                 (components/agent/)
        ├── AgentPanel.qml               (components/agent/)
        ├── TempNoteOverlay.qml          (components/editor/)
        ├── TaskManagerHost.qml          (components/taskmanager/)
        ├── TaskManagerOverlayMonitor    (components/taskmanager/)
        ├── TrayMenuPanel.qml            (components/bar/)
        ├── AppBarMenuPanel.qml          (components/appbar/)
        ├── AppBarPreviewPanel.qml       (components/appbar/)
        ├── NotificationCenterPanel.qml  (components/notification/)
        ├── WallpaperQuickOverlay.qml    (components/wallpaper/)
        ├── WallpaperWorkspace.qml       (components/wallpaper/)
        ├── ActionMenuPanel.qml          (components/actionmenu/)
        ├── NotificationPopup.qml        (components/notification/)
        ├── LevelOsdOverlay.qml          (components/osd/)
        ├── CenterPromptOverlay.qml      (components/motion/)
        ├── WindowNavigatorOverlay.qml   (components/windownav/)
        └── WorkareaTooltipHost.qml      (components/base/)
```

Top-level `.qml` files in `components/` act as layer/window hosts, while subdirectories hold their internal content, views, and pure geometry modules.

## 2. Where to Change Variables

| What you want to change | Where to edit | Notes |
| --- | --- | --- |
| Colors, surface tones, border thickness, radius factors, workarea edge emphasis, tooltips, dropdown arrow, fonts, UI Kit sizing, and TopBar/Taskbar/Dock/OSD/HakuMenu/Dashboard/Action Layer/Agent bounds | `../config/Design.qml` | Read dynamically by `Theme.qml`, `ScreenGeometry.qml`, and `quickshell.json` overrides |
| Animation speeds, easing bezier curves, fade timings | `../config/Motion.qml` | Sourced by `HAnimation.qml` |
| Menu lists, action menu items, sidebar/control-center actions, status-bar layouts, icons | `../config/UiCatalog.js` | Static catalog used by HakuMenu, ActionMenu, Sidebar, Dashboard, Task Manager |
| Default settings preferences (dock, idle, topbar modules, schema version) | `../config/Defaults.js` | Schema & defaults synced with backend Python CLI |
| Settings categories, search metadata, WM/shell gating, Hikai config-editor filters | `../config/SettingsCatalog.js` | UI definitions and availability rules for the Settings panel |
| Internal memory thresholds, warmup, sampling intervals, and cooldowns | `../config/Memory.js` | Consumed by `MemoryMaintenanceHost` and memory guard helpers |
| Shared UI Kit controls, variants, and semantic token cheat-sheet | [`ui/README.md`](./ui/README.md) | Reusable primitives (`UI.Button`, `UI.Dropdown`, `UI.Banner`, etc.) |

> **Note on Geometry Engines**: Low-level geometry libraries (`ScreenGeometry.js`, `HakuMenuGeometry.js`, `FlareGeometry.js`, `LeftBarGeometry.js`, `ImageEditorGeometry.js`, `WindowNavigatorGeometry.js`) operate with `.pragma library` as pure mathematical calculation functions so they can be verified independently without a running QML engine. Their output is consumed at runtime by QML components (`ScreenGeometry.qml`, `HakuMenuAttachedFlare.qml`, etc.).

## 3. Directory Layout by Feature Domain

- `actionmenu/`: Full-screen/attached Action Menu pages, buttons, morph proxy, and selection pill.
- `agent/`: Bottom-edge `AgentTrigger`, `AgentPanel` chat surface, character poses, and chat text helpers.
- `appbar/`: Bottom taskbar mode, window buttons, menus, and hover previews.
- `bar/`: Shared status bar modules (`StatusModules`, `LeftStatusModules`), `LeftBarGeometry.js`, tray menu controller, and OSD bridge.
- `base/`: Reusable surface and interaction primitives (`LayerWindow.qml`, `LifecycleLoader`, `SafeZoneController`, `SafeZoneGeometry.js`, `FlarePanelWindow.qml`, `SurfaceScaleResync.qml`, `FloatingTooltip.qml`, `TooltipLayer.qml`, `HDrawer.qml`, `HTooltip.qml`, `MarqueeText.qml`, `MenuContent.qml`, `MenuPage.qml`).
- `cava/`: Audio visualizer bar renderers (`CavaRendererHost`).
- `dashboard/`: Media card, bio widget, calendar, cava visualizer, system gauges, device hub.
- `desktop/`: Desktop widgets overlay (`DesktopWidgetsWindow` on `WlrLayer.Bottom`), drawer content, widget frame, and previews.
- `dock/`: Bottom dockbar, dynamic app icon zooming, autohide trigger, and dock flare surface.
- `editor/`: Plain text editor and scratchpad note (`TempNoteOverlay`).
- `flare/`: SVG/Canvas dynamic morphing flare surfaces (`FlareSurface.qml`, `FlareGeometry.js`).
- `hakumenu/`: Application launcher, Drun, General menu, Theme picker, and attached flare host.
- `imageeditor/`: Non-destructive image workspace (`ImageEditorOverlay`, `AvatarEditorOverlay`, `WallpaperEditorOverlay`, `AvatarFileChooser`, annotation canvas, crop overlay, toolbar, inspector, pure ops/geometry).
- `lock/`: Lock session screen, PAM auth, unlock motion.
- `motion/`: Selection pill, reveal animations, shell and bar transition overlays.
- `notification/`: Toast popups, notification center history panel.
- `osd/`: Volume and brightness on-screen display.
- `settings/`: System and shell settings pages, configuration file editor, search, and conditional footer.
- `shortcut/`: Keybind / shortcut picker view (`ShortcutPickerView.qml`).
- `sidebar/`: Vertical utility rail, quick actions, clipboard picker.
- `taskmanager/`: Process table, Glass grid, system resource cards, mini dashboard, detached monitor overlays.
- `tensey/`: Shared mascot/character assets.
- `top/`: Top bar and left bar modules, clock, workspace indicators, system monitors, health/advisory pill, tray.
- `ui/`: Shared Hikai UI Kit primitives (`Button`, `Dropdown`, `Banner`, `SegmentedControl`, `TextField`, `SearchField`, `Card`, `Switch`, `Slider`, `Tooltip`, `ScrollBar`, `Badge`). See [`ui/README.md`](./ui/README.md).
- `wallpaper/`: Wallpaper browser, video player surface, quick overlay, workspace view.
- `windownav/`: Window overview, quick switcher, window cards, and pure geometry helpers.

## 4. Workarea Flare Policy: 2-Layer Decoupled Architecture

Any panel, popup, or overlay attached to the workarea that renders a Flare effect (hugging ear curves connecting to `RoundedScreen` or bar edges) **MUST** implement the decoupled 2-layer pattern:

### Why Decouple?
Under Wayland Layer Shell (`zwlr_layer_shell_v1`), the z-order hierarchy is:
`Background (0) < Bottom (1) < Top (2) < [Fullscreen Window] < Overlay (3)`.
* System chrome (`RoundedScreen`, `TopBar`, `LeftBar`, `Taskbar`, `DockBar`) resides on `WlrLayer.Top` (with `DockBar` reserving space on `WlrLayer.Bottom`).
* When any application enters **Fullscreen**, the compositor occludes all `Top` layer surfaces beneath the fullscreen window.
* If a popup renders Flare ears directly on `WlrLayer.Overlay`, those ears stick out into the fullscreen window without any connecting border ("flaring into thin air").

### The 2-Layer Contract
1. **Layer 1: Visual Flare Bed (`WlrLayer.Top`)**:
   - Contains ONLY the `FlareSurface` silhouette with hugging ears.
   - `mask: Region {}` (no input), `WlrKeyboardFocus.None`.
   - Persistent or attached panels keep the `PanelWindow` mapped (`visible: true; mask: Region {}`) so dynamically opening a panel does not re-map and raise `Top` over an active fullscreen window in compositors like Hyprland, while gating the inner `FlareSurface` on `!hasFullscreen` (queried via `ToplevelManager.toplevels`).
   - Transient overlays such as `NotificationPopupFlare` map their `Top` flare bed on demand via `LazyLoader` only while a non-fullscreen popup is active so idle costs zero GL surfaces.
   - In tiled mode: Visually blends with `RoundedScreen` and screen rails.
   - In fullscreen mode: Naturally covered beneath the fullscreen window and suppressed by `hasFullscreen`.
2. **Layer 2: Interactive Content Core (`WlrLayer.Overlay` / `ShellTransitionState.chromeOverlayLayer`)**:
   - Contains a standalone self-contained rounded body (`Rectangle { radius: Theme.hugRadius; color: Theme.surface }`) with **NO flare ears**.
   - Uses `ShellTransitionState.chromeOverlayLayer` where shell transitions must remain above active panels.
   - Contains all interactive content, `FlareHost` with `surfaceColor: "transparent"`, safe zones, pointer handlers, and keyboard focus.
   - In tiled mode: Sits directly over Layer 1, appearing as a single seamless flared panel.
   - In fullscreen mode: Floats cleanly over the fullscreen window as a clean rounded card without orphaned flare ears.

Reusable reference implementations: `base/FlarePanelWindow.qml`, `hakumenu/HakuMenuAttachedFlare.qml`, and bottom-attached `AgentPanel.qml`.
