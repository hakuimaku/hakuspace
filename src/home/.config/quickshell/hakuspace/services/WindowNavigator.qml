pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import "."
import "WindowNavigatorModel.js" as Model

QtObject {
    id: root
    // Availability follows compositor, lock and shell presentation ownership.
    readonly property bool supported: WM.backendName === "hyprland"
    readonly property bool available: supported && !LockState.locked
        && ShellTransitionState.chromeEnabled && !ShellTransitionState.active
    readonly property var windows: !supported ? [] : HyprlandWindowActions.shared
        ? Model.normalizeSnapshot(HyprlandWindowActions.windows, Hyprland.toplevels.values, DockApps.lookup)
        : Model.normalize(Hyprland.toplevels.values, DockApps.lookup)
    readonly property string focusedAddress: supported && Hyprland.activeToplevel ? Hyprland.activeToplevel.address : ""
    readonly property string focusedKey: {
        if (focusedAddress) {
            var live = windows.find(function(entry) { return entry.address === focusedAddress })
            if (live) return Model.key(live)
            return focusedAddress
        }
        var activeEntry = HyprlandWindowActions.shared
            ? windows.find(function(entry) { return entry.active }) : null
        return activeEntry ? (activeEntry.identity || "") : ""
    }
    property var mruAddresses: []
    // Session order remains independent from subsequent compositor focus changes.
    property bool active: false
    property string mode: "closed"
    property string screenName: ""
    property var sessionWindows: []
    property int selectedIndex: -1
    readonly property string selectedAddress: sessionWindows[selectedIndex] ? sessionWindows[selectedIndex].address : ""
    readonly property string selectedKey: sessionWindows[selectedIndex] ? Model.key(sessionWindows[selectedIndex]) : ""
    property string originAddress: ""
    property string originKey: ""
    property int previewGeneration: 0
    property string pendingAddress: ""
    property var pendingTarget: null
    property bool pendingMinimized: false
    property var suspendedFullscreenAddresses: ({})

    // A single Wayland event stream prevents fast Alt release from overtaking open.
    property Loader shortcuts: Loader {
        active: root.supported
        sourceComponent: Item {
            GlobalShortcut {
                appid: "hakuspace"; name: "window-navigator-next"
                description: "Select the next window"
                onPressed: root.step(1)
            }
            GlobalShortcut {
                appid: "hakuspace"; name: "window-navigator-previous"
                description: "Select the previous window"
                onPressed: root.step(-1)
            }
            GlobalShortcut {
                appid: "hakuspace"; name: "window-navigator-commit"
                description: "Confirm the window switcher"
                onPressed: root.commitSwitcher()
                onReleased: root.commitSwitcher()
            }
        }
    }

    onAvailableChanged: if (!available) cancel()
    onWindowsChanged: refresh()
    onFocusedKeyChanged: {
        mruAddresses = Model.mru(mruAddresses, windows, focusedKey)
        if (active && mode === "switcher" && focusedAddress && originAddress && focusedAddress !== originAddress) cancel()
    }
    onFocusedAddressChanged: {
        if (active || !focusedAddress) return
        var clean = String(focusedAddress).replace(/^0x/, "")
        if (!suspendedFullscreenAddresses[clean]) return
        var live = windows.find(function(entry) {
            return String(entry.address || "").replace(/^0x/, "") === clean
        })
        var updated = Object.assign({}, suspendedFullscreenAddresses)
        delete updated[clean]
        suspendedFullscreenAddresses = updated
        if (live && live.fullscreenClient === 2 && !live.fullscreen && /^[0-9a-f]+$/i.test(clean)) {
            if (Hyprland.usingLua) {
                Hyprland.dispatch('hl.dsp.window.fullscreen_state({window = "address:0x' + clean + '", internal = 2, client = 2})')
            } else {
                Hyprland.dispatch("fullscreenstate 2 2")
            }
        }
    }

    // Reflect source changes without injecting new windows into an Alt-Tab cycle.
    function refresh() {
        mruAddresses = Model.mru(mruAddresses, windows, focusedKey)
        var tracked = Object.keys(suspendedFullscreenAddresses)
        if (tracked.length) {
            var next = {}
            var changed = false
            for (var addr of tracked) {
                var live = windows.find(function(entry) {
                    return String(entry.address || "").replace(/^0x/, "") === addr
                })
                if (live && live.fullscreenClient === 2) next[addr] = true
                else changed = true
            }
            if (changed) suspendedFullscreenAddresses = next
        }
        if (!active) return
        var ordered = orderedWindows(mode === "overview")
        var updated = Model.reconcile(sessionWindows, ordered, mode === "overview", selectedKey, selectedIndex)
        sessionWindows = updated.windows
        selectedIndex = updated.index
        if (!sessionWindows.length) cancel()
    }

    // Rank normal and special workspaces around the focused output.
    function orderedWindows(overview) {
        var workspace = Hyprland.focusedWorkspace
        return Model.ordered(windows, mruAddresses, overview,
            workspace ? (HyprlandWindowActions.shared ? workspace.name : workspace.id) : 0, screenName)
    }

    // Assign one output, preferring the focused monitor over the active window.
    function ownerScreen() {
        var preferred = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
        var window = windows.find(function(entry) { return entry.address === focusedAddress })
        return Quickshell.screens.find(function(screen) { return screen.name === preferred })
            || Quickshell.screens.find(function(screen) { return window && screen.name === window.monitorName })
            || Quickshell.screens[0]
    }

    // Start closed sessions with confirmed focus at the MRU head.
    function open(requestedMode, delta) {
        if (!available || windows.length < (requestedMode === "switcher" ? 2 : 1)) return
        var screen = ownerScreen()
        if (!screen) return
        pendingAddress = ""
        pendingTarget = null
        screenName = screen.name
        originKey = focusedKey || mruAddresses[0] || ""
        var originEntry = windows.find(function(entry) { return Model.key(entry) === originKey })
        originAddress = originEntry ? (originEntry.address || "") : ""
        mruAddresses = Model.mru(mruAddresses, windows, originKey)
        sessionWindows = orderedWindows(requestedMode === "overview")
        selectedIndex = Math.max(0, sessionWindows.findIndex(function(entry) { return Model.key(entry) === originKey }))
        if (requestedMode === "switcher") selectedIndex = Model.cycle(selectedIndex, delta, sessionWindows.length)
        mode = requestedMode
        previewGeneration++
        UiState.activePanel = "windowNavigator"
        active = true
    }

    // Move selection only; compositor focus changes exclusively on commit.
    function step(delta) {
        if (!active) open("switcher", delta)
        else selectedIndex = Model.cycle(selectedIndex, delta, sessionWindows.length)
    }

    // Keep pointer and geometry navigation within the current live snapshot.
    function select(index) {
        if (active && index >= 0 && index < sessionWindows.length) selectedIndex = index
    }

    // Release logical input ownership before asking the compositor to focus.
    function commit() {
        if (!active) return
        var address = selectedAddress
        var entry = sessionWindows[selectedIndex]
        var target = entry && entry.stableId ? {epoch: entry.epoch, stableId: entry.stableId} : null
        var minimized = !!(entry && entry.minimized)
        var key = selectedKey
        if (key) mruAddresses = Model.mru(mruAddresses, windows, key)
        cancel()
        pendingAddress = address
        pendingTarget = target
        pendingMinimized = minimized
    }

    // Hyprland rejects activation until the compositor releases the exclusive layer.
    function activatePending() {
        if (!available || active || !pendingAddress) return
        var address = pendingAddress
        var target = pendingTarget
        var minimized = pendingMinimized
        pendingAddress = ""
        pendingTarget = null
        pendingMinimized = false
        if (target && minimized) {
            HyprlandWindowActions.dispatch("activate", target)
            return
        }
        if (/^(0x)?[0-9a-f]+$/i.test(address)) {
            var cleanAddr = address.replace(/^0x/, "")
            var targetEntry = windows.find(function(window) {
                return String(window.address || "").replace(/^0x/, "") === cleanAddr
            })
            var suspended = Object.assign({}, suspendedFullscreenAddresses)
            var suspendedChanged = false
            if (targetEntry) {
                for (var other of windows) {
                    var fsAddr = String(other.address || "").replace(/^0x/, "")
                    if (other.fullscreen === true && fsAddr !== cleanAddr
                        && String(other.workspaceId) === String(targetEntry.workspaceId)
                        && /^[0-9a-f]+$/i.test(fsAddr)) {
                        if (Hyprland.usingLua) {
                            Hyprland.dispatch('hl.dsp.window.fullscreen_state({window = "address:0x' + fsAddr + '", internal = 0, client = 2})')
                        } else {
                            Hyprland.dispatch("focuswindow address:0x" + fsAddr)
                            Hyprland.dispatch("fullscreenstate 0 2")
                        }
                        suspended[fsAddr] = true
                        suspendedChanged = true
                    }
                }
            }
            var selector = "address:0x" + cleanAddr
            Hyprland.dispatch(Hyprland.usingLua ? 'hl.dsp.focus({window = "' + selector + '"})' : "focuswindow " + selector)
            Hyprland.dispatch(Hyprland.usingLua ? "hl.dsp.window.bring_to_top()" : "bringactivetotop")
            var shouldRestore = (targetEntry && targetEntry.fullscreenClient === 2 && !targetEntry.fullscreen)
                || !!suspended[cleanAddr]
            if (shouldRestore) {
                if (suspended[cleanAddr]) {
                    delete suspended[cleanAddr]
                    suspendedChanged = true
                }
                if (Hyprland.usingLua) {
                    Hyprland.dispatch('hl.dsp.window.fullscreen_state({window = "' + selector + '", internal = 2, client = 2})')
                } else {
                    Hyprland.dispatch("fullscreenstate 2 2")
                }
            }
            if (suspendedChanged) suspendedFullscreenAddresses = suspended
            return
        }
        if (!HyprlandWindowActions.nativeAllowed) return
        var entry = windows.find(function(window) { return window.address === address })
        if (entry && entry.waylandToplevel) {
            entry.waylandToplevel.minimized = false
            entry.waylandToplevel.activate()
        }
    }

    // Modifier release must never confirm an overview selection.
    function commitSwitcher() { if (active && mode === "switcher") commit() }

    // Retain the last visual snapshot only until the host finishes its close morph.
    function cancel() {
        active = false
        pendingAddress = ""
        pendingTarget = null
        pendingMinimized = false
        mode = "closed"
        if (UiState.activePanel === "windowNavigator") UiState.activePanel = ""
    }

    // Drop capture handles after the owning host completes its visual teardown.
    function finishClose(outputName) {
        if (active || screenName !== outputName) return
        sessionWindows = []
        selectedIndex = -1
        originAddress = ""
        originKey = ""
        screenName = ""
    }

    // Reopening reverses the host animation through the same logical owner.
    function overviewToggle() {
        if (active && mode === "overview") cancel()
        else open("overview", 0)
    }

    // Expose compact state without leaking window titles into IPC logs.
    function status() {
        return JSON.stringify({supported: supported, active: active, mode: mode, screenName: screenName,
            windowCount: active ? sessionWindows.length : windows.length,
            selectedIndex: active ? selectedIndex : -1, selectedAddress: active ? selectedAddress : "",
            originAddress: active ? originAddress : ""})
    }

    // Panel handoff and output removal terminate a session immediately.
    property Connections panelChanges: Connections {
        target: UiState
        function onActivePanelChanged() {
            if (root.active && UiState.activePanel !== "windowNavigator"
                || root.pendingAddress && UiState.activePanel && UiState.activePanel !== "windowNavigator") root.cancel()
        }
    }
    property Connections outputChanges: Connections {
        target: Quickshell
        function onScreensChanged() {
            if (root.screenName && !Quickshell.screens.some(function(screen) { return screen.name === root.screenName })) {
                root.cancel()
                root.finishClose(root.screenName)
            }
        }
    }
    // Refresh IPC metadata on window events; new workspace objects can arrive later.
    function refreshSource() {
        if (!supported) return
        Hyprland.refreshWorkspaces()
        Hyprland.refreshToplevels()
    }
    property Connections compositorChanges: Connections {
        target: root.supported ? Hyprland : null
        function onRawEvent(event) {
            if (/^(activewindow|activewindowv2|openwindow|closewindow|movewindow|windowtitle|urgent|workspace|createworkspace|destroyworkspace|activespecial)/.test(event.name))
                Qt.callLater(root.refreshSource)
        }
    }
    Component.onCompleted: { refreshSource(); refresh() }
}
