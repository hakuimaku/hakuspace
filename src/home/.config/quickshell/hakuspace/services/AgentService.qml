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
    property string mode: "chat"
    readonly property ListModel chatMessages: ListModel { dynamicRoles: true }
    property var _agentMessages: []
    readonly property var agentMessages: _agentMessages
    readonly property int messageCount: mode === "chat" ? chatMessages.count : _agentMessages.length
    property string streamText: ""
    property string _streamBuffer: ""

    property Timer streamUpdate: Timer {
        interval: 32
        onTriggered: root.streamText = root._streamBuffer
    }
    readonly property bool _hasChatHistory: doctorData?.capabilities?.chat_conversations === true
    property string _conversationId: ""
    property int _conversationRevision: 0
    readonly property string conversationId: _conversationId
    readonly property bool chatHistoryAvailable: _hasChatHistory && !!repoPath
    readonly property bool chatTitlesAvailable: doctorData?.capabilities?.conversation_titles === true
    readonly property bool chatHistoryLoading: historyProc.running
    property var chatHistory: []
    property string chatHistoryError: ""
    property bool chatHistoryNeedsRefresh: true
    property int _historyVersion: 0
    property int _historyRequestVersion: 0
    property bool _openingConversation: false
    property bool _chatSelectionLoaded: false
    property string _conversationAction: ""
    property bool _conversationTimedOut: false
    property bool _historyTimedOut: false

    readonly property bool busy: phase === "checking" || phase === "installing_cli"
        || phase === "setting_up" || phase === "running" || conversationProc.running || _openingConversation
    readonly property bool ready: phase === "ready" || phase === "running"
    readonly property bool canSwitchMode: !busy && !askProc.running && !_cancelledAsk
    readonly property bool settingsQualification: /^[0-9a-f]{32}$/.test(Quickshell.env("HAKUSPACE_SETTINGS_QUALIFICATION") || "")
    property var settingsPreview: null
    property int settingsSeconds: 0
    property string _settingsPrompt: ""
    property var _settingsResult: null
    property var _settingsRecovery: null
    property real _settingsExpires: 0
    property bool _settingsDecided: false
    property bool _settingsCancelled: false
    property bool _settingsApproved: false
    property bool _settingsRecovering: false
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
    property int _animatedPromptId: 0
    property int _activeProbeSerial: 0
    property int _activeDoctorSerial: 0
    property int _activeBootstrapSerial: 0
    property int _activeSetupSerial: 0
    property int _activeAskSerial: 0
    property bool _bootstrapGotTerminal: false
    property bool _setupGotTerminal: false
    property var _askTerminal: null
    property bool _cancelledAsk: false
    property string _modelEnvOverride: ""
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
        const lastIndex = chatMessages.count - 1
        const tail = mode === "chat" && lastIndex >= 0 ? chatMessages.get(lastIndex).modelData : null
        const pending = tail?.streaming === true
        var entry = Object.assign({
            id: pending ? tail.id : ++_messageSeq,
            role: role,
            text: String(text || ""),
            model: selectedModel,
            level: selectedLevel,
            meta: null,
            toolCalls: [],
            routedTools: [],
            streaming: false,
            errorCode: "",
            errorDetails: null,
            termination: null,
            outcome: "",
            outcomeLabel: "",
            partial: false,
            processExitCode: null,
            processExitStatus: null
        }, extra || {})
        if (role === "user") _animatedPromptId = entry.id
        if (mode === "chat") {
            if (pending) {
                chatMessages.setProperty(lastIndex, "modelData", entry)
                streamUpdate.stop()
                _streamBuffer = ""
                streamText = ""
            } else {
                chatMessages.append({ modelData: entry })
            }
        } else {
            _agentMessages = _agentMessages.concat([entry])
        }
    }

    function takePromptAnimation(messageId) {
        if (messageId !== _animatedPromptId) return false
        _animatedPromptId = 0
        return true
    }

    function _applyDoctor(data) {
        if (!data || typeof data !== "object") return
        doctorData = data
        models = Array.isArray(data.models) ? data.models : []
        levels = Array.isArray(data.levels) && data.levels.length ? data.levels : ["low", "medium", "high"]
        if (data.defaults && (!_defaultsApplied || !activeModelInfo)) {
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
            if (mode === "chat") _runConversation("show")
        } else {
            phase = "needs_setup"
            statusMessage = "Setup required"
        }
    }

    function _tenseyCommand(args) {
        return ["python3", "-m", "tensey"].concat(args)
    }

    function _tenseyEnv() {
        var env = { PYTHONPATH: root.repoPath }
        if (_modelEnvOverride) env.TENSEY_MODEL = _modelEnvOverride
        return env
    }

    function _applyModelRegistry(registry) {
        _modelEnvOverride = registry?.status === "legacy" && registry.configuredSelector
            && registry.effectiveSelector !== registry.configuredSelector ? registry.effectiveSelector || "" : ""
    }

    function verify() {
        if (busy || AgentSettingsStore.repoBusy) return false
        chatHistoryNeedsRefresh = true
        _chatSelectionLoaded = false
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

    function openPanel() {
        if (canSwitchMode) mode = "chat"
        verify()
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
        if (!canSwitchMode || next === mode || (next !== "chat" && next !== "agent")) return
        mode = next
        if (mode === "chat" && !_chatSelectionLoaded) _runConversation("show")
    }

    function loadChatHistory() {
        if (mode !== "chat" || !ready || !chatHistoryAvailable || !chatHistoryNeedsRefresh
                || AgentSettingsStore.repoBusy || historyProc.running) return false
        chatHistoryError = ""
        chatHistoryNeedsRefresh = false
        _historyRequestVersion = _historyVersion
        _historyTimedOut = false
        historyProc.environment = _tenseyEnv()
        historyProc.command = _tenseyCommand(["conversation", "list"])
        historyProc.running = true
        return true
    }

    function openConversation(conversationId) {
        if (mode !== "chat" || !canSwitchMode || !conversationId) return false
        chatHistoryError = ""
        return _runConversation("use", conversationId)
    }

    function renameConversation(conversationId, title) {
        if (mode !== "chat" || !canSwitchMode || !chatTitlesAvailable || !conversationId || !title.trim()) return false
        chatHistoryError = ""
        return _runConversation("rename", conversationId, title.trim())
    }

    function deleteConversation(conversationId) {
        if (mode !== "chat" || !canSwitchMode || !conversationId) return false
        chatHistoryError = ""
        return _runConversation("delete", conversationId)
    }

    function _showConversationAfterMutation(conversationId) {
        _openingConversation = true
        Qt.callLater(() => {
            if (!root._runConversation("show", conversationId)) {
                root._openingConversation = false
                root.chatHistoryError = "Failed to load the current chat"
            }
        })
    }

    function _applyConversationTitle(conversationId, title) {
        ++_historyVersion
        chatHistoryNeedsRefresh = true
        const row = chatHistory.findIndex(entry => entry.conversation_id === conversationId)
        if (row >= 0) {
            const records = chatHistory.slice()
            records[row] = Object.assign({}, records[row], { title: title })
            chatHistory = records
        } else {
            chatHistory = [{ conversation_id: conversationId, title: title, turn_count: 0,
                first_prompt: "", updated_at: Date.now() / 1000 }].concat(chatHistory)
        }
    }

    function _runConversation(action, conversationId, title) {
        if (!chatHistoryAvailable || AgentSettingsStore.repoBusy || conversationProc.running) return false
        let args = ["conversation", action]
        if (conversationId) args.push(conversationId)
        if (action === "rename") args.push("--", title)
        const useWithTranscript = action === "use" && doctorData?.capabilities?.conversation_use_with_transcript === true
        if (action === "show" || useWithTranscript) args.push("--limit", "100")
        if (action === "use") _openingConversation = true
        _conversationTimedOut = false
        _conversationAction = action
        conversationProc.environment = _tenseyEnv()
        conversationProc.command = _tenseyCommand(args)
        conversationProc.running = true
        return true
    }

    function _restoreConversation(data) {
        _chatSelectionLoaded = true
        const conversationId = data.conversation_id || ""
        if (_conversationId === conversationId && _conversationRevision === data.revision) return
        const records = []
        for (const turn of data.turns) {
            const meta = turn.meta || {}
            records.push({ id: ++_messageSeq, role: "user", text: turn.prompt })
            records.push({
                id: ++_messageSeq, role: "assistant", text: turn.answer,
                model: meta.model, level: meta.level, meta: meta,
                toolCalls: [], routedTools: []
            })
        }
        chatMessages.clear()
        chatMessages.append(records.map(record => ({ modelData: record })))
        _conversationRevision = data.revision
        _conversationId = conversationId
    }

    function sendPrompt(text) {
        var trimmed = String(text || "").trim()
        if (!trimmed || !canSwitchMode || AgentSettingsStore.repoBusy || !repoPath || !ready || !selectedModelInstalled) return false
        _activeAskSerial = ++_serial
        _askTerminal = null
        _cancelledAsk = false
        errorCode = ""
        errorMessage = ""
        phase = "running"
        statusMessage = "Starting " + selectedModel + "/" + selectedLevel + "..."
        _appendMessage("user", trimmed)
        if (mode === "agent" && settingsQualification) {
            _settingsPrompt = trimmed
            _settingsResult = null
            _settingsRecovery = null
            _settingsDecided = false
            _settingsCancelled = false
            _settingsApproved = false
            _settingsRecovering = false
            _startSettingsProcess(["--", trimmed])
        } else {
            _startAsk(trimmed)
        }
        return true
    }

    function _startAsk(trimmed) {
        askProc.environment = _tenseyEnv()
        var args = [
            "--model", selectedModel,
            "--level", selectedLevel,
            "ask",
            "--stream", "jsonl"
        ]
        if (mode === "chat") {
            args.push("--chat")
            if (_hasChatHistory) args.push("--conversation", _conversationId || "current")
        }
        args.push("--", trimmed)
        askProc.command = _tenseyCommand(args)
        askProc.running = true
    }

    function _startSettingsProcess(args) {
        settingsProc.environment = _tenseyEnv()
        settingsProc.command = ["/usr/bin/python3", "-B", "-s", "-m", "tensey",
                                "--model", selectedModel, "--level", selectedLevel, "settings-confirmation"].concat(args)
        settingsProc.running = true
        settingsWatchdog.restart()
    }

    function _handleSettingsFrame(line) {
        if (_activeAskSerial !== _serial || _settingsResult || line.length > 4096) return
        let frame
        try { frame = JSON.parse(line) } catch (error) { return }
        if (!frame || frame.confirmation_version !== 1) return
        if (frame.event === "result" && typeof frame.answer === "string" && frame.answer.length <= 512) {
            _settingsResult = frame
        } else if (frame.event === "not_applicable" && !_settingsRecovery && !_settingsRecovering) {
            _settingsResult = frame
        } else if (frame.event === "preview" && !_settingsRecovery && !_settingsRecovering
                   && /^[0-9a-f]{32}$/.test(frame.operation) && /^[0-9a-f]{32}$/.test(frame.client)
                   && (/^shell\.sound\.(volume|hover|controls|system|panels)$/.test(frame.setting)
                       || /^shell\.(topbar\.(clock|windowTitle)|dock\.(showTrash|showDevices))$/.test(frame.setting)
                       || frame.setting === "shell.appearance.baseRadius" || frame.setting === "shell.roundedScreen.radius"
                       || typeof frame.setting === "string" && frame.setting.startsWith("shell.") && ChromeSettingsState.visualKeys.includes(frame.setting.slice(6)))
                   && typeof frame.label === "string" && frame.label.length <= 80
                   && typeof frame.dependency === "string" && frame.dependency.length <= 80
                   && frame.eligible === true && frame.conflict === false
                   && typeof frame.unrelated_draft === "boolean"
                   && Number.isInteger(frame.expires_in_ms) && frame.expires_in_ms > 0 && frame.expires_in_ms <= 30000) {
            const volume = frame.setting === "shell.sound.volume"
            const geometry = frame.setting === "shell.appearance.baseRadius" || frame.setting === "shell.roundedScreen.radius"
            const valid = value => volume || geometry ? Number.isSafeInteger(value) && value >= 0 : typeof value === "boolean"
            const supportsVisual = ChromeSettingsState.visualKeys.includes(frame.setting.slice(6))
            if (supportsVisual) {
                const members = frame.setting === "shell.chrome.hakuMenuTabStyle" ? ["underline", "pill"] : null
                const max = frame.setting === "shell.dock.hoverLift" ? 48 : 100
                const unit = members ? "" : max === 48 ? " px" : "%"
                const constraints = frame.constraints
                if (!constraints || frame.unit !== unit) return
                if (members) {
                    if (Object.keys(constraints).length !== 1 || JSON.stringify(constraints.values) !== JSON.stringify(members)
                            || !members.includes(frame.current) || !members.includes(frame.target)) return
                } else if (Object.keys(constraints).length !== 3 || constraints.minimum !== 0 || constraints.maximum !== max
                        || constraints.quantum !== 1 || ![frame.current, frame.target].every(value =>
                            Number.isSafeInteger(value) && value >= 0 && value <= max)) return
            } else {
                if (!valid(frame.current) || !valid(frame.target) || frame.unit !== (geometry ? " px" : volume ? "%" : "")) return
                if (volume && (frame.current > 100 || frame.target > 100)) return
            }
            _settingsRecovery = {operation: frame.operation, client: frame.client}
            _settingsExpires = Date.now() + frame.expires_in_ms
            settingsSeconds = Math.ceil(frame.expires_in_ms / 1000)
            const preview = Object.assign({}, frame)
            delete preview.client
            settingsPreview = preview
            if (_settingsCancelled) respondToSettings(frame.operation, false)
            else statusMessage = "Settings confirmation required"
        }
    }

    function respondToSettings(operation, approve, expired) {
        if (!_settingsRecovery || _settingsRecovery.operation !== operation || _settingsDecided || !settingsProc.running) return false
        if (approve && (_settingsCancelled || Date.now() >= _settingsExpires)) return false
        _settingsDecided = true
        _settingsApproved = approve
        settingsPreview = null
        settingsProc.write(JSON.stringify({operation: operation, decision: approve ? "approve" : expired ? "expire" : "decline"}) + "\n")
        statusMessage = approve ? "Checking settings result…" : "Cancelling settings preview…"
        return true
    }

    function cancelSettings() {
        if (!settingsProc.running || _settingsDecided || _settingsRecovering) return false
        _settingsCancelled = true
        if (settingsPreview) respondToSettings(settingsPreview.operation, false)
        return true
    }

    function _finishSettings(exitCode, exitStatus) {
        settingsWatchdog.stop()
        settingsPreview = null
        const response = exitCode === 0 && exitStatus === 0 ? _settingsResult : null
        if (_settingsApproved && !response && !_settingsRecovering && _settingsRecovery) {
            _settingsResult = null
            _settingsRecovering = true
            Qt.callLater(() => root._startSettingsProcess(["--recover"]))
            return
        }
        const prompt = _settingsPrompt
        const cancelled = _settingsCancelled
        const approved = _settingsApproved
        _settingsPrompt = ""
        _settingsRecovery = null
        _settingsResult = null
        _settingsDecided = false
        _settingsCancelled = false
        _settingsApproved = false
        _settingsRecovering = false
        if (response?.event === "not_applicable" && !cancelled) {
            _startAsk(prompt)
            return
        }
        const answer = response?.event === "result" ? response.answer : approved
            ? "The Hikai change has an unknown outcome." : cancelled
            ? "The Hikai change was cancelled before publication." : "Hikai Settings confirmation is unavailable."
        _appendMessage("assistant", answer)
        phase = "ready"
        statusMessage = answer
    }

    function cancel() {
        if (settingsProc.running || _settingsRecovering) return cancelSettings()
        if (phase === "running" && askProc.running) {
            if (_askTerminal) return false
            _cancelledAsk = true
            askProc.running = false
            phase = "ready"
            statusMessage = "Cancelled"
            _appendMessage("error", "Request cancelled by user.", {
                errorCode: "CANCELLED", outcome: "cancelled", outcomeLabel: "Cancelled"
            })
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
        if (!canSwitchMode) return
        if (mode === "chat") {
            if (_hasChatHistory) _runConversation("new")
            else chatMessages.clear()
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
            messageCount: messageCount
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
        if (_cancelledAsk || _askTerminal || _activeAskSerial !== _serial) return
        var raw = String(line || "").trim()
        if (!raw) return
        var obj
        try {
            obj = JSON.parse(raw)
        } catch (e) {
            return
        }
        if (!obj || obj.api_version !== "1") return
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
        } else if (ev === "conversation_title" && mode === "chat" && obj.conversation_id && obj.title) {
            if (!_conversationId) _conversationId = obj.conversation_id
            _applyConversationTitle(obj.conversation_id, obj.title)
        } else if (ev === "answer_delta" && mode === "chat" && typeof obj.text === "string" && obj.text.length) {
            if (!_streamBuffer.length) {
                _appendMessage("assistant", "", { streaming: true })
                statusMessage = "Generating…"
            }
            _streamBuffer += obj.text
            if (!streamUpdate.running) streamUpdate.start()
        } else if (ev === "result" && obj.ok === true && typeof obj.answer === "string") {
            _askTerminal = obj
        } else if (ev === "error" && obj.ok === false && typeof obj.error?.code === "string"
                   && obj.error.code.length && typeof obj.error.message === "string") {
            _askTerminal = obj
        }
    }

    function _finishAsk(exitCode, exitStatus, stderr) {
        const terminal = _askTerminal
        const normalExit = exitStatus === 0
        if (terminal?.event === "result") {
            const meta = terminal.meta || {}
            const rawTermination = terminal.termination
            const termination = rawTermination && typeof rawTermination === "object"
                && !Array.isArray(rawTermination) ? rawTermination : null
            const completed = normalExit && exitCode === 0 && rawTermination === undefined
            const partial = !!termination && typeof termination.code === "string"
                && termination.code.length > 0 && Number.isInteger(termination.exit_status) && termination.exit_status !== 0
            const matched = normalExit && partial && termination.exit_status === exitCode
            const cancelled = matched && exitCode === 130 && termination.code === "CANCELLED"
            const outcome = completed ? "completed" : cancelled ? "cancelled" : matched ? "partial" : "interrupted"
            const label = completed ? "" : cancelled ? "Cancelled · partial result"
                : matched ? "Partial result" : partial ? "Interrupted · partial result" : "Interrupted"
            _appendMessage("assistant", terminal.answer, {
                model: meta.model || selectedModel,
                level: meta.level || selectedLevel,
                meta: meta,
                toolCalls: Array.isArray(terminal.tool_calls) ? terminal.tool_calls : [],
                routedTools: Array.isArray(terminal.routed_tools) ? terminal.routed_tools : [],
                outcome: outcome,
                outcomeLabel: label,
                partial: partial,
                termination: termination,
                errorCode: termination?.code || "",
                processExitCode: exitCode,
                processExitStatus: exitStatus
            })
            phase = "ready"
            statusMessage = completed ? "Done (" + (meta.total_time_s || 0) + "s)" : label
            if (!completed) return
            if (mode === "chat" && terminal.conversation_id) {
                chatHistoryNeedsRefresh = true
                if ((_conversationId && _conversationId !== terminal.conversation_id)
                        || _conversationRevision + 1 !== terminal.conversation_revision) {
                    _runConversation("show", terminal.conversation_id)
                } else {
                    _conversationId = terminal.conversation_id
                    _conversationRevision = terminal.conversation_revision
                }
            }
            _refreshDoctorQuietly()
            return
        }
        const err = terminal?.error
        const details = err?.details && typeof err.details === "object" && !Array.isArray(err.details)
            ? err.details : null
        const cancelled = normalExit && exitCode === 130 && err?.code === "CANCELLED"
        const interrupted = cancelled || !normalExit || details?.client_transport_closed !== undefined
        const outcome = cancelled ? "cancelled" : interrupted ? "interrupted" : "failed"
        const label = cancelled ? "Cancelled" : interrupted ? "Interrupted" : "Error"
        errorCode = err?.code || (exitCode === 2 ? "HARDWARE_GUARD" : "INTERNAL_ERROR")
        errorMessage = err?.message || stderr || ("Tensey exited without a valid terminal event (code " + exitCode + ")")
        _appendMessage("error", errorMessage, {
            errorCode: errorCode,
            errorDetails: details,
            toolCalls: Array.isArray(details?.tool_calls) ? details.tool_calls : [],
            outcome: outcome,
            outcomeLabel: label,
            processExitCode: exitCode,
            processExitStatus: exitStatus
        })
        statusMessage = errorMessage
        phase = errorCode === "MISSING_MODEL" ? "needs_setup" : "ready"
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
                    root._applyModelRegistry(AgentSettingsStore.modelRegistry)
                    root.selectedModel = AgentSettingsStore.modelRegistry?.effectiveSelector
                        || AgentSettingsStore.savedValues.env.model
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
                    if (root.repoPath !== repo.path) root._defaultsApplied = false
                    root.cliInstalled = true
                    root.repoPath = repo.path
                    root._applyModelRegistry(parsed.status.modelRegistry)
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
            root._finishAsk(exitCode, exitStatus, askStderr.text.trim())
        }
    }

    property Process settingsProc: Process {
        stdinEnabled: true
        stdout: SplitParser { onRead: line => root._handleSettingsFrame(line) }
        onStarted: if (root._settingsRecovering && root._settingsRecovery) write(JSON.stringify(root._settingsRecovery) + "\n")
        onExited: (exitCode, exitStatus) => root._finishSettings(exitCode, exitStatus)
    }
    property Timer settingsWatchdog: Timer { interval: 45000; onTriggered: settingsProc.running = false }
    property Timer settingsCountdown: Timer {
        interval: 200
        repeat: true
        running: !!root.settingsPreview
        onTriggered: {
            root.settingsSeconds = Math.max(0, Math.ceil((root._settingsExpires - Date.now()) / 1000))
            if (root.settingsSeconds === 0) root.respondToSettings(root.settingsPreview.operation, false, true)
        }
    }

    property Process conversationProc: Process {
        stdout: StdioCollector { id: conversationStdout }
        stderr: StdioCollector { id: conversationStderr }
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0 && !root._conversationTimedOut) {
                try {
                    const data = JSON.parse(conversationStdout.text)
                    if (data.ok) {
                        if (Array.isArray(data.turns) && Number.isInteger(data.revision)) {
                            root._restoreConversation(data)
                            root._openingConversation = false
                            if (root._conversationAction === "new") root.chatHistoryNeedsRefresh = true
                            return
                        }
                        if (root._conversationAction === "use" && data.conversation_id) {
                            root._showConversationAfterMutation(data.conversation_id)
                            return
                        }
                        if (root._conversationAction === "rename" && data.conversation_id && data.title) {
                            root._applyConversationTitle(data.conversation_id, data.title)
                            return
                        }
                        if (root._conversationAction === "delete" && data.conversation_id) {
                            ++root._historyVersion
                            root.chatHistory = root.chatHistory.filter(entry => entry.conversation_id !== data.conversation_id)
                            if (root.conversationId === data.conversation_id) {
                                root._restoreConversation({ conversation_id: null, revision: 0, turns: [] })
                                root._showConversationAfterMutation()
                            }
                            root.chatHistoryNeedsRefresh = true
                            return
                        }
                    }
                } catch (e) {}
            }
            const message = root._conversationTimedOut ? "Chat operation timed out"
                : conversationStderr.text.trim() || "Failed to load chat history"
            if (root._openingConversation || root._conversationAction === "rename" || root._conversationAction === "delete") {
                root._openingConversation = false
                root.chatHistoryError = message
                return
            }
            root.statusMessage = message
            root._appendMessage("error", message, { errorCode: "CHAT_HISTORY_ERROR" })
        }
    }

    property Process historyProc: Process {
        stdout: StdioCollector { id: historyStdout }
        stderr: StdioCollector { id: historyStderr }
        onExited: (exitCode, exitStatus) => {
            if (root._historyRequestVersion !== root._historyVersion) return
            if (exitCode === 0 && !root._historyTimedOut) {
                try {
                    const data = JSON.parse(historyStdout.text)
                    if (data.ok && Array.isArray(data.conversations)) {
                        root.chatHistory = data.conversations.map(entry => Object.assign({ title: "", first_prompt: "" }, entry))
                        return
                    }
                } catch (e) {}
            }
            root.chatHistoryError = root._historyTimedOut ? "Loading saved chats timed out"
                : historyStderr.text.trim() || "Failed to load saved chats"
        }
    }

    property Timer conversationTimeout: Timer {
        interval: 8000
        running: conversationProc.running
        onTriggered: {
            root._conversationTimedOut = true
            root.conversationProc.running = false
        }
    }

    property Timer historyTimeout: Timer {
        interval: 8000
        running: historyProc.running
        onTriggered: {
            root._historyTimedOut = true
            root.historyProc.running = false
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
