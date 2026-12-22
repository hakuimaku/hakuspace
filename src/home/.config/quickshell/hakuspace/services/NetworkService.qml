pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "."

QtObject {
    id: root

    property int _subscribers: 0
    property bool initialized: false
    property bool available: false
    property bool enabled: false
    property bool loading: false
    property bool scanning: false
    property bool busy: false
    property string error: ""
    property string device: ""
    property var active: null
    property var networks: []
    property var savedProfiles: []
    property bool _refreshPending: false
    property bool _autoScanPending: false
    property string _lastAction: ""

    readonly property string _ctlPath: Env.binDir + "/network_ctl.py"

    function acquire() {
        _subscribers++
        if (_subscribers === 1) {
            _autoScanPending = true
            refresh(initialized)
        }
    }

    function release() {
        _subscribers = Math.max(0, _subscribers - 1)
        if (_subscribers === 0) _autoScanPending = false
    }

    function _applyStatus(data) {
        if (!data || typeof data !== "object") return
        if (data.available !== undefined) available = !!data.available
        if (data.enabled !== undefined) enabled = !!data.enabled
        if (data.device !== undefined) device = String(data.device || "")
        if (data.active !== undefined) active = data.active || null
        if (Array.isArray(data.networks)) networks = data.networks
        if (Array.isArray(data.savedProfiles)) savedProfiles = data.savedProfiles
        if (data.error !== undefined) error = String(data.error || "")
        initialized = true
    }

    function refresh(silent) {
        if (busy) {
            _refreshPending = true
            return
        }
        if (statusProc.running) {
            _refreshPending = true
            return
        }
        loading = !silent
        statusProc.command = ["python3", _ctlPath, "status"]
        statusProc.running = true
    }

    function setEnabled(value) {
        if (busy) return
        busy = true
        error = ""
        _lastAction = "radio"
        actionProc.environment = {}
        actionProc.command = ["python3", _ctlPath, "radio", value ? "on" : "off"]
        actionProc.running = true
    }

    function scan() {
        if (busy || scanning || !enabled) return
        scanning = true
        error = ""
        _lastAction = "scan"
        actionProc.environment = {}
        actionProc.command = ["python3", _ctlPath, "scan"]
        actionProc.running = true
    }

    function connect(ssid, password) {
        if (busy || !ssid) return
        busy = true
        error = ""
        _lastAction = "connect"
        var env = {}
        if (password && String(password).length > 0) {
            env["HAKUSPACE_WIFI_PASSWORD"] = String(password)
        }
        actionProc.environment = env
        actionProc.command = ["python3", _ctlPath, "connect", String(ssid)]
        actionProc.running = true
    }

    function connectHidden(ssid, password) {
        if (busy || !ssid) return
        busy = true
        error = ""
        _lastAction = "connect-hidden"
        var env = {}
        if (password && String(password).length > 0) {
            env["HAKUSPACE_WIFI_PASSWORD"] = String(password)
        }
        actionProc.environment = env
        actionProc.command = ["python3", _ctlPath, "connect-hidden", String(ssid)]
        actionProc.running = true
    }

    function setAutoconnect(profileName, value) {
        if (busy || !profileName) return
        busy = true
        error = ""
        _lastAction = "autoconnect"
        actionProc.environment = {}
        actionProc.command = ["python3", _ctlPath, "autoconnect", String(profileName), value ? "on" : "off"]
        actionProc.running = true
    }

    function disconnect(target) {
        if (busy) return
        busy = true
        error = ""
        _lastAction = "disconnect"
        actionProc.environment = {}
        var argv = ["python3", _ctlPath, "disconnect"]
        if (target) argv.push(String(target))
        actionProc.command = argv
        actionProc.running = true
    }

    function forget(ssid) {
        if (busy || !ssid) return
        busy = true
        error = ""
        _lastAction = "forget"
        actionProc.environment = {}
        actionProc.command = ["python3", _ctlPath, "forget", String(ssid)]
        actionProc.running = true
    }

    property Timer pollTimer: Timer {
        interval: 6000
        repeat: true
        running: root._subscribers > 0 && !root.busy && !root.scanning
        onTriggered: root.refresh(true)
    }

    property Process statusProc: Process {
        stdout: StdioCollector { id: statusOut }
        stderr: StdioCollector { id: statusErr }
        onExited: code => {
            root.loading = false
            try {
                var parsed = JSON.parse(statusOut.text.trim() || "{}")
                root._applyStatus(parsed)
            } catch (e) {
                root.error = statusErr.text.trim() || "Could not read Wi-Fi status"
            }
            if (root._autoScanPending && root.available && root.enabled && !root.busy) {
                root._autoScanPending = false
                Qt.callLater(function() { if (root._subscribers > 0) root.scan() })
                return
            }
            if (root._refreshPending) {
                root._refreshPending = false
                Qt.callLater(function() { root.refresh(true) })
            }
        }
    }

    property Process actionProc: Process {
        stdout: StdioCollector { id: actionOut }
        stderr: StdioCollector { id: actionErr }
        onExited: code => {
            var act = root._lastAction
            root._lastAction = ""
            root.busy = false
            root.scanning = false
            actionProc.environment = {}
            try {
                var parsed = JSON.parse(actionOut.text.trim() || "{}")
                root._applyStatus(parsed)
                if (code !== 0 && !root.error) {
                    root.error = parsed.error || actionErr.text.trim() || ("Wi-Fi " + act + " failed")
                }
            } catch (e) {
                if (code !== 0) {
                    root.error = actionErr.text.trim() || ("Wi-Fi " + act + " failed")
                }
            }
            if (root._refreshPending) {
                root._refreshPending = false
                Qt.callLater(function() { root.refresh(true) })
            }
        }
    }
}
