pragma Singleton
import QtQuick
import Quickshell.Io

QtObject {
    id: root
    property int _subscribers: 0
    property bool _refreshPending: false
    property bool available: false
    property bool loading: false
    property bool busy: false
    property string compositor: ""
    property string statusError: ""
    property string actionError: ""
    readonly property string error: actionError || statusError
    property var monitors: []

    function acquire() {
        if (++_subscribers === 1) {
            actionError = ""
            refresh()
        }
    }
    function release() { _subscribers = Math.max(0, _subscribers - 1) }
    function refresh() {
        if (statusProc.running || busy) { _refreshPending = true; return }
        loading = true
        statusProc.running = true
    }
    function apply(name, mode, scale) {
        if (busy || loading) return
        busy = true
        actionError = ""
        actionProc.command = ["python3", Env.binDir + "/display_ctl.py", "apply", name, mode, String(scale)]
        actionProc.running = true
    }
    property Process statusProc: Process {
        command: ["python3", Env.binDir + "/display_ctl.py", "status"]
        stdout: StdioCollector { id: statusOut }
        stderr: StdioCollector { id: statusErr }
        onExited: code => {
            root.loading = false
            try {
                var data = JSON.parse(statusOut.text)
                root.available = !!data.available
                root.compositor = data.compositor || ""
                root.monitors = data.monitors || []
                root.statusError = code === 0 ? "" : (data.error || "Display unavailable")
            } catch (e) {
                root.available = false
                root.monitors = []
                root.statusError = statusErr.text.trim() || "Could not read monitors"
            }
            if (root._refreshPending) {
                root._refreshPending = false
                Qt.callLater(root.refresh)
            }
        }
    }
    property Process actionProc: Process {
        stdout: StdioCollector { id: actionOut }
        stderr: StdioCollector { id: actionErr }
        onExited: code => {
            root.busy = false
            try {
                var data = JSON.parse(actionOut.text)
                root.actionError = data.ok && code === 0 ? "" : data.error || "Apply failed"
            } catch (e) { root.actionError = actionErr.text.trim() || "Apply failed" }
            root._refreshPending = false
            root.refresh()
        }
    }
}
