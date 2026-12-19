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
    property bool powered: false
    property bool discovering: false
    property bool discoverable: false
    property bool loading: false
    property bool busy: false
    property string alias: ""
    property string error: ""
    property var devices: []
    property bool _refreshPending: false
    property bool _scanRequested: false
    property string _lastAction: ""

    readonly property string _ctlPath: Env.binDir + "/bluetooth_ctl.py"

    function acquire() {
        _subscribers++
        if (_subscribers === 1) {
            refresh(initialized)
        }
    }

    function release() {
        _subscribers = Math.max(0, _subscribers - 1)
        if (_subscribers === 0) {
            scanTimeout.stop()
            if (_scanRequested || discovering) {
                _scanRequested = false
                stopScanProcess.running = true
            }
        }
    }

    function _applyStatus(data) {
        if (!data || typeof data !== "object") return
        if (data.available !== undefined) available = !!data.available
        if (data.powered !== undefined) powered = !!data.powered
        if (data.discovering !== undefined) discovering = !!data.discovering
        if (data.discoverable !== undefined) discoverable = !!data.discoverable
        if (data.alias !== undefined) alias = String(data.alias || "")
        if (Array.isArray(data.devices)) devices = data.devices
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

    function setPowered(value) {
        if (busy) return
        if (!value) {
            scanTimeout.stop()
            _scanRequested = false
        }
        busy = true
        error = ""
        _lastAction = "power"
        actionProc.command = ["python3", _ctlPath, "power", value ? "on" : "off"]
        actionProc.running = true
    }

    function setDiscoverable(value) {
        if (busy || !powered) return
        busy = true
        error = ""
        _lastAction = "discoverable"
        actionProc.command = ["python3", _ctlPath, "discoverable", value ? "on" : "off"]
        actionProc.running = true
    }

    function setTrusted(address, value) {
        if (busy || !address) return
        busy = true
        error = ""
        _lastAction = "trust"
        actionProc.command = ["python3", _ctlPath, "trust", String(address), value ? "on" : "off"]
        actionProc.running = true
    }

    function startScan() {
        if (busy || !powered) return
        _scanRequested = true
        scanTimeout.restart()
        busy = true
        error = ""
        _lastAction = "scan-start"
        actionProc.command = ["python3", _ctlPath, "scan-start"]
        actionProc.running = true
    }

    function stopScan() {
        scanTimeout.stop()
        _scanRequested = false
        if (busy) {
            stopScanProcess.running = true
            return
        }
        busy = true
        error = ""
        _lastAction = "scan-stop"
        actionProc.command = ["python3", _ctlPath, "scan-stop"]
        actionProc.running = true
    }

    function deviceAction(action, address) {
        if (busy || !address) return
        busy = true
        error = ""
        _lastAction = action
        actionProc.command = ["python3", _ctlPath, action, String(address)]
        actionProc.running = true
    }

    function connect(address) { deviceAction("connect", address) }
    function disconnect(address) { deviceAction("disconnect", address) }
    function pair(address) { deviceAction("pair", address) }
    function remove(address) { deviceAction("remove", address) }

    property Timer scanTimeout: Timer {
        interval: 15000
        repeat: false
        onTriggered: {
            if (root._subscribers > 0 && (root._scanRequested || root.discovering)) {
                root.stopScan()
            }
        }
    }

    property Timer pollTimer: Timer {
        interval: root.discovering ? 2000 : 4000
        repeat: true
        running: root._subscribers > 0 && !root.busy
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
                root.error = statusErr.text.trim() || "Could not read Bluetooth status"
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
            try {
                var parsed = JSON.parse(actionOut.text.trim() || "{}")
                root._applyStatus(parsed)
                if (code !== 0 && !root.error) {
                    root.error = parsed.error || actionErr.text.trim() || ("Bluetooth " + act + " failed")
                }
            } catch (e) {
                if (code !== 0) {
                    root.error = actionErr.text.trim() || ("Bluetooth " + act + " failed")
                }
            }
            if (root._refreshPending) {
                root._refreshPending = false
                Qt.callLater(function() { root.refresh(true) })
            }
        }
    }

    // Dedicated stop process so release() always halts discovery even if another action is active.
    property Process stopScanProcess: Process {
        command: ["python3", root._ctlPath, "scan-stop"]
    }
}
