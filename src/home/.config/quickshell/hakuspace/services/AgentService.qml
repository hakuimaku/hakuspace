pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root

    // Lifecycle phases: idle, checking, missing_cli, installing_cli, needs_setup, setting_up, ready, running, error
    property string phase: "idle"
    property bool cliInstalled: false
    property string cliBin: ""
    property string repoPath: ""
    property string repoDisplayPath: "~/.local/share/hakuspace/tensey"
    property var doctorData: null
    property var models: []
    property var levels: ["low", "medium", "high"]
    property string selectedModel: "3b"
    property string selectedLevel: "medium"
    property bool _defaultsApplied: false
    property string statusMessage: ""
    property real setupProgress: -1
    property string setupProgressLabel: ""
    property var setupLogs: []
    property string errorCode: ""
    property string errorMessage: ""
    property string mode: "agent"
    property var _chatMessages: []
    property var _agentMessages: []
    readonly property var messages: mode === "chat" ? _chatMessages : _agentMessages

    readonly property bool busy: phase === "checking" || phase === "installing_cli"
        || phase === "setting_up" || phase === "running"
    readonly property bool ready: phase === "ready" || phase === "running"
    readonly property bool canSwitchMode: !busy && !askProc.running && !_cancelledAsk
    readonly property var activeModelInfo: {
        for (var i = 0; i < models.length; ++i) {
            if (models[i].id === selectedModel) return models[i]
        }
        return null
    }
    readonly property bool selectedModelInstalled: !!(activeModelInfo && activeModelInfo.installed)
    readonly property bool serverHealthy: !!(doctorData && doctorData.server && doctorData.server.healthy)
    readonly property var hardwareInfo: doctorData && doctorData.hardware ? doctorData.hardware : null
    property var liveMetrics: null
    readonly property var issues: doctorData && doctorData.issues ? doctorData.issues : []

    property int _serial: 0
    property int _messageSeq: 0
    property int _activeProbeSerial: 0
    property int _activeDoctorSerial: 0
    property int _activeBootstrapSerial: 0
    property int _activeSetupSerial: 0
    property int _activeAskSerial: 0
    property bool _bootstrapGotTerminal: false
    property bool _setupGotTerminal: false
    property bool _askGotTerminal: false
    property bool _cancelledAsk: false
    property int _lastProgressLogBucket: -1
    property string _lastBootstrapStderr: ""
    property string _lastSetupStderr: ""

    function _appendSetupLog(line) {
        var text = String(line || "").trim()
        if (!text) return
        var next = setupLogs.concat([text])
        if (next.length > 80) next = next.slice(next.length - 80)
        setupLogs = next
    }

    function _resetSetupTelemetry() {
        setupLogs = []
        setupProgress = -1
        setupProgressLabel = ""
        _lastProgressLogBucket = -1
        _lastBootstrapStderr = ""
        _lastSetupStderr = ""
    }

    function _appendMessage(role, text, extra) {
        ++_messageSeq
        var entry = Object.assign({
            id: _messageSeq,
            role: role,
            text: String(text || ""),
            model: selectedModel,
            level: selectedLevel,
            meta: null,
            toolCalls: [],
            routedTools: [],
            errorCode: ""
        }, extra || {})
        if (mode === "chat") {
            _chatMessages = _chatMessages.concat([entry])
        } else {
            _agentMessages = _agentMessages.concat([entry])
        }
    }

    function _applyDoctor(data) {
        if (!data || typeof data !== "object") return
        doctorData = data
        models = Array.isArray(data.models) ? data.models : []
        levels = Array.isArray(data.levels) && data.levels.length ? data.levels : ["low", "medium", "high"]
        if (!_defaultsApplied && data.defaults) {
            if (data.defaults.model) selectedModel = String(data.defaults.model)
            if (data.defaults.level) selectedLevel = String(data.defaults.level)
            _defaultsApplied = true
        }
    }

    function _syncPhaseFromDoctor(data) {
        if (!data) {
            phase = "error"
            return
        }
        if (data.ready) {
            phase = "ready"
            errorCode = ""
            errorMessage = ""
            statusMessage = "Ready (" + selectedModel + "/" + selectedLevel + ")"
        } else {
            phase = "needs_setup"
            statusMessage = "Setup required"
        }
    }

    function _tenseyCommand(args) {
        return ["python3", "-m", "tensey"].concat(args)
    }

    function _tenseyEnv() {
        return { PYTHONPATH: root.repoPath }
    }

    function verify() {
        if (busy || AgentSettingsStore.repoBusy) return false
        _activeProbeSerial = ++_serial
        errorCode = ""
        errorMessage = ""
        setupProgress = -1
        phase = "checking"
        statusMessage = "Checking Tensey repository..."
        cliProbeProc.command = ["python3", Env.binDir + "/hikai_agent_ctl.py", "read"]
        cliProbeProc.running = true
        return true
    }

    function _runDoctorInternal() {
        if (!repoPath) return
        _activeDoctorSerial = ++_serial
        doctorProc.environment = _tenseyEnv()
        doctorProc.command = _tenseyCommand(["doctor"])
        doctorProc.running = true
    }

    function installCli() {
        if (busy || AgentSettingsStore.repoBusy) return false
        _activeBootstrapSerial = ++_serial
        _bootstrapGotTerminal = false
        errorCode = ""
        errorMessage = ""
        _resetSetupTelemetry()
        phase = "installing_cli"
        statusMessage = "Cloning Tensey into " + repoDisplayPath + "..."
        _appendSetupLog("$ hikai_agent_ctl.py clone-stream")
        bootstrapProc.command = ["python3", Env.binDir + "/hikai_agent_ctl.py", "clone-stream"]
        bootstrapProc.running = true
        return true
    }

    function runSetup(downloadModelIds) {
        if (busy || AgentSettingsStore.repoBusy) return false
        if (!repoPath) {
            errorCode = "MISSING_REPO"
            errorMessage = "Tensey repository is not cloned at " + repoDisplayPath + ". Clone the repository first."
            statusMessage = errorMessage
            _appendSetupLog("[error] " + errorMessage)
            phase = "missing_cli"
            return false
        }
        _activeSetupSerial = ++_serial
        _setupGotTerminal = false
        errorCode = ""
        errorMessage = ""
        _resetSetupTelemetry()
        phase = "setting_up"
        statusMessage = "Starting tensey setup..."
        var cmd = ["--model", selectedModel, "--level", selectedLevel, "setup", "--stream", "jsonl"]
        if (Array.isArray(downloadModelIds)) {
            for (var i = 0; i < downloadModelIds.length; ++i) {
                var mid = String(downloadModelIds[i] || "").trim()
                if (mid) {
                    cmd.push("--download")
                    cmd.push(mid)
                }
            }
        }
        _appendSetupLog("$ python3 -m tensey " + cmd.join(" "))
        setupProc.environment = _tenseyEnv()
        setupProc.command = _tenseyCommand(cmd)
        setupProc.running = true
        return true
    }

    function selectModel(modelId) {
        var next = String(modelId || "").trim()
        if (!next || next === selectedModel) return
        selectedModel = next
        if (phase === "ready") statusMessage = "Ready (" + selectedModel + "/" + selectedLevel + ")"
    }

    function selectLevel(levelId) {
        var next = String(levelId || "").trim()
        if (!next || next === selectedLevel) return
        selectedLevel = next
        if (phase === "ready") statusMessage = "Ready (" + selectedModel + "/" + selectedLevel + ")"
    }

    function selectMode(next) {
        if (canSwitchMode && (next === "chat" || next === "agent")) mode = next
    }

    function sendPrompt(text) {
        var trimmed = String(text || "").trim()
        if (!trimmed || !canSwitchMode || AgentSettingsStore.repoBusy || !repoPath || !ready || !selectedModelInstalled) return false
        _activeAskSerial = ++_serial
        _askGotTerminal = false
        _cancelledAsk = false
        errorCode = ""
        errorMessage = ""
        phase = "running"
        statusMessage = "Starting " + selectedModel + "/" + selectedLevel + "..."
        _appendMessage("user", trimmed)
        askProc.environment = _tenseyEnv()
        var args = [
            "--model", selectedModel,
            "--level", selectedLevel,
            "ask",
            "--stream", "jsonl"
        ]
        if (mode === "chat") args.push("--chat")
        args.push("--", trimmed)
        askProc.command = _tenseyCommand(args)
        askProc.running = true
        return true
    }

    function cancel() {
        if (phase === "running" && askProc.running) {
            _cancelledAsk = true
            askProc.running = false
            phase = "ready"
            statusMessage = "Cancelled"
            _appendMessage("error", "Request cancelled by user.", { errorCode: "CANCELLED" })
            return true
        }
        if (phase === "installing_cli" && bootstrapProc.running) {
            ++_serial
            bootstrapProc.running = false
            phase = "missing_cli"
            statusMessage = "Clone cancelled"
            _appendSetupLog("[cancelled] Clone cancelled by user.")
            return true
        }
        if (phase === "setting_up" && setupProc.running) {
            ++_serial
            setupProc.running = false
            phase = doctorData && doctorData.ready ? "ready" : "needs_setup"
            statusMessage = "Setup cancelled"
            _appendSetupLog("[cancelled] Setup cancelled by user.")
            return true
        }
        return false
    }

    function clearMessages() {
        if (mode === "chat") {
            _chatMessages = []
        } else {
            _agentMessages = []
        }
    }

    function stopServer() {
        if (!repoPath || serverStopProc.running) return false
        serverStopProc.environment = _tenseyEnv()
        serverStopProc.command = _tenseyCommand(["server", "stop"])
        serverStopProc.running = true
        return true
    }

    function status() {
        return {
            phase: phase,
            cliInstalled: cliInstalled,
            cliBin: cliBin,
            repoPath: repoPath,
            selectedModel: selectedModel,
            selectedLevel: selectedLevel,
            selectedModelInstalled: selectedModelInstalled,
            serverHealthy: serverHealthy,
            ready: ready,
            busy: busy,
            errorCode: errorCode,
            errorMessage: errorMessage,
            messageCount: messages.length
        }
    }

    function _handleBootstrapEvent(line) {
        var raw = String(line || "").trim()
        if (!raw) return
        var obj
        try {
            obj = JSON.parse(raw)
        } catch (e) {
            _appendSetupLog(raw)
            return
        }
        var ev = obj.event || ""
        if (ev === "log") {
            var msg = String(obj.message || "").trim()
            if (msg) {
                _appendSetupLog(msg)
                statusMessage = msg
            }
        } else if (ev === "progress") {
            if (typeof obj.percent === "number") {
                setupProgress = Math.max(0, Math.min(1, obj.percent / 100.0))
                setupProgressLabel = (obj.message || (obj.stage || "Cloning")) + " (" + obj.percent.toFixed(0) + "%)"
                statusMessage = setupProgressLabel
            }
        } else if (ev === "result") {
            _bootstrapGotTerminal = true
            setupProgress = 1
            setupProgressLabel = "Clone complete (100%)"
            _appendSetupLog("[done] Tensey repository ready.")
        } else if (ev === "error") {
            _bootstrapGotTerminal = true
            errorCode = "CLI_INSTALL_FAILED"
            errorMessage = String(obj.message || "Tensey clone failed")
            statusMessage = errorMessage
            _appendSetupLog("[error] " + errorMessage)
            phase = "missing_cli"
        }
    }

    function _handleSetupEvent(line) {
        var raw = String(line || "").trim()
        if (!raw) return
        var obj
        try {
            obj = JSON.parse(raw)
        } catch (e) {
            _appendSetupLog(raw)
            return
        }
        var ev = obj.event || ""
        if (ev === "setup_step") {
            var msg = obj.message || ("Setup: " + (obj.step || ""))
            statusMessage = msg
            var tag = obj.status ? ("[" + obj.status + "] ") : "[step] "
            _appendSetupLog(tag + msg)
            if (obj.step === "download" && obj.status === "running") {
                _lastProgressLogBucket = -1
            }
        } else if (ev === "setup_progress") {
            var dlMb = typeof obj.downloaded_bytes === "number" ? (obj.downloaded_bytes / 1048576).toFixed(1) : ""
            var totMb = typeof obj.total_bytes === "number" && obj.total_bytes > 0 ? (obj.total_bytes / 1048576).toFixed(1) : ""
            if (typeof obj.percent === "number") {
                setupProgress = Math.max(0, Math.min(1, obj.percent / 100.0))
                setupProgressLabel = "Downloading " + (obj.model || "model")
                    + (dlMb && totMb ? (": " + dlMb + " / " + totMb + " MB") : "")
                    + " (" + obj.percent.toFixed(1) + "%)"
                statusMessage = setupProgressLabel
                var bucket = Math.floor(obj.percent / 10)
                if (bucket > _lastProgressLogBucket || obj.percent >= 100) {
                    _lastProgressLogBucket = bucket
                    _appendSetupLog("[download] " + setupProgressLabel)
                }
            } else {
                setupProgress = -1
                setupProgressLabel = "Downloading " + (obj.model || "model") + (dlMb ? (": " + dlMb + " MB") : "…")
                statusMessage = setupProgressLabel
            }
        } else if (ev === "result") {
            _setupGotTerminal = true
            if (setupProgress >= 0) {
                setupProgress = 1
                setupProgressLabel = "Setup complete (100%)"
            }
            _appendSetupLog("[done] Setup finished.")
            if (obj.doctor) {
                _applyDoctor(obj.doctor)
                _syncPhaseFromDoctor(obj.doctor)
            } else {
                _runDoctorInternal()
            }
            if (!AgentSettingsStore.anyBusy) AgentSettingsStore.reload()
        } else if (ev === "error") {
            _setupGotTerminal = true
            var err = obj.error || {}
            errorCode = err.code || "SETUP_FAILED"
            errorMessage = err.message || "Setup failed"
            statusMessage = errorMessage
            _appendSetupLog("[error] " + errorMessage)
            phase = "error"
        }
    }

    function _handleAskEvent(line) {
        if (_cancelledAsk || _activeAskSerial !== _serial) return
        var raw = String(line || "").trim()
        if (!raw) return
        var obj
        try {
            obj = JSON.parse(raw)
        } catch (e) {
            return
        }
        var ev = obj.event || ""
        if (ev === "start") {
            var tools = Array.isArray(obj.routed_tools) ? obj.routed_tools.join(", ") : ""
            statusMessage = tools ? ("Routed: " + tools) : "Thinking..."
        } else if (ev === "tool_start") {
            statusMessage = "Running tool: " + (obj.tool || "") + "..."
        } else if (ev === "tool_end") {
            statusMessage = "Tool " + (obj.tool || "") + (obj.ok ? " ok" : " error")
        } else if (ev === "server_starting") {
            statusMessage = "Starting llama-server (" + (obj.profile || "") + ")..."
        } else if (ev === "server_ready") {
            statusMessage = "llama-server ready"
        } else if (ev === "thinking") {
            statusMessage = "Thinking (step " + (obj.step || 1) + "/" + (obj.max_steps || 1) + ")..."
        } else if (ev === "result") {
            _askGotTerminal = true
            var meta = obj.meta || {}
            _appendMessage("assistant", obj.answer || "", {
                model: meta.model || selectedModel,
                level: meta.level || selectedLevel,
                meta: meta,
                toolCalls: Array.isArray(obj.tool_calls) ? obj.tool_calls : [],
                routedTools: Array.isArray(obj.routed_tools) ? obj.routed_tools : []
            })
            phase = "ready"
            statusMessage = "Done (" + (meta.total_time_s || 0) + "s)"
            _refreshDoctorQuietly()
        } else if (ev === "error") {
            _askGotTerminal = true
            var err = obj.error || {}
            errorCode = err.code || "INTERNAL_ERROR"
            errorMessage = err.message || "Tensey request failed"
            _appendMessage("error", errorMessage, { errorCode: errorCode })
            statusMessage = errorMessage
            phase = errorCode === "MISSING_MODEL" ? "needs_setup" : "ready"
        }
    }

    function _refreshDoctorQuietly() {
        if (!repoPath || doctorProc.running) return
        _activeDoctorSerial = ++_serial
        doctorProc.environment = _tenseyEnv()
        doctorProc.command = _tenseyCommand(["doctor"])
        doctorProc.running = true
    }

    property Connections agentSettingsSync: Connections {
        target: AgentSettingsStore
        function onEnvApplied(changedKeys) {
            if (!Array.isArray(changedKeys) || !changedKeys.length) return
            if (root.phase !== "running") {
                if (changedKeys.includes("model") && AgentSettingsStore.savedValues.env.model) {
                    root.selectedModel = AgentSettingsStore.savedValues.env.model
                }
                if (changedKeys.includes("level") && AgentSettingsStore.savedValues.env.level) {
                    root.selectedLevel = AgentSettingsStore.savedValues.env.level
                }
            }
            var runtimeKeys = ["storageDir", "llamaServer", "port", "threads", "maxTempC", "minAvailRamMb"]
            var affectsRuntime = changedKeys.some(function(k) { return runtimeKeys.includes(k) })
            if (affectsRuntime && root.repoPath && !root.busy) {
                if (root.serverHealthy) root.stopServer()
                else root.verify()
            } else if (root.phase === "ready") {
                root.statusMessage = "Ready (" + root.selectedModel + "/" + root.selectedLevel + ")"
            }
        }
        function onRepoChanged(operation, details) {
            if (!root.busy) root.verify()
        }
    }

    property Loader metricsLoader: Loader {
        active: !!root.repoPath && !AgentSettingsStore.repoBusy
            && UiState.activePanel === "agent" && !UiState.agentCloseRequested
        onActiveChanged: if (!active) root.liveMetrics = null
        sourceComponent: Process {
            Component.onCompleted: SysStats.acquire()
            Component.onDestruction: SysStats.release()
            command: ["python3", "-B", Env.binDir + "/hikai_agent_ctl.py", "metrics"]
            environment: root._tenseyEnv()
            running: true
            stdout: SplitParser {
                onRead: line => {
                    try {
                        root.liveMetrics = JSON.parse(line)
                    } catch (e) {
                        root.liveMetrics = null
                    }
                }
            }
            onExited: root.liveMetrics = null
        }
    }

    property Process cliProbeProc: Process {
        stdout: StdioCollector { id: probeStdout }
        stderr: StdioCollector { id: probeStderr }
        onExited: (exitCode, exitStatus) => {
            if (root._activeProbeSerial !== root._serial) return
            if (exitCode !== 0) {
                root.cliInstalled = false
                root.cliBin = ""
                root.repoPath = ""
                root.doctorData = null
                root.models = []
                root.phase = "error"
                root.errorCode = "AGENT_CTL_ERROR"
                root.errorMessage = probeStderr.text.trim() || ("Failed to inspect Tensey repository (exit " + exitCode + ")")
                root.statusMessage = root.errorMessage
                return
            }
            try {
                var parsed = JSON.parse(probeStdout.text.trim())
                var repo = parsed && parsed.status && parsed.status.repo ? parsed.status.repo : null
                root.repoDisplayPath = repo && repo.displayPath ? repo.displayPath : "~/.local/share/hakuspace/tensey"
                if (repo && repo.installed && repo.path) {
                    root.cliInstalled = true
                    root.repoPath = repo.path
                    root.cliBin = repo.wrapperPath || "python3 -m tensey"
                    root.statusMessage = "Verifying environment..."
                    root._runDoctorInternal()
                    return
                }
                root.cliInstalled = false
                root.cliBin = ""
                root.repoPath = ""
                root.doctorData = null
                root.models = []
                root.phase = "missing_cli"
                root.statusMessage = (repo && repo.warning) || ("Tensey repository not cloned at " + root.repoDisplayPath)
            } catch (e) {
                root.cliInstalled = false
                root.cliBin = ""
                root.repoPath = ""
                root.phase = "error"
                root.errorCode = "INVALID_AGENT_CTL_JSON"
                root.errorMessage = String(e)
                root.statusMessage = root.errorMessage
            }
        }
    }

    property Process doctorProc: Process {
        stdout: StdioCollector { id: doctorStdout }
        stderr: StdioCollector { id: doctorStderr }
        onExited: (exitCode, exitStatus) => {
            if (root._activeDoctorSerial !== root._serial) return
            var text = doctorStdout.text.trim()
            try {
                var parsed = JSON.parse(text)
                if (parsed && parsed.ok) {
                    root._applyDoctor(parsed)
                    if (root.phase === "checking" || root.phase === "needs_setup" || root.phase === "idle" || root.phase === "error") {
                        root._syncPhaseFromDoctor(parsed)
                    }
                    return
                }
                root.errorCode = parsed && parsed.error ? (parsed.error.code || "DOCTOR_ERROR") : "DOCTOR_ERROR"
                root.errorMessage = parsed && parsed.error ? (parsed.error.message || "Doctor check failed") : "Doctor check failed"
            } catch (e) {
                root.errorCode = "INVALID_DOCTOR_JSON"
                root.errorMessage = doctorStderr.text.trim() || ("Failed to parse doctor output (exit " + exitCode + ")")
            }
            if (root.phase === "checking") root.phase = "error"
            root.statusMessage = root.errorMessage
        }
    }

    property Process bootstrapProc: Process {
        stdout: SplitParser { onRead: line => root._handleBootstrapEvent(line) }
        stderr: SplitParser {
            onRead: line => {
                var text = String(line || "").trim()
                if (!text) return
                root._lastBootstrapStderr = text
                root._appendSetupLog("[stderr] " + text)
            }
        }
        onExited: (exitCode, exitStatus) => {
            if (root._activeBootstrapSerial !== root._serial) return
            if (exitCode === 0) {
                AgentSettingsStore.reload()
                root.phase = "checking"
                root.statusMessage = "Verifying installation..."
                root._activeProbeSerial = ++root._serial
                root.cliProbeProc.command = ["python3", Env.binDir + "/hikai_agent_ctl.py", "read"]
                root.cliProbeProc.running = true
            } else if (!root._bootstrapGotTerminal) {
                root.phase = "missing_cli"
                root.errorCode = "CLI_INSTALL_FAILED"
                root.errorMessage = root._lastBootstrapStderr || ("Tensey clone failed (exit " + exitCode + ")")
                root.statusMessage = root.errorMessage
                root._appendSetupLog("[error] " + root.errorMessage)
            }
        }
    }

    property Process setupProc: Process {
        stdout: SplitParser { onRead: line => root._handleSetupEvent(line) }
        stderr: SplitParser {
            onRead: line => {
                var text = String(line || "").trim()
                if (!text) return
                root._lastSetupStderr = text
                root._appendSetupLog("[stderr] " + text)
            }
        }
        onExited: (exitCode, exitStatus) => {
            if (root._activeSetupSerial !== root._serial) return
            if (!root._setupGotTerminal && root.phase === "setting_up") {
                if (exitCode === 0) {
                    root._appendSetupLog("[done] Setup exited cleanly; running doctor...")
                    root._runDoctorInternal()
                } else {
                    root.errorCode = "SETUP_FAILED"
                    root.errorMessage = root._lastSetupStderr || ("Setup exited with code " + exitCode)
                    root.statusMessage = root.errorMessage
                    root._appendSetupLog("[error] " + root.errorMessage)
                    root.phase = "error"
                }
            }
        }
    }

    property Process askProc: Process {
        stdout: SplitParser { onRead: line => root._handleAskEvent(line) }
        stderr: StdioCollector { id: askStderr }
        onExited: (exitCode, exitStatus) => {
            if (root._cancelledAsk) {
                root._cancelledAsk = false
                return
            }
            if (root._activeAskSerial !== root._serial) return
            if (!root._askGotTerminal && root.phase === "running") {
                root.errorCode = exitCode === 2 ? "HARDWARE_GUARD" : "INTERNAL_ERROR"
                root.errorMessage = askStderr.text.trim() || ("tensey exited unexpectedly (code " + exitCode + ")")
                root._appendMessage("error", root.errorMessage, { errorCode: root.errorCode })
                root.statusMessage = root.errorMessage
                root.phase = "ready"
            }
        }
    }

    property Process serverStopProc: Process {
        stdout: StdioCollector {}
        stderr: StdioCollector {}
        onExited: (exitCode, exitStatus) => {
            root._refreshDoctorQuietly()
            if (AgentSettingsStore.ready && !AgentSettingsStore.anyBusy) AgentSettingsStore.reload()
        }
    }
}
