pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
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
    function syncDockIcons() {
        var icons = (renderedApps || []).map(function(app) { return app ? app.icon : "" })
        IconResolver.setBucket("dock", icons)
    }
    Component.onCompleted: syncDockIcons()
    onRenderedAppsChanged: syncDockIcons()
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

    function trayIconSource(icon) {
        return IconResolver.trayIconSource(icon)
    }

    function iconSource(icon) {
        return IconResolver.iconSource(icon)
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
    readonly property var iconSources: IconResolver.iconSources
    readonly property bool iconSourcesReady: IconResolver.iconSourcesReady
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
