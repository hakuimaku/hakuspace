pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root

    property bool available: false
    property bool loading: false
    property bool busy: false
    property string compositor: ""
    property string statusError: ""
    property string actionError: ""
    readonly property string error: actionError || statusError
    property var monitors: []

    property var projectionStatus: ({})
    property bool projectionBusy: false
    property bool projectionLoading: false
    property string _projectionStatusError: ""
    property string _projectionActionError: ""
    readonly property string projectionError: _projectionActionError || _projectionStatusError
    signal projectionApplyFinished(bool succeeded)

    property string draftMonitorName: ""
    property string draftMode: ""
    property real draftScale: 1
    property string draftProjectionMode: ""
    readonly property var selectedMonitor: monitors.find(m => m.name === draftMonitorName) || null
    readonly property string liveMode: selectedMonitor && selectedMonitor.width
        ? selectedMonitor.width + "x" + selectedMonitor.height + "@" + Number(selectedMonitor.refreshRate).toFixed(2) + "Hz" : ""
    readonly property string _initialMonitorMode: liveMode || (selectedMonitor && selectedMonitor.modes[0]) || ""
    readonly property string liveProjectionMode: projectionStatus.activeMode || ""
    readonly property bool monitorDirty: !!selectedMonitor && (_monitorDraftFailed
        || draftMode !== _initialMonitorMode || draftScale !== Number(selectedMonitor.scale))
    readonly property bool projectionDirty: _projectionDraftFailed || draftProjectionMode !== liveProjectionMode
    readonly property bool dirty: monitorDirty || projectionDirty
    readonly property bool anyBusy: busy || loading || projectionBusy || projectionLoading || _applyProjectionAfterMonitor
    readonly property string anyError: actionError || _projectionActionError || statusError || _projectionStatusError
    readonly property bool monitorDraftAvailable: available && !!selectedMonitor && selectedMonitor.modes.includes(draftMode)
    readonly property bool canApplyMonitor: monitorDraftAvailable && (monitorDirty || !liveMode)
    readonly property bool projectionDraftAvailable: !!projectionStatus.connected && projectionModeAvailable(draftProjectionMode)
    readonly property string draftProblem: monitorDirty && !monitorDraftAvailable ? (statusError || "The selected monitor mode is unavailable.")
        : projectionDirty && !projectionDraftAvailable ? (_projectionStatusError || "The selected projection mode is unavailable.") : ""

    property bool _monitorDraftFailed: false
    property bool _projectionDraftFailed: false
    property bool _applyingProjectionDraft: false
    property bool _applyProjectionAfterMonitor: false
    readonly property string _screenSignature: Quickshell.screens.map(s => (s && s.name) ? s.name : "").filter(Boolean).sort().join(",")
    property string _lastScreenSignature: ""
    readonly property bool _displaySuspended: IdleService.displayOff || IdleService.sleepPending
    readonly property bool hotplugRecoveryActive: _lastScreenSignature.length > 0

    Component.onCompleted: _lastScreenSignature = _screenSignature

    on_ScreenSignatureChanged: {
        const hadScreens = _lastScreenSignature.length > 0
        const changed = _screenSignature !== _lastScreenSignature
        if (_screenSignature.length > 0) _lastScreenSignature = _screenSignature
        if (hadScreens && (changed || !_screenSignature) && !_displaySuspended) {
            projectionRestoreTimer.restart()
        }
    }

    on_DisplaySuspendedChanged: {
        if (!_displaySuspended && _lastScreenSignature.length > 0 && !_screenSignature) {
            projectionRestoreTimer.restart()
        } else if (_displaySuspended) {
            projectionRestoreTimer.stop()
        }
    }

    property Timer projectionRestoreTimer: Timer {
        interval: 250
        repeat: false
        onTriggered: {
            if (root._displaySuspended) return
            if (root.projectionBusy || root.busy || projectionRestoreProc.running) return
            projectionRestoreProc.running = true
        }
    }

    property Process projectionRestoreProc: Process {
        command: ["python3", Env.binDir + "/display_share_ctl.py", "restore"]
        onExited: {
            root.refreshProjection()
            root.refresh()
        }
    }

    function refresh() {
        if (loading || busy || projectionBusy) return
        loading = true
        statusProc.running = true
    }

    function refreshProjection() {
        if (projectionLoading || busy || projectionBusy) return
        projectionLoading = true
        projectionStatusProc.running = true
    }

    function selectMonitor(name) {
        if (anyBusy || monitorDirty || name === draftMonitorName || !monitors.some(m => m.name === name)) return
        draftMonitorName = name
        syncMonitorDraft()
        actionError = ""
    }

    function setDraftMode(mode) {
        if (anyBusy || !available || !selectedMonitor || !selectedMonitor.modes.includes(mode) || mode === draftMode) return
        draftMode = mode
        _monitorDraftFailed = false
        actionError = ""
    }

    function setDraftScale(scale) {
        if (anyBusy || !available || !selectedMonitor || !Number.isFinite(scale) || scale <= 0 || scale === draftScale) return
        draftScale = scale
        _monitorDraftFailed = false
        actionError = ""
    }

    function setDraftProjectionMode(mode) {
        if (anyBusy || !projectionStatus.connected || !projectionModeAvailable(mode) || mode === draftProjectionMode) return
        draftProjectionMode = mode
        _projectionDraftFailed = false
        _projectionActionError = ""
    }

    function projectionModeAvailable(mode) {
        return !_projectionStatusError && !!projectionStatus.ok && (projectionStatus.modes || []).some(m => m.id === mode && m.available)
    }

    function syncMonitorDraft() {
        draftMode = _initialMonitorMode
        draftScale = selectedMonitor ? Number(selectedMonitor.scale) : 1
        _monitorDraftFailed = false
    }

    function applyMonitorDraft() {
        if (anyBusy || !canApplyMonitor) return false
        busy = true
        actionError = ""
        actionProc.command = ["python3", Env.binDir + "/display_ctl.py", "apply", draftMonitorName, draftMode, String(draftScale)]
        actionProc.running = true
        return true
    }

    function applyProjection(mode, notify = false) {
        if (anyBusy || !projectionModeAvailable(mode)) return false
        projectionBusy = true
        _applyingProjectionDraft = projectionDirty && draftProjectionMode === mode
        _projectionActionError = ""
        projectionActionProc.command = ["python3", Env.binDir + "/display_share_ctl.py", "apply", mode].concat(notify ? ["--notify"] : [])
        projectionActionProc.running = true
        return true
    }

    function applyProjectionDraft() {
        return projectionDirty && projectionDraftAvailable && applyProjection(draftProjectionMode)
    }

    function applyPendingDrafts() {
        if (anyBusy || draftProblem) return
        if (monitorDirty) {
            if (applyMonitorDraft()) _applyProjectionAfterMonitor = projectionDirty
        } else applyProjectionDraft()
    }

    function advanceDraftApply() {
        // Revalidate projection against the output topology after the monitor write.
        if (!_applyProjectionAfterMonitor || loading || projectionLoading) return
        _applyProjectionAfterMonitor = false
        if (!error && !monitorDirty) applyProjectionDraft()
    }

    function discardDrafts() {
        if (anyBusy) return
        syncMonitorDraft()
        draftProjectionMode = liveProjectionMode
        _projectionDraftFailed = false
        actionError = ""
        _projectionActionError = ""
    }

    property Process statusProc: Process {
        command: ["python3", Env.binDir + "/display_ctl.py", "status"]
        stdout: StdioCollector { id: statusOut }
        stderr: StdioCollector { id: statusErr }
        onExited: (code, exitStatus) => {
            try {
                const data = JSON.parse(statusOut.text)
                if (code !== 0 || exitStatus !== 0 || !Array.isArray(data.monitors))
                    throw new Error(data.error || "Display unavailable")
                const keepDraft = root.monitorDirty
                root.available = WM.supportsDynamicDisplay && !!data.available
                root.compositor = data.compositor || ""
                root.monitors = data.monitors
                const missingMonitor = !root.selectedMonitor
                if (missingMonitor) {
                    const monitor = root.monitors.find(m => m.focused) || root.monitors[0]
                    root.draftMonitorName = monitor ? monitor.name : ""
                    root.actionError = ""
                }
                if (!keepDraft || missingMonitor) root.syncMonitorDraft()
                root.statusError = ""
            } catch (e) {
                root.available = false
                root.statusError = statusErr.text.trim() || e.message || "Could not read monitors"
            }
            root.loading = false
            root.advanceDraftApply()
        }
    }

    property Process actionProc: Process {
        stdout: StdioCollector { id: actionOut }
        stderr: StdioCollector { id: actionErr }
        onExited: (code, exitStatus) => {
            try {
                const data = JSON.parse(actionOut.text)
                root.actionError = data.ok && code === 0 && exitStatus === 0 ? "" : data.error || "Apply failed"
            } catch (e) {
                root.actionError = actionErr.text.trim() || "Apply failed"
            }
            if (root.actionError) root._monitorDraftFailed = root.monitorDirty
            else root.syncMonitorDraft()
            root.busy = false
            root.refresh()
            root.refreshProjection()
        }
    }

    property Process projectionStatusProc: Process {
        command: ["python3", Env.binDir + "/display_share_ctl.py", "status", "--json"]
        stdout: StdioCollector { id: projectionStatusOut }
        stderr: StdioCollector { id: projectionStatusErr }
        onExited: (code, exitStatus) => {
            const keepDraft = root.projectionDirty
            try {
                const data = JSON.parse(projectionStatusOut.text)
                if (!Array.isArray(data.modes)) throw new Error("Display controller returned invalid status output")
                root.projectionStatus = data
                root._projectionStatusError = code === 0 && exitStatus === 0 && data.ok ? "" : data.error || "Projection unavailable"
                if (!keepDraft) root.draftProjectionMode = root.liveProjectionMode
            } catch (e) {
                root.projectionStatus = {activeMode: root.liveProjectionMode}
                root._projectionStatusError = projectionStatusErr.text.trim() || "Display controller returned invalid status output"
            }
            root.projectionLoading = false
            root.advanceDraftApply()
        }
    }

    property Process projectionActionProc: Process {
        stdout: StdioCollector { id: projectionActionOut }
        stderr: StdioCollector { id: projectionActionErr }
        onExited: (code, exitStatus) => {
            const succeeded = code === 0 && exitStatus === 0
            root._projectionActionError = succeeded ? "" : projectionActionErr.text.trim() || projectionActionOut.text.trim() || "Projection failed"
            if (root._applyingProjectionDraft) root._projectionDraftFailed = !succeeded
            root.projectionBusy = false
            root.refreshProjection()
            root.refresh()
            root.projectionApplyFinished(succeeded)
        }
    }

    property bool nightLightEnabled: false
    property bool nightLightBusy: false
    property string nightLightError: ""
    property bool _nightLightTogglePending: false
    property bool _nightLightRestorePending: false
    property var _nightLightExpected: null
    readonly property real _nightLightTemperature: Number(SettingsStore.savedValues.NIGHT_LIGHT_TEMPERATURE || -1)

    on_NightLightTemperatureChanged: {
        if (_nightLightTemperature <= 0) return
        if (nightLightBusy) _nightLightRestorePending = true
        else if (nightLightEnabled) runNightLight("--restore")
    }

    function refreshNightLight() {
        if (nightLightBusy) return
        nightLightBusy = true
        nightLightError = ""
        nightLightCheck.running = true
    }

    function setNightLight(enabled) {
        if (!nightLightBusy) runNightLight(enabled ? "--on" : "--off")
    }

    function toggleNightLight() {
        if (nightLightBusy) return
        // Classic controls and startup can change the real state before Hikai has checked it.
        _nightLightTogglePending = true
        refreshNightLight()
    }

    function runNightLight(option) {
        nightLightBusy = true
        nightLightError = ""
        _nightLightExpected = option !== "--off"
        nightLightAction.command = ["bash", Env.binDir + "/nightlight_toggle.sh", option]
        nightLightAction.running = true
    }

    property Process nightLightCheck: Process {
        command: ["bash", Env.binDir + "/nightlight_toggle.sh", "--check"]
        stderr: StdioCollector { id: nightLightCheckErr }
        onExited: (code, exitStatus) => {
            const toggle = root._nightLightTogglePending
            root._nightLightTogglePending = false
            if (exitStatus === 0 && (code === 0 || (code === 1 && !nightLightCheckErr.text.trim()))) {
                root.nightLightEnabled = code === 0
                if (toggle) {
                    root.runNightLight(code === 0 ? "--off" : "--on")
                    return
                }
                if (root._nightLightExpected !== null && root.nightLightEnabled !== root._nightLightExpected)
                    root.nightLightError = "Night Light did not reach the requested state."
            } else {
                root.nightLightError = nightLightCheckErr.text.trim() || "Could not read Night Light status."
            }
            root._nightLightExpected = null
            const restore = root._nightLightRestorePending && root.nightLightEnabled && !root.nightLightError
            root._nightLightRestorePending = false
            if (restore) root.runNightLight("--restore")
            else root.nightLightBusy = false
        }
    }

    property Process nightLightAction: Process {
        stderr: StdioCollector { id: nightLightActionErr }
        onExited: (code, exitStatus) => {
            if (code !== 0 || exitStatus !== 0) {
                root.nightLightError = nightLightActionErr.text.trim() || "Could not change Night Light."
                root._nightLightExpected = null
            }
            root.nightLightCheck.running = true
        }
    }
}
