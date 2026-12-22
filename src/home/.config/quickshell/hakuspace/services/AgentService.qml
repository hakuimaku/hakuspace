pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root
    readonly property string checkout: {
        const data = Quickshell.env("XDG_DATA_HOME") || ""
        return (data.startsWith("/") ? data : Quickshell.env("HOME") + "/.local/share") + "/hakuspace/tensey-agent"
    }
    readonly property var cli: ["env", "--", "python3", "-I", "-B", checkout + "/src/tensey_agent"]
    property string sourceState: ""
    readonly property bool unavailable: sourceState === "missing" || sourceState === "invalid"
    readonly property string setupHint: sourceState === "missing" ? "Clone Tensey Agent in Settings to use local chat."
        : "Could not run Tensey Agent. Check Python 3.12+ and update the source in Settings."
    readonly property Process checkSource: Process {
        command: ["test", "-e", root.checkout]
        onExited: code => root.sourceState = code === 0 ? "invalid" : "missing"
    }
    property var runtime: ({})
    property string error: ""
    property string operation: ""
    readonly property bool busy: operation !== ""
    readonly property bool asking: operation === "ask"
    property bool cancelling: false
    property var conversationId: null
    property string conversationName: ""
    property var conversations: []
    property var memories: []
    property var memoryCapacity: null
    property string memoryCapacityError: ""
    readonly property ListModel messages: ListModel { dynamicRoles: true }
    property string content: ""
    property string reasoning: ""
    property var usage: null
    property string finishReason: ""
    property bool historySaved: false
    property bool animateNextPrompt: false
    property bool started: false
    property var terminal: null
    property string streamError: ""

    function status() {
        return {runtime: runtime, operation: operation, conversationId: conversationId,
                historySaved: historySaved, finishReason: finishReason, usage: usage, error: error}
    }

    // Preserve integer literals beyond JavaScript's safe range in management results.
    function parseManagement(text) {
        return JSON.parse(text.replace(/"(?:[^"\\]|\\.)*"|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?/g,
            token => /^-?\d{16,}$/.test(token) && !Number.isSafeInteger(Number(token))
                ? JSON.stringify(token) : token))
    }

    function validError(value, code) {
        return code !== 0 && typeof value?.code === "string" && typeof value.message === "string"
            && value.exit_code === code
    }

    // Each command owns its stdin and output collector until the CLI exits.
    readonly property Component commandFactory: Component {
        Process {
            id: process
            required property var args
            required property string input
            required property var complete
            readonly property bool config: args[0] === "config"
            command: root.cli.concat(config ? args : ["--json"].concat(args))
            stdinEnabled: input.length > 0
            onStarted: {
                if (input.length) {
                    write(input)
                    stdinEnabled = false
                }
            }
            stdout: StdioCollector { id: output }
            stderr: StdioCollector { id: diagnostics }
            onExited: (code, exitStatus) => {
                let pack = null
                try {
                    const preciseIntegers = config || (args[0] === "memory" && args[1] === "status")
                    pack = preciseIntegers ? root.parseManagement(output.text) : JSON.parse(output.text)
                } catch (_) {}
                const valid = exitStatus === 0 && pack?.version === 1
                if (valid) root.sourceState = "ready"
                else if (!root.checkSource.running) root.checkSource.running = true
                if (valid && code === 0 && pack.ok === true && pack.data && typeof pack.data === "object")
                    complete(pack.data, null)
                else if (valid && pack.ok === false && root.validError(pack.error, code))
                    complete(null, pack.error)
                else
                    complete(null, {message: diagnostics.text.trim() || "Missing or invalid Tensey Agent v1 response."})
                destroy()
            }
        }
    }

    function request(args, input, complete) {
        const job = commandFactory.createObject(root, {args, input, complete})
        job.running = true
    }

    function appendMessage(role, text, reasoning = "", notice = "") {
        messages.append({role, text, reasoning, notice})
    }

    function fail(problem) {
        error = (problem.code ? problem.code + " · " : "") + problem.message
        if (asking || operation === "show") appendMessage("error", "", "", problem.message)
        if (problem.code === "restart_required") runtime = {state: "restart required"}
        operation = ""
    }

    // Settings may finish saving while an inference or runtime operation holds the CLI lock.
    property bool statusPending: false
    onBusyChanged: if (!busy && statusPending) Qt.callLater(refreshStatus)

    function refreshStatus() {
        statusPending = busy
        if (!busy) manage("status")
    }

    function manage(action) {
        if (busy) return
        operation = action
        error = ""
        request([action], "", (data, problem) => {
            if (problem) {
                runtime = ({})
                fail(problem)
                return
            }
            runtime = data
            operation = ""
        })
    }
    function openPanel() { manage("status") }
    function verify() { manage("doctor") }

    function clearResult() {
        finishReason = ""
        usage = null
        historySaved = false
        content = ""
        reasoning = ""
    }

    function select(id, name, turns) {
        clearResult()
        animateNextPrompt = false
        messages.clear()
        conversationId = id
        conversationName = name
        for (const turn of turns) {
            appendMessage("user", turn.user)
            appendMessage("assistant", turn.assistant)
        }
    }

    function newConversation() {
        if (!busy) {
            error = ""
            select(null, "", [])
        }
    }

    function refreshMemoryCapacity() {
        if (busy) return
        operation = "memory status"
        memoryCapacity = null
        memoryCapacityError = ""
        request(["memory", "status"], "", (data, problem) => {
            const count = value => typeof value === "string" ? /^[1-9]\d*$/.test(value)
                : Number.isSafeInteger(value) && value >= 0
            if (data && typeof data.enabled === "boolean" && count(data.entries)
                    && count(data.budget_tokens) && data.budget_tokens > 0
                    && (data.status === "unavailable"
                        ? data.used_tokens === null && data.remaining_tokens === null
                            && data.over_budget_tokens === null && typeof data.reason === "string"
                        : ["ready", "over_budget"].includes(data.status)
                            && count(data.used_tokens) && count(data.remaining_tokens)
                            && count(data.over_budget_tokens))) {
                memoryCapacity = data
            } else {
                memoryCapacityError = problem?.code === "invalid_request"
                    ? "Update Tensey Agent to see token capacity."
                    : "Token capacity unavailable."
            }
            operation = ""
        })
    }

    function records(kind, action, id, text) {
        if (busy) return
        const args = [kind, action]
        if (id !== null && id !== undefined) args.push(String(id))
        if (text !== undefined) args.push("--", text)
        if (kind === "memory" && action === "list") {
            memoryCapacity = null
            memoryCapacityError = ""
        }
        operation = action
        error = ""
        request(args, "", (data, problem) => {
            if (problem) { fail(problem); return }
            operation = ""
            if (action === "list") {
                if (kind === "conversation") conversations = data.conversations
                else {
                    memories = data.memories
                    refreshMemoryCapacity()
                }
            } else if (action === "show") {
                select(data.id, data.name, data.turns)
            } else {
                if (kind === "conversation" && id === conversationId) {
                    if (action === "rename") conversationName = data.name
                    if (action === "delete") newConversation()
                }
                records(kind, "list")
            }
        })
    }

    function sendPrompt(prompt) {
        if (busy || AgentSettingsStore.saving || unavailable || !prompt.trim()) return false
        operation = "ask"
        error = ""
        cancelling = false
        started = false
        terminal = null
        streamError = ""
        clearResult()
        request(["config", "get"], "", (data, problem) => {
            if (problem) { fail(problem); return }
            if (cancelling) { cancelledBeforeStart(prompt); return }
            if (typeof data.values?.history?.enabled !== "boolean") {
                fail({message: "Missing history setting."})
            } else if (!data.values.history.enabled) {
                select(null, "", [])
                beginStream(prompt)
            } else if (conversationId !== null) {
                beginStream(prompt)
            } else {
                request(["conversation", "create"], "", (created, issue) => {
                    if (issue) { fail(issue); return }
                    if (!Number.isSafeInteger(created.id) || created.id <= 0) {
                        fail({message: "Invalid conversation ID."})
                        return
                    }
                    select(created.id, "", [])
                    if (cancelling) cancelledBeforeStart(prompt)
                    else beginStream(prompt)
                })
            }
        })
        return true
    }

    function cancelledBeforeStart(prompt) {
        cancelling = false
        operation = ""
        appendMessage("user", prompt)
        appendMessage("assistant", "", "", "Cancelled")
    }

    function takePromptAnimation(index) {
        if (!animateNextPrompt || index !== messages.count - 1) return false
        animateNextPrompt = false
        return true
    }

    function beginStream(prompt) {
        animateNextPrompt = true
        appendMessage("user", prompt)
        const args = cli.concat(["ask", "--jsonl", "--stdin"])
        if (conversationId !== null) args.push("--conversation", String(conversationId))
        stream.prompt = prompt
        stream.stdinEnabled = true
        stream.exec(args)
    }

    function cancel() {
        if (!asking || cancelling || terminal) return
        cancelling = true
        if (started) stream.signal(15)
    }

    function receive(line) {
        if (streamError) return
        let frame = null
        try { frame = JSON.parse(line) } catch (_) {}
        if (!terminal && frame?.version === 1) {
            if (frame.event === "start" && !started && frame.conversation_id === conversationId) {
                started = true
                if (cancelling) stream.signal(15)
                return
            }
            if (started && frame.event === "delta" && typeof frame.text === "string") {
                if (frame.channel === "content") { content += frame.text; return }
                if (frame.channel === "reasoning") { reasoning += frame.text; return }
            }
            if ((started && frame.event === "done") || frame.event === "error" || frame.event === "cancelled") {
                terminal = frame
                return
            }
        }
        streamError = "Invalid Tensey Agent v1 stream."
        stream.signal(15)
    }

    function validUsage(counts) {
        return counts === null || (counts && ["input_tokens", "output_tokens", "total_tokens"].every(
            key => counts[key] === null || (Number.isSafeInteger(counts[key]) && counts[key] >= 0)))
    }

    function memoryNotice(memory) {
        switch (memory?.status) {
        case "used":
            return Number.isInteger(memory.used_tokens) && memory.used_tokens >= 0
                ? "Shared profile included · " + memory.used_tokens + " tokens" : ""
        case "over_budget": return "Shared profile skipped · over token budget"
        case "insufficient_context": return "Shared profile skipped · insufficient context"
        case "unavailable": return "Shared profile skipped · token count unavailable"
        default: return ""
        }
    }

    function finish(code, exitStatus, diagnostics) {
        animateNextPrompt = false
        const result = terminal
        if (!streamError && exitStatus === 0 && code === 0 && result?.event === "done"
                && ["stop", "length"].includes(result.finish_reason)
                && typeof result.history_saved === "boolean" && validUsage(result.usage)
                && (!result.history_saved || (conversationId !== null && result.finish_reason === "stop"))) {
            finishReason = result.finish_reason
            usage = result.usage
            historySaved = result.history_saved === true
            const notice = [finishReason === "length" ? "Output limit reached" : "", memoryNotice(result.memory)]
            appendMessage("assistant", content, reasoning, notice.filter(Boolean).join("\n"))
            runtime = {state: "ready"}
        } else if (!streamError && exitStatus === 0 && result?.history_saved === false
                && validError(result.error, code)
                && result.event === (result.error.code === "cancelled" ? "cancelled" : "error")) {
            if (result.event === "cancelled") {
                // Keep partial output in this view only. It is not a committed conversation turn.
                appendMessage("assistant", content, reasoning, "Cancelled")
            } else {
                fail(result.error)
            }
        } else {
            fail({message: streamError || diagnostics || "Interrupted response. No valid terminal event."})
        }
        content = ""
        reasoning = ""
        terminal = null
        started = false
        cancelling = false
        operation = ""
    }

    readonly property Process stream: Process {
        property string prompt: ""
        onStarted: {
            write(prompt)
            prompt = ""
            stdinEnabled = false
        }
        stdout: SplitParser { onRead: line => root.receive(line) }
        stderr: StdioCollector { id: streamDiagnostics }
        onExited: (code, exitStatus) => root.finish(code, exitStatus, streamDiagnostics.text.trim())
    }
}
