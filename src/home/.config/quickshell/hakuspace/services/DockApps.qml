pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.SystemTray
import Quickshell.Wayland
import "."
import "DockAppModel.js" as Model

QtObject {
    id: root
    // Binding evaluation observes membership, app identity and per-window focus changes.
    readonly property var normalizedWindows: HyprlandWindowActions.shared
        ? enrichHyprlandWindows(HyprlandWindowActions.windows, WM.backendName === "hyprland" ? Hyprland.toplevels.values : [])
        : ToplevelManager.toplevels.values
    readonly property var runningGroups: Model.group(normalizedWindows, lookup)
    readonly property var renderedApps: Model.merge(TaskbarPins.pins, runningGroups, lookup)
    readonly property var entries: DesktopEntries.applications.values
    // Layer-shell clicks can clear activation before the click handler executes.
    property var focusedWindows: ({})
    onRunningGroupsChanged: {
        var focused = {}
        for (var app of runningGroups) {
            var active = app.windows.find(function(window) { return window.activated })
            var previous = focusedWindows[app.key]
            focused[app.key] = active ? identity(active)
                : (app.windows.some(function(window) { return identity(window) === previous }) ? previous : null)
        }
        focusedWindows = focused
    }

    function identity(window) { return window ? (window.identity || window) : null }

    function enrichHyprlandWindows(rows, nativeToplevels) {
        return rows.map(function(row) {
            var addr = String(row.address || "").replace(/^0x/, "")
            var match = nativeToplevels.find(function(win) {
                return win.lastIpcObject && win.lastIpcObject.stableId === row.stableId && win.address === addr
            })
            var wayland = match && !row.minimized ? match.wayland : null
            return Object.assign({}, row, {
                waylandToplevel: wayland,
                workspaceName: String(row.workspace || ""),
                monitorName: String(row.monitor || "")
            })
        })
    }

    function captureSource(window) {
        if (!window) return null
        return window.stableId ? (window.waylandToplevel || null) : window
    }

    function activeWindow() {
        for (var group of runningGroups) {
            var found = group.windows.find(function(window) { return !!window.activated })
            if (found) return found
        }
        return null
    }

    function canMinimize(window) {
        return !!window && WM.backendName !== "niri" && (!window.stableId || !!window.minimizable)
    }

    function canMaximize(window) {
        return !!window && !window.stableId
    }

    function activateWindow(window) {
        if (!window) return
        if (window.stableId) HyprlandWindowActions.dispatch("activate", window)
        else if (HyprlandWindowActions.nativeAllowed) {
            window.minimized = false
            window.activate()
        }
    }

    function minimizeWindow(window) {
        if (!canMinimize(window)) return
        if (window.stableId) HyprlandWindowActions.dispatch("minimize", window)
        else if (HyprlandWindowActions.nativeAllowed) window.minimized = true
    }

    function restoreWindow(window) {
        if (!window) return
        if (window.stableId) HyprlandWindowActions.dispatch("restore", window)
        else if (HyprlandWindowActions.nativeAllowed) window.minimized = false
    }

    function toggleMinimizeWindow(window) {
        if (!window) return
        if (window.minimized) restoreWindow(window)
        else minimizeWindow(window)
    }

    function maximizeWindow(window, maximized) {
        if (!canMaximize(window) || !HyprlandWindowActions.nativeAllowed) return
        window.maximized = !!maximized
    }

    function closeWindow(window) {
        if (!window) return
        if (window.stableId) HyprlandWindowActions.dispatch("close", window)
        else if (typeof window.close === "function") window.close()
    }

    function launchNewInstance(app) {
        if (!app) return
        if (app.entry) app.entry.execute()
        else if (app.command) Quickshell.execDetached(["sh", "-c", app.command])
    }

    function cycleWindow(app, delta) {
        if (!app || !app.windows || !app.windows.length) return
        var window = Model.stepWindow(app.windows, focusedWindows[app.key], delta, identity)
        if (!window) return
        focusedWindows[app.key] = identity(window)
        activateWindow(window)
    }

    // Keep resolver policy separate from compositor workspace backends.
    function lookup(id, title) {
        if (!id && !title) return null
        return Model.resolve(id, entries,
            function(candidate) { return DesktopEntries.byId(candidate) },
            function(candidate) { return DesktopEntries.heuristicLookup(candidate) },
            title)
    }

    function themeIconName(icon) {
        var raw = String(icon || "")
        if (!raw || raw.startsWith("file://") || raw.startsWith("/")) return ""
        if (raw.startsWith("image://icon/")) {
            var rest = raw.slice("image://icon/".length)
            if (!rest || rest.indexOf("?path=") >= 0 || rest.indexOf("&path=") >= 0) return ""
            var query = rest.indexOf("?")
            return query >= 0 ? rest.slice(0, query) : rest
        }
        if (raw.startsWith("image://")) return ""
        return raw
    }

    function ensureTrayIcon(name) {
        if (!name || trackedTrayIcons.indexOf(name) >= 0) return
        var next = trackedTrayIcons.slice(-63)
        next.push(name)
        trackedTrayIcons = next
    }

    function trayIconSource(icon) {
        var raw = String(icon || "")
        if (!raw) return ""
        var themeName = themeIconName(raw)
        if (themeName) {
            if (trackedTrayIcons.indexOf(themeName) < 0) Qt.callLater(root.ensureTrayIcon, themeName)
            if (iconSourcesReady && iconSources[themeName]) return iconSources[themeName]
        }
        if (raw.startsWith("file://") || raw.startsWith("image://")) return raw
        if (raw.startsWith("/")) return "file://" + raw
        return "image://icon/" + raw
    }

    function iconSource(icon) {
        var name = String(icon || "")
        if (iconSourcesReady) {
            if (name && iconSources[name]) return iconSources[name]
            if (name.startsWith("/")) return "file://" + name
            if (name) {
                var resolved = Quickshell.iconPath(name, true)
                if (resolved) return resolved
            }
            return iconSources["application-x-executable"] || Quickshell.iconPath("application-x-executable")
        }
        if (!name) return Quickshell.iconPath("application-x-executable")
        return name.startsWith("/") ? "file://" + name : Quickshell.iconPath(name, "application-x-executable")
    }
    // A user click supplies the seat context required by Toplevel.activate().
    function activate(app) {
        if (app.windows.length === 1) {
            if (!app.windows[0].activated) {
                focusedWindows[app.key] = identity(app.windows[0])
                activateWindow(app.windows[0])
            }
            return
        }
        var window = Model.nextWindow(app.windows, focusedWindows[app.key], identity)
        if (window) {
            focusedWindows[app.key] = identity(window)
            activateWindow(window)
        }
        else launchNewInstance(app)
    }
    // One event-driven icon stream avoids stale Qt theme pixmaps on every output.
    property var iconSources: ({})
    property bool iconSourcesReady: false
    // Retain seen tray icon names (e.g. IME toggles) so rapid switches never fall back to missing Qt theme icons.
    property var trackedTrayIcons: ["input-keyboard-symbolic", "input-keyboard"]
    readonly property var trayIcons: {
        var items = SystemTray.items && SystemTray.items.values ? SystemTray.items.values : []
        var names = trackedTrayIcons.slice()
        for (var i = 0; i < items.length; ++i) {
            var name = themeIconName(items[i] ? items[i].icon : "")
            if (name && names.indexOf(name) < 0) names.push(name)
        }
        return names
    }
    readonly property string iconRequest: JSON.stringify({
        icons: (renderedApps || []).map(function(app) { return app.icon })
            .concat(trayIcons)
            .concat(["drive-removable-media", "user-trash", "application-x-executable"]),
        size: ShellSettingsStore.dockIconSize
    })
    onIconRequestChanged: if (iconWatcher.running) iconWatcher.write(iconRequest + "\n")
    property Process iconWatcher: Process {
        running: ChromeLayout.taskbarActive || ChromeLayout.dockbarActive || UiState.activePanel === "windowNavigator" || root.trayIcons.length > 0
        stdinEnabled: true
        command: ["python3", "-u", Env.binDir + "/dock_icon_watch.py"]
        onStarted: write(root.iconRequest + "\n")
        stdout: SplitParser {
            onRead: data => {
                try { root.iconSources = JSON.parse(data); root.iconSourcesReady = true }
                catch (error) { console.warn("Could not update Dock icons") }
            }
        }
    }
    readonly property bool terminationBusy: terminator.running
    property string terminationKey: ""
    signal terminationFinished(string key, var result)

    // Use native Labwc close requests or pass app IDs as arguments to the PID controller.
    function terminate(app, confirmedRoots) {
        if (terminationBusy || !app.runningCount) return false
        // Labwc exposes window close requests without app PID or RAM metadata.
        if (WM.labwcSession) {
            var windows = app.windows.slice()
            if (windows.length !== confirmedRoots.length || windows.some(function(window, index) { return window !== confirmedRoots[index] })) {
                terminationFinished(app.key, {status: "confirmation", roots: windows,
                    message: "RAM usage is unavailable on Labwc.\nMiddle-click again to request closing these windows. Esc to cancel."})
            } else {
                for (var window of windows) window.close()
                terminationFinished(app.key, {status: "terminated"})
            }
            return true
        }
        var ids = app.windows.map(function(window) { return window.appId }).filter(function(id) { return !!id })
        if (!ids.length) return false
        terminationKey = app.key
        terminator.command = ["python3", Env.binDir + "/dock_app_ctl.py",
            "terminate", JSON.stringify(ids), JSON.stringify(confirmedRoots)]
        terminator.running = true
        return true
    }
    property Process terminator: Process {
        stdout: StdioCollector { id: terminationOutput }
        stderr: StdioCollector { id: terminationError }
        onExited: (code, status) => {
            var result
            try {
                result = JSON.parse(terminationOutput.text)
                if (["confirmation", "terminated", "error"].indexOf(result.status) < 0)
                    throw new Error("Invalid termination response")
            } catch (error) {
                result = {status: "error", message: terminationError.text.trim() || "Could not close this app."}
            }
            root.terminationFinished(root.terminationKey, result)
        }
    }
}
