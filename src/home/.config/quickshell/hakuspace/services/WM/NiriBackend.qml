import QtQuick
import Quickshell
import Quickshell.Io
import "../"

Item {
    id: backend

    Component.onCompleted: {
        WM.caps = { occupied: true, windowCount: true, urgent: true, perOutput: true, special: false, secondary: false };
        niriStreamProc.running = true;
    }

    property var workspacesData: []
    property var windowsData: ({})
    property int _streamFailures: 0
    readonly property var _restartDelays: [1000, 2000, 5000, 15000]
    property var _actionQueue: []

    // Merge workspace snapshots with window events into the shared WM model.
    function _update() {
        var newWorkspaces = [];
        var newClass = "";
        var newTitle = "";

        var sortedData = workspacesData.slice();
        sortedData.sort(function(a, b) {
            if (!a && !b) return 0;
            if (!a) return 1;
            if (!b) return -1;
            var aOut = a.output || "";
            var bOut = b.output || "";
            if (aOut < bOut) return -1;
            if (aOut > bOut) return 1;

            var aIdx = (a.idx !== undefined && a.idx !== null) ? a.idx : 99999;
            var bIdx = (b.idx !== undefined && b.idx !== null) ? b.idx : 99999;
            return aIdx - bIdx;
        });

        var seenIds = {};

        for (var i = 0; i < sortedData.length; i++) {
            var w = sortedData[i];
            if (!w || w.id === undefined || w.id === null) continue;
            if (w.idx === undefined || w.idx === null) continue;

            if (seenIds[w.id]) continue;
            seenIds[w.id] = true;

            var count = 0;
            var keys = Object.keys(windowsData);
            for (var j = 0; j < keys.length; j++) {
                var windowObj = windowsData[keys[j]];
                if (windowObj && windowObj.workspace_id === w.id) {
                    count++;
                }
            }

            var fTitle = "";
            var fClass = "";
            if (w.active_window_id !== undefined && w.active_window_id !== null) {
                var win = windowsData[w.active_window_id];
                if (win) {
                    fTitle = win.title || "";
                    fClass = win.app_id || "";
                }
            }

            if (w.is_focused) {
                newTitle = fTitle;
                newClass = fClass;
            }

            var safeIdx = (w.idx !== undefined && w.idx !== null) ? w.idx : 0;
            var safeName = w.name || "";

            newWorkspaces.push({
                key: "niri:" + w.id,
                label: safeName ? safeName : safeIdx.toString(),
                name: safeName ? safeName : ("Workspace " + safeIdx),
                output: w.output || "",
                active: !!w.is_active,
                focused: !!w.is_focused,
                occupied: count > 0,
                windows: count,
                focusedTitle: fTitle,
                urgent: !!w.is_urgent,
                special: false
            });
        }

        if (JSON.stringify(WM.workspaces) !== JSON.stringify(newWorkspaces)) {
            WM.workspaces = newWorkspaces;
        }
        if (WM.activeWindowClass !== newClass) WM.activeWindowClass = newClass;
        if (WM.activeWindowTitle !== newTitle) WM.activeWindowTitle = newTitle;
    }



    Process {
        id: niriStreamProc
        running: false
        // A missing IPC client must reach onExited and count toward backoff.
        command: ["sh", "-c", "exec niri msg -j event-stream"]
        stderr: StdioCollector { id: streamStderr }

        stdout: SplitParser {
            onRead: data => {
                if (!data) return;
                try {
                    var event = JSON.parse(data);
                    if (!event || typeof event !== "object" || Array.isArray(event) || Object.keys(event).length !== 1)
                        throw new Error("Expected a Niri event");
                    if (event.WorkspacesChanged) {
                        backend.workspacesData = event.WorkspacesChanged.workspaces;
                        backend._update();
                    }
                    if (event.WindowsChanged) {
                        var wins = event.WindowsChanged.windows;
                        var map = {};
                        for (var i = 0; i < wins.length; i++) {
                            map[wins[i].id] = wins[i];
                        }
                        backend.windowsData = map;
                        backend._update();
                    }
                    // Activation affects one output; focus may move across outputs.
                    if (event.WorkspaceActivated) {
                        var targetId = event.WorkspaceActivated.id;
                        var isFocused = event.WorkspaceActivated.focused;
                        var targetOutput = null;

                        for (var i = 0; i < backend.workspacesData.length; i++) {
                            if (backend.workspacesData[i].id === targetId) {
                                targetOutput = backend.workspacesData[i].output;
                                break;
                            }
                        }

                        if (targetOutput !== null) {
                            for (var i = 0; i < backend.workspacesData.length; i++) {
                                var ws = backend.workspacesData[i];

                                if (ws.output === targetOutput) {
                                    ws.is_active = (ws.id === targetId);
                                }

                                if (isFocused) {
                                    ws.is_focused = (ws.id === targetId);
                                } else if (ws.id === targetId) {
                                    ws.is_focused = false;
                                }
                            }
                        }
                        backend._update();
                    }
                    if (event.WorkspaceUrgencyChanged) {
                        var uWId = event.WorkspaceUrgencyChanged.id;
                        var isUrgentWS = event.WorkspaceUrgencyChanged.urgent;
                        var found = false;
                        for (var k = 0; k < backend.workspacesData.length; k++) {
                            if (backend.workspacesData[k].id === uWId) {
                                backend.workspacesData[k].is_urgent = isUrgentWS;
                                found = true;
                                break;
                            }
                        }
                        if (found) backend._update();
                    }
                    if (event.WorkspaceActiveWindowChanged) {
                        var wId2 = event.WorkspaceActiveWindowChanged.workspace_id;
                        var aId = event.WorkspaceActiveWindowChanged.active_window_id;
                        for (var j = 0; j < backend.workspacesData.length; j++) {
                            if (backend.workspacesData[j].id === wId2) {
                                backend.workspacesData[j].active_window_id = aId;
                            }
                        }
                        backend._update();
                    }
                    // Reassign after mutation so QML bindings see the updated map.
                    if (event.WindowOpenedOrChanged) {
                        var win = event.WindowOpenedOrChanged.window;
                        var wmap1 = backend.windowsData;
                        wmap1[win.id] = win;
                        backend.windowsData = wmap1;
                        backend._update();
                    }
                    if (event.WindowClosed) {
                        var cId = event.WindowClosed.id;
                        var wmap2 = backend.windowsData;
                        delete wmap2[cId];
                        backend.windowsData = wmap2;
                        backend._update();
                    }
                    if (event.WindowFocusChanged) {
                        var fId = event.WindowFocusChanged.id;
                        var wmap3 = backend.windowsData;
                        for (var key in wmap3) {
                            wmap3[key].is_focused = false;
                        }
                        if (fId !== null && wmap3[fId]) {
                            wmap3[fId].is_focused = true;
                        }
                        backend.windowsData = wmap3;
                        backend._update();
                    }
                    if (event.WindowUrgencyChanged) {
                        var uId = event.WindowUrgencyChanged.id;
                        var wmap4 = backend.windowsData;
                        if (wmap4[uId]) {
                            wmap4[uId].is_urgent = event.WindowUrgencyChanged.urgent;
                            backend.windowsData = wmap4;
                            backend._update();
                        }
                    }

                    backend._streamFailures = 0;
                    if (WM.backendName === "niri") WM.streamError = "";
                } catch(e) {
                    console.warn("NiriBackend: failed to parse event:", e);
                }
            }
        }

        // Clear stale state and reconnect if the event stream stops.
        onExited: code => {
            if (WM.backendName !== "niri") return;
            backend.workspacesData = [];
            backend.windowsData = ({});
            backend._update();
            const failures = ++backend._streamFailures;
            const detail = streamStderr.text.trim() || "Niri event stream disconnected (code " + code + ").";
            if (failures >= 2) WM.streamError = detail;
            if (failures <= backend._restartDelays.length) {
                niriRestartTimer.interval = backend._restartDelays[failures - 1];
                niriRestartTimer.restart();
            }
        }
    }

    Timer {
        id: niriRestartTimer
        onTriggered: niriStreamProc.running = true
    }

    function retryStream() {
        if (niriStreamProc.running) return;
        niriRestartTimer.stop();
        _streamFailures = 0;
        niriStreamProc.running = true;
    }

    Process {
        id: niriActionProc
        stderr: StdioCollector { id: actionStderr }
        onExited: code => {
            if (code !== 0)
                console.warn("NiriBackend: action failed:", niriActionProc.command, actionStderr.text.trim() || "exit code " + code);
        }
        onRunningChanged: if (!running) Qt.callLater(backend._startNextAction)
    }

    function _enqueueAction(command) {
        _actionQueue.push(command);
        _startNextAction();
    }

    function _startNextAction() {
        if (niriActionProc.running || !_actionQueue.length) return;
        niriActionProc.command = _actionQueue.shift();
        niriActionProc.running = true;
    }

    // Quits Niri using the same live IPC client used by workspace actions.
    function quitSession() {
        _enqueueAction(["niri", "msg", "action", "quit", "--skip-confirmation"]);
    }

    // Activates target monitor and workspace index via niri IPC action commands.
    function activate(key) {
        var id = parseInt(key.substring(5));
        var ws = null;
        for (var i = 0; i < workspacesData.length; i++) {
            if (workspacesData[i].id === id) {
                ws = workspacesData[i];
                break;
            }
        }
        if (!ws) return;

        var output = ws.output;
        var idx = ws.idx;
        // Focus the monitor first because workspace indices are output-local.
        _enqueueAction(["bash", "-c", 'niri msg action focus-monitor "$1" && niri msg action focus-workspace "$2"', "--", String(output), String(idx)]);
    }

    // Secondary action handler (unsupported on Niri).
    function secondary(key) {}
}
