pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "."
import "../config/Defaults.js" as Defaults

QtObject {
    id: root
    // Track backend operations and user-facing feedback independently of General settings.
    property bool ready: false
    property bool loading: false
    property bool saving: false
    // A legacy document can be explicitly applied without editing a preference.
    property bool migrationPending: false
    property string error: ""
    property string statusMessage: ""
    // Shell consumers bind to the draft; autosave confirms the disk snapshot.
    property var values: defaults()
    property var savedValues: defaults()
    // Retain edits made while the submitted snapshot is being saved.
    property var writingSnapshot: defaults()
    property var acceptedObservation: null
    property var conflicts: ({})
    property bool reloadQueued: false
    property bool snapshotInvalid: false
    property string writeFailure: ""
    property string mutationTarget: ""
    readonly property bool dirty: JSON.stringify(values) !== JSON.stringify(savedValues)
    readonly property bool valid: validate(values)
    readonly property string conflictMessage: Object.keys(conflicts).length
        ? "Preferences changed on disk while you were editing: " + Object.keys(conflicts).join(", ") + ". Review or discard your draft before applying."
        : ""
    readonly property bool canApply: ready && valid && !loading && !saving && !reloadQueued && !snapshotInvalid && !conflictMessage && !mutationTarget
    // Status edge remains independent from the legacy Taskbar request.
    readonly property string statusEdge: values.chrome.statusEdge
    readonly property string barVisibilityMode: (values.chrome && values.chrome.barVisibilityMode === "autohide") ? "autohide" : "always"
    readonly property string notificationPopupPosition: values.chrome.notificationPopupPosition
    readonly property string actionLayerAnimation: (values.chrome && values.chrome.actionLayerAnimation) ? values.chrome.actionLayerAnimation : "scale"
    readonly property string hakuMenuHoverScale: (values.chrome && values.chrome.hakuMenuHoverScale) ? values.chrome.hakuMenuHoverScale : "1.05"
    readonly property real hakuMenuHoverScaleDelta: hakuMenuHoverScale === "1.00" ? 0 : hakuMenuHoverScale === "1.10" ? 0.1 : 0.05
    readonly property string hakuMenuTabStyle: (values.chrome && values.chrome.hakuMenuTabStyle === "pill") ? "pill" : "underline"
    readonly property string hakuMenuAnimation: (values.chrome && (values.chrome.hakuMenuAnimation === "slide" || values.chrome.hakuMenuAnimation === "reveal")) ? values.chrome.hakuMenuAnimation : "expand"
    readonly property string navigationOpenTrigger: (values.chrome && values.chrome.navigationOpenTrigger === "click") ? "click" : "hover"
    readonly property string hakuMenuOpenTrigger: (values.chrome && values.chrome.hakuMenuOpenTrigger === "click") ? "click" : "hover"
    readonly property string agentOpenTrigger: values.chrome?.agentOpenTrigger === "hover" ? "hover" : "click"
    readonly property int baseRadius: values.appearance.baseRadius
    // Hikai mode previews with the appearance draft.
    readonly property string colorMode: values.appearance.colorMode
    readonly property string surfaceTone: values.appearance.surfaceTone
    readonly property bool workareaEdgeEmphasis: values.appearance.workareaEdgeEmphasis !== false
    readonly property bool workareaEdgeBorder: values.appearance.workareaEdgeBorder !== false
    readonly property string workareaEdgeBorderColor: values.appearance.workareaEdgeBorderColor === "accent" ? "accent" : "default"
    readonly property bool workareaEdgeShadow: values.appearance.workareaEdgeShadow !== false
    readonly property bool visualEcosystem: values.appearance.visualEcosystem !== false
    readonly property bool visualEcosystemGtk: values.appearance.visualEcosystemGtk !== false
    readonly property bool visualEcosystemIcons: values.appearance.visualEcosystemIcons !== false
    readonly property bool visualEcosystemCursor: values.appearance.visualEcosystemCursor !== false
    readonly property bool hyprbarFollowColorMode: values.appearance.hyprbarFollowColorMode !== false
    readonly property string hyprbarColorMode: values.appearance.hyprbarColorMode === "light" ? "light" : "dark"
    readonly property bool roundedScreenEnabled: values.roundedScreen.enabled !== false
    readonly property int roundedScreenRadius: values.roundedScreen.radius
    readonly property int roundedScreenBorderThickness: values.roundedScreen.borderThickness
    readonly property bool showWorkspaces: values.topbar.workspaces
    readonly property bool showWindowTitle: values.topbar.windowTitle
    readonly property bool showCenter: values.topbar.center
    readonly property bool showCava: values.topbar.cava
    readonly property string cavaStyle: (values.topbar && values.topbar.cavaStyle) ? values.topbar.cavaStyle : "box"
    readonly property bool showTray: values.topbar.tray
    readonly property bool showQuickControls: values.topbar.quickControls
    readonly property bool showDrawerOptions: values.topbar.drawerOptions
    readonly property bool clock24h: values.topbar.clock24h !== false
    readonly property bool clockSeconds: values.topbar.clockSeconds === true
    readonly property string weekStart: values.topbar.weekStart === "sunday" ? "sunday" : "monday"
    readonly property int notificationTimeoutSeconds: values.chrome.notificationTimeoutSeconds || 5
    readonly property bool showClock: values.topbar.clock
    readonly property bool showNotifications: values.topbar.notifications
    readonly property bool centerPromptEnabled: values.topbar.centerPromptEnabled !== false
    readonly property int centerPromptInterval: Number(values.topbar.centerPromptInterval) || 300
    readonly property int centerPromptDuration: Number(values.topbar.centerPromptDuration) || defaults().topbar.centerPromptDuration
    readonly property var centerPromptList: Array.isArray(values.topbar.centerPromptList) ? values.topbar.centerPromptList : []
    // Compact Dockbar behavior remains independent from Taskbar topology.
    readonly property string dockVisibilityMode: values.dock.visibilityMode
    readonly property bool dockExclusiveSpace: values.dock.exclusiveSpace
    readonly property int dockIconSize: values.dock.iconSize
    readonly property int dockHoverLift: values.dock.hoverLift
    readonly property int dockHoverScale: values.dock.hoverScale
    readonly property bool dockShowTrash: values.dock.showTrash
    readonly property bool dockShowDevices: values.dock.showDevices
    // Idle consumes only saved policy; editing a timeout cannot suspend during preview.
    readonly property bool idleEnabled: savedValues.idle.enabled
    readonly property bool soundEnabled: !!(values.sound && values.sound.enabled)
    readonly property int soundVolume: (values.sound && Number.isInteger(values.sound.volume)) ? values.sound.volume : 70
    readonly property bool soundSystem: !!(values.sound && values.sound.system)
    readonly property bool soundPanels: !!(values.sound && values.sound.panels)
    readonly property bool soundControls: !!(values.sound && values.sound.controls)
    readonly property bool soundHover: !!(values.sound && values.sound.hover)

    // Produce independent snapshots so Discard never shares mutable nested objects.
    function defaults() {
        return Defaults.shellDefaults()
    }
    // Mirror the backend contract before applying or accepting a response.
    function validate(draft) {
        var schema = defaults()
        if (!draft || draft.version !== Defaults.shellSchemaVersion || Object.keys(draft).length !== 8) return false
        for (var section of ["appearance", "roundedScreen", "topbar", "dock", "idle", "chrome", "sound"]) {
            if (!draft[section] || Object.keys(draft[section]).length !== Object.keys(schema[section]).length) return false
            for (var key in schema[section]) {
                var value = draft[section][key]
                if (section === "idle") {
                    if (typeof schema.idle[key] === "boolean") { if (typeof value !== "boolean") return false }
                    else if (!Number.isInteger(value) || value < (key === "dimPercent" ? 1 : 10) || value > (key === "dimPercent" ? 100 : 86400) || (key.endsWith("Timeout") && value % 10 !== 0)) return false
                }
                if (section === "chrome" && key === "notificationTimeoutSeconds") {
                    if (!Number.isInteger(value) || value < 2 || value > 30) return false
                }
                if (section === "chrome" && key !== "notificationTimeoutSeconds") {
                    var chromeAllowed = key === "statusEdge" ? ["top", "left"]
                        : key === "barVisibilityMode" ? ["always", "autohide"]
                        : key === "notificationPopupPosition" ? ["center", "anchor"]
                        : key === "hakuMenuHoverScale" ? ["1.00", "1.05", "1.10"]
                        : key === "hakuMenuTabStyle" ? ["underline", "pill"]
                        : key === "hakuMenuAnimation" ? ["expand", "slide", "reveal"]
                        : (key === "navigationOpenTrigger" || key === "hakuMenuOpenTrigger" || key === "agentOpenTrigger") ? ["hover", "click"]
                        : ["scale", "fade", "unfold", "blur", "slide"]
                    if (chromeAllowed.indexOf(value) < 0) return false
                }
                if (section === "topbar") {
                    if (key === "weekStart") { if (["monday", "sunday"].indexOf(value) < 0) return false }
                    else if (key === "cavaStyle") { if (["box", "pill", "fluid"].indexOf(value) < 0) return false }
                    else if (key === "centerPromptInterval") { if (!Number.isInteger(value) || value < 10 || value > 86400) return false }
                    else if (key === "centerPromptDuration") { if (!Number.isInteger(value) || value < 3 || value > 120) return false }
                    else if (key === "centerPromptList") { if (!Array.isArray(value) || value.some(function(v) { return typeof v !== "string" || !v.trim() || /[\r\n\0]/.test(v) }) || new Set(value).size !== value.length) return false }
                    else if (typeof value !== "boolean") return false
                }
                if (key === "visibilityMode" && ["autohide", "always"].indexOf(value) < 0) return false
                if (["exclusiveSpace", "showTrash", "showDevices"].indexOf(key) >= 0 && typeof value !== "boolean") return false
                if (key === "iconSize" && (!Number.isInteger(value) || value < 24 || value > 72 || value % 4 !== 0)) return false
                if (key === "hoverLift" && (!Number.isInteger(value) || value < 0 || value > 48)) return false
                if (key === "hoverScale" && (!Number.isInteger(value) || value < 0 || value > 100)) return false
                if (section === "roundedScreen") {
                    if (key === "enabled") { if (typeof value !== "boolean") return false }
                    else if (!Number.isInteger(value) || value < 0 || value > (key === "radius" ? 24 : 6)) return false
                }
                if (key === "baseRadius" && (!Number.isInteger(value) || value < 0 || value > 24)) return false
                if (key === "colorMode" && ["dark", "light"].indexOf(value) < 0) return false
                if (key === "surfaceTone" && ["ink", "dark", "soft", "slate"].indexOf(value) < 0) return false
                if (["workareaEdgeEmphasis", "workareaEdgeBorder", "workareaEdgeShadow"].indexOf(key) >= 0 && typeof value !== "boolean") return false
                if (key === "workareaEdgeBorderColor" && ["default", "accent"].indexOf(value) < 0) return false
                if (["visualEcosystem", "visualEcosystemGtk", "visualEcosystemIcons", "visualEcosystemCursor", "hyprbarFollowColorMode"].indexOf(key) >= 0 && typeof value !== "boolean") return false
                if (key === "hyprbarColorMode" && ["dark", "light"].indexOf(value) < 0) return false
                if (section === "sound") {
                    if (key === "volume") { if (!Number.isInteger(value) || value < 0 || value > 100) return false }
                    else if (typeof value !== "boolean") return false
                }
            }
        }
        return true
    }
    function command(action) {
        return [Env.binDir + "/hikai_settings_ctl.py", action]
    }
    // Update a validated draft atomically so Theme and every output react together.
    function setValue(section, key, value) {
        if (!ready) return
        const path = section + "." + key
        if (mutationTarget && (path === mutationTarget
                || (mutationTarget.startsWith("sound.") ? path === "sound.enabled"
                    : ChromeSettingsState.keys.includes(mutationTarget) ? ChromeSettingsState.inputs.includes(path)
                    : ChromeSettingsState.visualKeys.includes(mutationTarget) ? ChromeSettingsState.visualDependencies(mutationTarget).includes(path)
                    : GeometrySettingsState.dependencies(mutationTarget).includes(path)))) return
        var draft = JSON.parse(JSON.stringify(values))
        if (!draft[section] || !Object.prototype.hasOwnProperty.call(draft[section], key)) return
        draft[section][key] = value
        if (!validate(draft)) { error = section === "idle" ? "Use increasing timeouts for enabled stages: dim, lock, display off, suspend (10–86400 seconds)." : "Invalid shell preference"; return }
        values = draft
        reviewConflicts()
        statusMessage = ""
    }
    // Restore the confirmed snapshot immediately without writing to disk.
    function discard() {
        if (saving || loading || mutationTarget) return
        values = JSON.parse(JSON.stringify(savedValues))
        conflicts = ({})
        writeFailure = ""
        if (!snapshotInvalid) error = ""
        statusMessage = ""
    }
    // Reset is a preview; users still choose Apply or Discard.
    function reset() {
        if (!ready || saving || loading || mutationTarget) return
        values = defaults()
        reviewConflicts()
        statusMessage = ""
    }
    function queueReload() {
        reloadQueued = true
        if (!loading && !saving && !mutationTarget) reloadTimer.restart()
    }
    function reload() {
        if (loading || saving || mutationTarget) { reloadQueued = true; return }
        reloadTimer.stop()
        reloadQueued = false
        loading = true
        readProc.command = command("read")
        readProc.running = true
    }
    function mutationEligible(key, revision, qualified, geometry, chrome, visual) {
        const sound = ["sound.volume", "sound.controls", "sound.hover"].includes(key)
            || (qualified === true && ["sound.system", "sound.panels"].includes(key))
        const geometryTarget = qualified === true && geometry === true
            && ["appearance.baseRadius", "roundedScreen.radius"].includes(key)
        const chromeTarget = qualified === true && chrome === true && ChromeSettingsState.keys.includes(key)
        const visualTarget = qualified === true && visual === true && ChromeSettingsState.visualKeys.includes(key)
        if (!(sound || geometryTarget || chromeTarget || visualTarget) || !ready || !valid || loading || saving || reloadQueued
                || snapshotInvalid || conflictMessage || !acceptedObservation || !acceptedObservation.canonical
                || acceptedObservation.source !== "persisted" || acceptedObservation.revision !== revision)
            return false
        const parts = key.split(".")
        return sameValue(values[parts[0]][parts[1]], savedValues[parts[0]][parts[1]])
            && (sound ? values.sound.enabled && savedValues.sound.enabled : chromeTarget ? ChromeSettingsState.dependenciesClean() && !!ChromeSettingsState.layoutIdentity(key)
                : visualTarget ? ChromeSettingsState.visualDependenciesClean(key) && !!ChromeSettingsState.visualIdentity(key)
                : GeometrySettingsState.guardsClean(key))
    }
    function guardMutation(key, revision, qualified, geometry, chrome, visual) {
        if (mutationTarget || !mutationEligible(key, revision, qualified, geometry, chrome, visual)) return false
        mutationTarget = key
        return true
    }
    function releaseMutation(key) {
        if (mutationTarget !== key) return
        mutationTarget = ""
        queueReload()
    }
    function sameValue(a, b) {
        return a === b || JSON.stringify(a) === JSON.stringify(b)
    }
    function reviewConflicts() {
        var pending = Object.assign({}, conflicts)
        for (var field in pending) {
            var parts = field.split(".")
            if (sameValue(values[parts[0]][parts[1]], savedValues[parts[0]][parts[1]])) delete pending[field]
        }
        conflicts = pending
        writeFailure = ""
        if (!snapshotInvalid) error = conflictMessage
    }
    function writeSettings(patch) {
        var env = {"HAKUSPACE_HIKAI_SETTINGS_JSON": JSON.stringify(patch)}
        if (acceptedObservation) env.HAKUSPACE_HIKAI_UI_BASE = acceptedObservation.revision || "missing"
        saving = true
        writeFailure = ""
        error = ""
        writeProc.command = command("write")
        writeProc.environment = env
        writeProc.running = true
    }
    // Send changed fields so unrelated valid disk preferences survive Apply.
    function apply(keys) {
        if (!canApply || (!dirty && !migrationPending && !(keys && keys.length))) return
        var patch = {}
        for (var section of ["appearance", "roundedScreen", "topbar", "dock", "idle", "chrome", "sound"]) {
            for (var key in values[section]) {
                if (keys ? !keys.includes(section + "." + key) : sameValue(values[section][key], savedValues[section][key])) continue
                if (!patch[section]) patch[section] = {}
                patch[section][key] = values[section][key]
            }
        }
        writingSnapshot = JSON.parse(JSON.stringify(savedValues))
        for (var submittedSection in patch) Object.assign(writingSnapshot[submittedSection], patch[submittedSection])
        writeSettings(patch)
    }
    // Save a quick mode change without applying unrelated Settings drafts.
    function applyColorMode(mode) {
        if (!canApply || ["dark", "light"].indexOf(mode) < 0) return
        writingSnapshot = JSON.parse(JSON.stringify(savedValues))
        writingSnapshot.appearance.colorMode = values.appearance.colorMode
        writeSettings({appearance: {colorMode: mode}})
    }
    // Only incoming changes that overlap a differing draft create a conflict.
    function accept(text, base, external) {
        var data = JSON.parse(text)
        if (!data.ok || !validate(data.values)) throw new Error("Invalid shell settings response")
        var evidence = data.observation || null
        if (evidence && (typeof evidence.canonical !== "boolean" ||
                !["persisted", "migrated_in_memory", "default_derived"].includes(evidence.source) ||
                (evidence.source === "default_derived" ? evidence.revision !== null :
                    typeof evidence.revision !== "string" || !/^sha256:[a-f0-9]{64}$/.test(evidence.revision))))
            throw new Error("Invalid preference revision")
        var draft = JSON.parse(JSON.stringify(data.values))
        var pending = {}
        for (var section of ["appearance", "roundedScreen", "topbar", "dock", "idle", "chrome", "sound"]) {
            for (var key in values[section]) {
                var edited = values[section][key], previous = base[section][key], incoming = data.values[section][key]
                if (sameValue(edited, previous) || sameValue(edited, incoming)) continue
                var field = section + "." + key
                draft[section][key] = edited
                if (conflicts[field] || (external && !sameValue(previous, incoming))) pending[field] = true
            }
        }
        if (!validate(draft)) throw new Error("Could not merge shell preference draft")
        savedValues = data.values
        migrationPending = data.needsMigration === true
        values = draft
        conflicts = pending
        snapshotInvalid = false
        acceptedObservation = evidence
        error = conflictMessage || writeFailure
        ready = true
    }
    property bool _suppressWatchEcho: false
    property Timer watchEchoTimer: Timer { interval: 250; onTriggered: root._suppressWatchEcho = false }
    property FileView preferenceWatch: FileView {
        path: Quickshell.env("HAKUSPACE_HIKAI_SETTINGS_FILE") || (Quickshell.env("HOME") + "/hakucfg/hikai/hikai-shell.json")
        watchChanges: true
        printErrors: false
        onFileChanged: { if (root._suppressWatchEcho) return; root.queueReload(); reload() }
        onTextChanged: { if (root._suppressWatchEcho) return; root.queueReload() }
        onLoadFailed: if (root.acceptedObservation && root.acceptedObservation.revision && !root.snapshotInvalid) root.queueReload()
    }
    property Timer reloadTimer: Timer { interval: 40; onTriggered: root.reload() }
    // A missing parent directory cannot be watched until the first preference write.
    property Timer firstPreferenceWatch: Timer {
        interval: 1000
        repeat: true
        running: root.ready && !preferenceWatch.loaded
        onTriggered: preferenceWatch.reload()
    }
    Component.onCompleted: reload()

    property Process readProc: Process {
        stdout: StdioCollector { id: readOut }
        stderr: StdioCollector { id: readErr }
        onExited: (code, status) => {
            try {
                if (code !== 0) throw new Error(readErr.text.trim() || "Could not read shell settings")
                root.accept(readOut.text, root.savedValues, true)
            } catch (e) {
                root.snapshotInvalid = true
                root.error = e.message || "Invalid shell settings response"
                root.statusMessage = ""
            }
            root.loading = false
            if (root.reloadQueued) root.queueReload()
        }
    }
    property Process writeProc: Process {
        stdout: StdioCollector { id: writeOut }
        stderr: StdioCollector { id: writeErr }
        onExited: (code, status) => {
            try {
                if (code !== 0) throw new Error(writeErr.text.trim() || "Could not save shell settings")
                root.accept(writeOut.text, root.writingSnapshot, false)
                root._suppressWatchEcho = true
                watchEchoTimer.restart()
                root.statusMessage = "Shell preferences saved."
            } catch (e) {
                root.writeFailure = e.message || "Invalid shell save response"
                root.error = root.writeFailure
                root.statusMessage = ""
                root.reloadQueued = true
            }
            root.saving = false
            if (root.reloadQueued) root.queueReload()
        }
    }
}
