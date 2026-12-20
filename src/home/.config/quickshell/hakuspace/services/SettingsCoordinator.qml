pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../config/SettingsCatalog.js" as Catalog

QtObject {
    id: root
    // All outputs share one persistence queue.
    property var pendingIds: ({})
    property var runtimePending: ({})
    property string runtimeError: ""
    property string runtimeWritingId: ""
    property var runtimeWritingValue: null
    property string initialDecoder: ""
    readonly property bool busy: SettingsStore.loading || ShellSettingsStore.loading || WallpaperSettingsStore.loading || AgentSettingsStore.loading || SystemAppearanceStore.loading || SettingsStore.saving || ShellSettingsStore.saving || WallpaperSettingsStore.saving || AgentSettingsStore.saving || SystemAppearanceStore.saving || AgentSettingsStore.repoBusy || runtimeWriter.running
    readonly property bool dirty: Object.keys(pendingIds).length > 0 || SettingsStore.dirty || ShellSettingsStore.dirty || WallpaperSettingsStore.dirty || AgentSettingsStore.dirty || Object.keys(runtimePending).length > 0
    readonly property string error: SettingsStore.error || ShellSettingsStore.error || WallpaperSettingsStore.error || AgentSettingsStore.error || SystemAppearanceStore.error || runtimeError
    readonly property bool restartRequired: initialDecoder.length > 0 && WallpaperSettingsStore.savedValues.playback.hardwareDecode !== initialDecoder
    readonly property bool closeBlocked: ConfigEditorStore.dirty || (!!error && dirty)
    readonly property string footerStatus: error ? "Could not save changes: " + error : restartRequired ? "Saved decoder change requires Hikai restart" : ""
    readonly property var actionLabels: error ? ["Retry", "Revert"] : restartRequired ? ["Restart Hikai"] : []
    readonly property bool footerDirty: dirty
    readonly property bool footerError: !!error
    property Timer debounce: Timer { interval: 400; onTriggered: root.flush() }
    property Connections wallpaperState: Connections {
        target: WallpaperSettingsStore
        function onReadyChanged() { if (WallpaperSettingsStore.ready && !root.initialDecoder) root.initialDecoder = WallpaperSettingsStore.savedValues.playback.hardwareDecode }
        function onSavedValuesChanged() { root.reconcile() }
        function onSavingChanged() { if (!WallpaperSettingsStore.saving && !WallpaperSettingsStore.error && Object.keys(root.pendingIds).length) root.debounce.restart() }
    }
    property Connections shellState: Connections { target: ShellSettingsStore; function onSavedValuesChanged() { root.reconcile() } function onCanApplyChanged() { if (ShellSettingsStore.canApply && !ShellSettingsStore.error && Object.keys(root.pendingIds).length) root.debounce.restart() } }
    property Connections agentState: Connections { target: AgentSettingsStore; function onSavedValuesChanged() { root.reconcile() } function onSavingChanged() { if (!AgentSettingsStore.saving && !AgentSettingsStore.error && Object.keys(root.pendingIds).length) root.debounce.restart() } }
    property Connections generalState: Connections { target: SettingsStore; function onSavedValuesChanged() { root.reconcile() } function onSavedFontValuesChanged() { root.reconcile() } function onSavingChanged() { if (!SettingsStore.saving && !SettingsStore.error && Object.keys(root.pendingIds).length) root.debounce.restart() } }
    Component.onCompleted: if (WallpaperSettingsStore.ready) initialDecoder = WallpaperSettingsStore.savedValues.playback.hardwareDecode

    // Resolve each descriptor to its existing store or runtime owner.
    function read(id, saved) {
        var d = Catalog.descriptor(id)
        if (!d) return undefined
        if (d.provider === "theme-accent") return Theme.accentSeed
        if (d.provider === "system-appearance") {
            if (!saved && Object.prototype.hasOwnProperty.call(runtimePending, id)) return runtimePending[id]
            return SystemAppearanceStore.readKey(d.key)
        }
        if (d.provider === "general") return (saved ? SettingsStore.savedValues : SettingsStore.values)[d.key]
        if (d.provider === "theme") return (saved ? SettingsStore.savedFontValues : SettingsStore.fontValues)[d.key]
        if (d.provider === "shell" || d.provider === "wallpaper" || d.provider === "agent") {
            var store = d.provider === "shell" ? ShellSettingsStore : d.provider === "wallpaper" ? WallpaperSettingsStore : AgentSettingsStore
            return (saved ? store.savedValues : store.values)[d.section][d.key]
        }
        if (!saved && Object.prototype.hasOwnProperty.call(runtimePending, id)) return runtimePending[id]
        return ({layout: AppState.taskbarManualState ? "taskbar" : ShellSettingsStore.statusEdge === "left" ? "leftbar" : "topbar", dockbar: AppState.dockbarManualState,
            cava: AppState.cavaLayerState, "cava-color": AppState.cavaColorMode, "cava-dynamic": AppState.cavaDynamicPosition,
            "cava-position": AppState.cavaPosition, "cava-height": AppState.cavaHeight,
            "idle-keep-awake": AppState.idleInhibited})[id]
    }
    // Compare presentation paths without changing their stored spelling.
    function changed(id) { var d = Catalog.descriptor(id); return d && !Catalog.equal(d, read(id), d.defaultValue, Quickshell.env("HOME")) }
    // Availability and dependency reasons stay visible beside disabled controls.
    function state(id) {
        var d = Catalog.descriptor(id)
        var result = Catalog.dependencyState(d, function(key) { return root.read(key) })
        if (d.provider === "general" && !SettingsStore.isKeyEditable(d.key)) { result.enabled = false; result.reason = SettingsStore.validationMessage(d.key) }
        if (d.provider === "general" && !SettingsStore.ready || d.provider === "theme" && !SettingsStore.fontsReady || d.provider === "shell" && !ShellSettingsStore.ready || d.provider === "wallpaper" && !WallpaperSettingsStore.ready || d.provider === "agent" && !AgentSettingsStore.ready || d.provider === "system-appearance" && !SystemAppearanceStore.ready) { result.enabled = false }
        if (d.provider === "system-appearance" && SystemAppearanceStore.ready && SystemAppearanceStore.ecosystemManaged(d.key)) {
            result.reason = "Synced by Ecosystem"
        }
        var shell = ShellTransitionState.chromeEnabled ? "hikai" : "classic"
        if (!d.availability.shell.includes(shell)) { result.enabled = false; result.reason = "Available in Hikai shell" }
        if (!d.availability.wm.includes(WM.backendName)) { result.enabled = false; result.reason = "Unsupported by the active compositor" }
        return result
    }
    // Validate UI values against the provider's own contract.
    function validValue(d, value) {
        if (d.control === "switch" && typeof value !== "boolean") return false
        if (["number", "duration", "integer"].includes(d.control) && (!Number.isInteger(value) || value < d.min || value > d.max || (value - d.min) % (d.step || 1))) return false
        if (d.provider === "system-appearance") {
            if (d.control === "choice") return typeof value === "string" && value.length > 0 && !/[\r\n\0\/]/.test(value)
            return true
        }
        if (d.options && !d.options.some(function(option) { return option.value === value })) return false
        if (d.control === "list" && (!Array.isArray(value) || value.some(function(v) { return typeof v !== "string" || !v.trim() || /[\r\n\0]/.test(v) }) || new Set(value).size !== value.length)) return false
        if (d.nonNegativeInteger) {
            if (!(value === null && d.allowUnset) && (typeof value !== "string" || !value || /[^0-9]/.test(value))) return false
        } else if (["path", "text"].includes(d.control) && (typeof value !== "string" || /[\r\n\0]/.test(value) || (d.control === "path" && !value && !d.allowEmpty))) return false
        if (d.provider === "general") {
            if (!SettingsStore.isKeyEditable(d.key)) return false
            var general = Object.assign({}, SettingsStore.values); general[d.key] = value
            return Object.keys(SettingsStore.validateAll(general)).length === 0
        }
        if (d.provider === "theme") { var font = Object.assign({}, SettingsStore.fontValues); font[d.key] = value; return SettingsStore.validateFonts(font) }
        if (["shell", "wallpaper", "agent"].includes(d.provider)) {
            var store = d.provider === "shell" ? ShellSettingsStore : d.provider === "wallpaper" ? WallpaperSettingsStore : AgentSettingsStore
            var draft = JSON.parse(JSON.stringify(store.values)); draft[d.section][d.key] = value
            return store.validate(draft)
        }
        return true
    }
    function set(id, value, deferred) {
        if (id === "layout" && busy) return false
        var d = Catalog.descriptor(id)
        if (!d || !validValue(d, value) || Catalog.equal(d, read(id), value, Quickshell.env("HOME"))) return false
        if (d.provider === "general" && !SettingsStore.ready || d.provider === "theme" && !SettingsStore.fontsReady || d.provider === "shell" && !ShellSettingsStore.ready || d.provider === "wallpaper" && !WallpaperSettingsStore.ready || d.provider === "agent" && !AgentSettingsStore.ready || d.provider === "system-appearance" && !SystemAppearanceStore.ready) return false
        if (id === "layout") runtimeError = ""
        if (d.provider === "system-appearance") {
            if (deferred) {
                var deferredPending = Object.assign({}, runtimePending)
                deferredPending[id] = value
                runtimePending = deferredPending
                debounce.restart()
            } else {
                var cleared = Object.assign({}, runtimePending)
                delete cleared[id]
                runtimePending = cleared
                SystemAppearanceStore.setValue(d.key, value)
            }
            return true
        }
        if (d.provider === "general") SettingsStore.setValue(d.key, value)
        else if (d.provider === "theme") SettingsStore.setFontValue(d.key, value)
        else if (d.provider === "shell") ShellSettingsStore.setValue(d.section, d.key, value)
        else if (d.provider === "wallpaper") WallpaperSettingsStore.setValue(d.section, d.key, value)
        else if (d.provider === "agent") AgentSettingsStore.setValue(d.section, d.key, value)
        else { var pending = Object.assign({}, runtimePending); pending[id] = value; runtimePending = pending }
        if (d.provider !== "runtime-state") { var pendingPreferences = Object.assign({}, pendingIds); pendingPreferences[id] = value; pendingIds = pendingPreferences }
        if (id === "layout") flushRuntime()
        else if (deferred) debounce.restart()
        else flush()
        return true
    }
    // Save patches only; each provider preserves unrelated disk preferences.
    function flush() {
        var selected = {general: [], shell: [], wallpaper: [], agent: []}
        for (var id in pendingIds) {
            var d = Catalog.descriptor(id), provider = d.provider === "theme" ? "general" : d.provider
            selected[provider].push(d.section ? d.section + "." + d.key : d.key)
        }
        if (selected.general.length && !SettingsStore.error) SettingsStore.apply(selected.general)
        if (selected.shell.length && !ShellSettingsStore.error) ShellSettingsStore.apply(selected.shell)
        if (selected.wallpaper.length && !WallpaperSettingsStore.error) WallpaperSettingsStore.apply(selected.wallpaper)
        if (selected.agent.length && !AgentSettingsStore.error) AgentSettingsStore.apply(selected.agent)
        flushRuntime()
    }
    // Layout entry points dispatch only runtime state, preserving unrelated Settings drafts.
    function flushRuntime() {
        var remaining = {}
        for (var rid in runtimePending) {
            var rd = Catalog.descriptor(rid)
            if (rd && rd.provider === "system-appearance") {
                SystemAppearanceStore.setValue(rd.key, runtimePending[rid])
            } else {
                remaining[rid] = runtimePending[rid]
            }
        }
        if (Object.keys(remaining).length !== Object.keys(runtimePending).length) runtimePending = remaining
        if (!runtimeWriter.running && !runtimeError && Object.keys(runtimePending).length) {
            runtimeWritingId = Object.prototype.hasOwnProperty.call(runtimePending, "layout") ? "layout" : Object.keys(runtimePending)[0]
            runtimeWritingValue = runtimePending[runtimeWritingId]
            runtimeWriter.command = runtimeCommand(runtimeWritingId, runtimeWritingValue)
            runtimeWriter.running = true
        }
    }
    // Confirm only the requested values; edits made during a write remain queued.
    function reconcile() {
        var pending = Object.assign({}, pendingIds)
        for (var id in pending) if (Catalog.equal(Catalog.descriptor(id), read(id, true), pending[id], Quickshell.env("HOME"))) delete pending[id]
        pendingIds = pending
    }
    // Use argument arrays and explicit targets, never a stale-state toggle.
    function runtimeCommand(id, value) {
        var script = id === "layout" ? "taskbar_manager.sh" : id === "dockbar" ? "dockbar_manager.sh" : id === "idle-keep-awake" ? "idle_inhibit.sh" : "cava_manager.sh"
        var args = id === "layout" ? ["--layout", value] : id === "dockbar" ? [value ? "--enable" : "--disable"]
            : id === "idle-keep-awake" ? ["--set", value ? "on" : "off"]
            : [({cava: "--enabled", "cava-color": "--color-mode", "cava-dynamic": "--dynamic", "cava-position": "--position", "cava-height": "--height"})[id], typeof value === "boolean" ? value ? "on" : "off" : String(value)]
        return ["bash", Env.binDir + "/" + script].concat(args)
    }
    // Update shared state immediately after success while FileViews catch up.
    function acceptRuntime(id, value) {
        if (id === "layout") {
            if (value !== "taskbar") ShellSettingsStore.queueReload()
            AppState.taskbarManualState = value === "taskbar"
        }
        else if (id === "dockbar") AppState.dockbarManualState = value
        else if (id === "cava") AppState.cavaLayerState = value
        else if (id === "cava-color") AppState.cavaColorMode = value
        else if (id === "cava-dynamic") AppState.cavaDynamicPosition = value
        else if (id === "cava-position") AppState.cavaPosition = value
        else if (id === "cava-height") AppState.cavaHeight = value
        else if (id === "idle-keep-awake") { AppState.idleInhibited = value; IdleService.refreshInhibit() }
    }
    function reset(id) { var d = Catalog.descriptor(id); if (d && d.resettable) set(id, d.defaultValue, false) }
    function canActivate(label) { return !busy && (label !== "Restart Hikai" || (!ConfigEditorStore.dirty && !dirty && !LockState.locked)) }
    function activateAction(label) {
        if (label === "Retry") { SettingsStore.error = ""; if (ShellSettingsStore.snapshotInvalid) ShellSettingsStore.reload(); else ShellSettingsStore.error = ShellSettingsStore.conflictMessage; WallpaperSettingsStore.error = ""; AgentSettingsStore.error = ""; SystemAppearanceStore.error = ""; SystemAppearanceStore.refresh(); runtimeError = ""; flush() }
        else if (label === "Revert") { SettingsStore.discard(); ShellSettingsStore.discard(); WallpaperSettingsStore.discard(); AgentSettingsStore.discard(); pendingIds = ({}); runtimePending = ({}); runtimeError = "" }
        else if (label === "Restart Hikai") Quickshell.reload(false)
    }
    // Sidebar dots report action state rather than differences from defaults.
    function categoryStatus(category) {
        if (category === "Advanced" && ConfigEditorStore.dirty) return true
        if (category === "Wallpaper" && restartRequired) return true
        if (category === "Agent" && (AgentSettingsStore.repoError || AgentSettingsStore.storageStatus.severity === "error")) return true
        return !!error && Catalog.descriptors.some(function(d) { return d.category === category && JSON.stringify(root.read(d.id)) !== JSON.stringify(root.read(d.id, true)) })
    }
    property Process runtimeWriter: Process {
        stderr: StdioCollector { id: runtimeErr }
        onExited: code => {
            var id = root.runtimeWritingId, value = root.runtimeWritingValue
            root.runtimeWritingId = ""
            if (code !== 0) {
                root.runtimeError = runtimeErr.text.trim() || "Runtime controller failed"
                if (id === "layout") {
                    var failed = Object.assign({}, root.runtimePending)
                    delete failed.layout
                    root.runtimePending = failed
                }
                return
            }
            root.acceptRuntime(id, value)
            var pending = Object.assign({}, root.runtimePending)
            if (pending[id] === value) delete pending[id]
            root.runtimePending = pending
            if (id === "layout") root.flushRuntime()
            else root.debounce.restart()
        }
    }
}
