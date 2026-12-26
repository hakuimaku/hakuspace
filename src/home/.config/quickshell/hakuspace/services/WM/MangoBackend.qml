import QtQuick
import Quickshell
import Quickshell.Io
import "../"

Item {
    id: backend
    
    Component.onCompleted: {
        WM.caps = { occupied: true, windowCount: true, urgent: true, perOutput: true, special: false, secondary: true };
        mangoInitProc.running = true;
    }
    
    property var tagsData: []
    property int _streamFailures: 0
    readonly property var _restartDelays: [1000, 2000, 5000, 15000]
    property var _actionQueue: []
    
    // Synchronizes Mango tag status and client counts into the shared WM workspaces model.
    function _update() {
        var newWorkspaces = [];
        
        for (var m = 0; m < tagsData.length; m++) {
            var monitorData = tagsData[m];
            var monitorName = monitorData.monitor;
            var tags = monitorData.tags || [];
            
            for (var i = 0; i < tags.length; i++) {
                var t = tags[i];
                newWorkspaces.push({
                    key: "mango:" + monitorName + ":" + t.index,
                    label: t.index.toString(),
                    name: "Tag " + t.index,
                    output: monitorName,
                    active: t.is_active,
                    focused: t.is_active,
                    occupied: t.client_count > 0,
                    windows: t.client_count,
                    focusedTitle: "",
                    urgent: t.is_urgent,
                    special: false
                });
            }
        }
        
        if (JSON.stringify(WM.workspaces) !== JSON.stringify(newWorkspaces)) {
            WM.workspaces = newWorkspaces;
        }
    }
    
    // Load a snapshot before consuming the live tag stream.
    Process {
        id: mangoInitProc
        // A missing IPC client must reach onExited so the stream can start.
        command: ["sh", "-c", "exec mmsg get all-tags"]
        stderr: StdioCollector { id: snapshotStderr }
        stdout: SplitParser {
            onRead: data => {
                if (!data) return;
                try {
                    var parsed = JSON.parse(data);
                    if (parsed.all_tags) {
                        backend.tagsData = parsed.all_tags;
                        backend._update();
                    }
                } catch(e) {
                    console.warn("MangoBackend: failed to parse snapshot:", e);
                }
            }
        }
        onExited: code => {
            if (code !== 0)
                console.warn("MangoBackend: snapshot failed:", snapshotStderr.text.trim() || "exit code " + code);
            if (WM.backendName === "mango" && !mangoStreamProc.running) mangoStreamProc.running = true;
        }
    }
    
    Process {
        id: mangoStreamProc
        running: false
        command: ["sh", "-c", "exec mmsg watch all-tags"]
        stderr: StdioCollector { id: streamStderr }
        
        stdout: SplitParser {
            onRead: data => {
                if (!data) return;
                try {
                    var parsed = JSON.parse(data);
                    if (parsed && Array.isArray(parsed.all_tags)) {
                        backend.tagsData = parsed.all_tags;
                        backend._update();
                        backend._streamFailures = 0;
                        if (WM.backendName === "mango") WM.streamError = "";
                    }
                } catch(e) {
                    console.warn("MangoBackend: failed to parse event:", e);
                }
            }
        }
        
        // Retry the watcher after a disconnect while Mango remains active.
        onExited: code => {
            if (WM.backendName !== "mango") return;
            const failures = ++backend._streamFailures;
            const detail = streamStderr.text.trim() || "Mango tag stream disconnected (code " + code + ").";
            if (failures >= 2) WM.streamError = detail;
            if (failures <= backend._restartDelays.length) {
                mangoRestartTimer.interval = backend._restartDelays[failures - 1];
                mangoRestartTimer.restart();
            }
        }
    }
    
    Timer {
        id: mangoRestartTimer
        onTriggered: mangoStreamProc.running = true
    }
    
    function retryStream() {
        if (mangoStreamProc.running || mangoInitProc.running) return;
        mangoRestartTimer.stop();
        _streamFailures = 0;
        mangoStreamProc.running = true;
    }

    Process {
        id: mangoActionProc
        stderr: StdioCollector { id: actionStderr }
        onExited: code => {
            if (code !== 0)
                console.warn("MangoBackend: action failed:", mangoActionProc.command, actionStderr.text.trim() || "exit code " + code);
        }
        onRunningChanged: if (!running) Qt.callLater(backend._startNextAction)
    }

    function _enqueueAction(command) {
        _actionQueue.push(command);
        _startNextAction();
    }

    function _startNextAction() {
        if (mangoActionProc.running || !_actionQueue.length) return;
        mangoActionProc.command = _actionQueue.shift();
        mangoActionProc.running = true;
    }
    
    // Quits Mango through the same live mmsg IPC path used by workspace actions.
    function quitSession() {
        _enqueueAction(["mmsg", "dispatch", "quit"]);
    }

    // Switches active desktop view to the requested tag index in Mango.
    function activate(key) {
        var parts = key.split(":");
        if (parts.length < 3) return;
        var idx = parts[2];
        // Mango dispatch expects view,<tag>,0 for the selected tag.
        _enqueueAction(["mmsg", "dispatch", "view," + idx + ",0"]);
    }
    
    // Toggles visibility of the requested tag index in Mango.
    function secondary(key) {
        var parts = key.split(":");
        if (parts.length < 3) return;
        var idx = parts[2];
        _enqueueAction(["mmsg", "dispatch", "toggleview," + idx + ",0"]);
    }
}
