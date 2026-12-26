pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "."

QtObject {
    id: root
    readonly property string signature: Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") || ""
    readonly property bool supported: signature !== "" && WM.supportsWindowActions
    readonly property string controller: Env.binDir + "/hyprland_mode_ctl.sh"
    readonly property bool nativeAllowed: !supported || phase === "unavailable-controller"
    readonly property bool shared: supported && snapshot !== null && !!snapshot.epoch
    property string phase: "unknown"
    property string error: _actionError || _readerError
    property string _actionError: ""
    property string _readerError: ""
    property var _pendingActions: []
    property string previousMessage: ""
    property var snapshot: null
    readonly property var windows: shared ? snapshot.windows.map(function(row) {
        let copy = Object.assign({}, row, {epoch: snapshot.epoch, identity: snapshot.epoch + ":" + row.stableId})
        copy.close = function() { root.dispatch("close", copy) }
        return copy
    }) : []

    function refresh() { if (supported && !reader.running) reader.running = true }

    function dispatch(action, row) {
        if (!supported || !row || !snapshot || row.epoch !== snapshot.epoch
            || (row.epoch !== signature && !/^[0-9a-f]{32}$/.test(row.epoch))
            || !/^[0-9a-f]{1,16}$/.test(row.stableId)) return false
        const command = [controller, action, row.epoch, row.stableId]
        if (!actionProcess.busy) return actionProcess.run(command, false)
        if (_pendingActions.length >= 8) return false
        _pendingActions.push(command)
        return true
    }

    property ActionProcess actionProcess: ActionProcess {
        onFinished: error => {
            root._actionError = error
            if (error) console.warn("HyprlandWindowActions: window action failed:", error)
            if (root._pendingActions.length > 0) root.actionProcess.run(root._pendingActions.shift(), false)
            root.refresh()
        }
    }

    property Timer timer: Timer {
        interval: 700
        running: root.supported
        triggeredOnStart: true
        repeat: true
        onTriggered: root.refresh()
    }
    property Process reader: Process {
        command: ["sh", "-c", "if [ -x \"$1\" ]; then exec \"$1\" list; fi; printf '%s\\n' unavailable-controller",
            "hakuspace", root.controller]
        stdout: StdioCollector { id: output }
        stderr: StdioCollector { id: readerStderr }
        onExited: (code, status) => {
            const failure = code === 0 ? "" : readerStderr.text.trim() || "exit code " + code
            if (failure && failure !== root._readerError) console.warn("HyprlandWindowActions: window list failed:", failure)
            root._readerError = failure
            let message = output.text.trim()
            if (message === "unavailable-controller" && !root.shared) {
                root.phase = "unavailable-controller"
                return
            }
            if (code !== 0) {
                root.phase = "unknown"
                return
            }
            try {
                let data = JSON.parse(message)
                if (data.schema !== 1 || data.session !== root.signature || !Array.isArray(data.windows)
                    || !["active", "recovering", "inactive"].includes(data.phase)) {
                    root.phase = "unknown"
                    return
                }
                root.phase = data.phase
                if (message !== root.previousMessage) {
                    root.snapshot = data
                    root.previousMessage = message
                }
            } catch (error) { root.phase = "unknown" }
        }
    }
}
