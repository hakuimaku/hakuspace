pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root
    property var fields: ({})
    property var values: ({})
    property var changes: ({})
    // Slider ranges belong to the UI session, outside the configuration payload.
    property var sliderMaxima: ({})
    property string revision: ""
    property string error: ""
    property bool saved: false
    readonly property string notice: dirty ? "Unsaved changes" : !saved ? ""
        : AgentService.runtime.state === "restart required" ? "Saved. Restart required." : "Saved."
    property bool conflict: false
    property bool loading: false
    property bool saving: false
    property bool canReclone: false
    property string checkoutError: ""
    property string checkoutNotice: ""
    property var llmTargets: []
    property bool installWithDefaultLlm: true
    property bool _chainLlmInstall: false
    property bool llmChecked: false
    property bool llmReady: false
    property bool llmModelExists: false
    property bool llmServerExists: false
    property string llmProgressText: ""
    property int llmProgressPercent: 0
    property bool cancellingLlm: false
    readonly property bool installingLlm: AgentService.operation === "install-llm"
    readonly property bool updating: ["clone", "update", "reclone", "delete", "delete-llm", "install-llm"].includes(AgentService.operation)
    readonly property bool anyBusy: loading || saving || updating
    readonly property bool ready: revision !== "" && !loading && !AgentService.unavailable
    readonly property bool dirty: Object.keys(changes).length > 0
    readonly property var contextFields: [
        "runtime.ctx_size", "inference.max_tokens", "history.max_context_tokens", "memory.max_context_tokens"
    ]
    readonly property bool valid: ready && !conflict
    readonly property bool contextDraftValid: {
        const edited = contextFields.some(path => {
            const [section, key] = path.split(".")
            return changes[section]?.[key] !== undefined
        })
        if (!edited) return true
        const [total, output, history, memory] = contextFields.map(path => {
            const [section, key] = path.split(".")
            return Number(read(section, key))
        })
        return [total, output, history, memory].every(value => Number.isSafeInteger(value) && value > 0)
            && output + history + memory < total
    }

    readonly property bool canApply: dirty && valid && contextDraftValid && !anyBusy

    function installAgent(withDefaultLlm) {
        if (anyBusy || AgentService.busy || dirty) return
        _chainLlmInstall = withDefaultLlm === true
        checkout("clone")
    }

    function checkout(action) {
        if (anyBusy || AgentService.busy || dirty || (action === "reclone" && !canReclone)) return
        // Update and reclone only touch the Tensey Agent git checkout, never the LLM.
        if (action !== "clone") _chainLlmInstall = false
        AgentService.operation = action
        checkoutError = ""
        checkoutNotice = ""
        canReclone = false
        if (action === "clone") llmTargets = []
        const run = () => checkoutJob.exec(["bash", Quickshell.shellPath("services/agent-repo.sh"),
                                            action, AgentService.checkout])
        if (AgentService.sourceState !== "ready") {
            run()
            return
        }
        AgentService.request(["status"], "", (data, issue) => {
            if (!issue && data.state === "stopped") run()
            else {
                checkoutError = "Stop the runtime before updating. " + (issue?.message || "")
                AgentService.operation = ""
            }
        })
    }

    function checkLlmStatus() {
        if (llmCheckJob.running) return
        llmCheckJob.exec(["bash", Quickshell.shellPath("services/agent-repo.sh"), "check-llm"])
    }

    function installLlm() {
        if (anyBusy || AgentService.busy) return
        AgentService.operation = "install-llm"
        checkoutError = ""
        checkoutNotice = ""
        llmProgressText = "Preparing default LLM download…"
        llmProgressPercent = 0
        cancellingLlm = false
        llmJob.exec(["bash", Quickshell.shellPath("services/agent-repo.sh"), "install-llm"])
    }

    function cancelLlmInstall() {
        if (!installingLlm || cancellingLlm || !llmJob.running) return
        cancellingLlm = true
        llmProgressText = "Cancelling download…"
        llmJob.signal(15)
    }

    function deleteAgent() {
        if (anyBusy || AgentService.busy) return
        _chainLlmInstall = false
        AgentService.operation = "delete"
        checkoutError = ""
        checkoutNotice = ""
        canReclone = false
        error = ""
        saved = false
        checkoutJob.exec(["bash", Quickshell.shellPath("services/agent-repo.sh"),
                          "delete", AgentService.checkout])
    }

    function deleteLlm() {
        if (anyBusy || AgentService.busy || !llmTargets.length) return
        AgentService.operation = "delete-llm"
        checkoutError = ""
        checkoutNotice = ""
        const paths = llmTargets.map(item => item.path).filter(Boolean)
        if (!paths.length) {
            AgentService.operation = ""
            return
        }
        checkoutJob.exec(["bash", Quickshell.shellPath("services/agent-repo.sh"),
                          "delete-llm"].concat(paths))
    }

    readonly property Process llmCheckJob: Process {
        stdout: StdioCollector { id: llmCheckOut }
        onExited: (code, status) => {
            if (status !== 0 || code !== 0) return
            try {
                const info = JSON.parse(llmCheckOut.text)
                root.llmModelExists = info.model_exists === true
                root.llmServerExists = info.server_exists === true
                root.llmReady = info.ready === true
                root.llmChecked = true
            } catch (_) {}
        }
    }

    readonly property Process llmJob: Process {
        property string doneMessage: ""
        stdout: SplitParser {
            onRead: line => {
                try {
                    const frame = JSON.parse(line)
                    if (frame.event === "progress") {
                        root.llmProgressText = frame.message || ""
                        root.llmProgressPercent = Number.isFinite(frame.percent) ? frame.percent : 0
                    } else if (frame.event === "done") {
                        llmJob.doneMessage = frame.message || "Default LLM installed."
                        root.llmProgressPercent = 100
                    }
                } catch (_) {}
            }
        }
        stderr: StdioCollector { id: llmDiagnostics }
        onExited: (code, status) => {
            const wasCancelled = root.cancellingLlm || code === 130
            root.cancellingLlm = false
            root.llmProgressText = ""
            root.llmProgressPercent = 0
            AgentService.operation = ""
            if (wasCancelled) {
                root.checkoutNotice = "Default LLM download cancelled."
                root.checkLlmStatus()
                root.reload()
                return
            }
            if (status !== 0 || code !== 0) {
                root.checkoutError = llmDiagnostics.text.trim() || "Could not install default LLM."
                root.checkLlmStatus()
                root.reload()
                return
            }
            root.checkoutNotice = llmJob.doneMessage || "Default LLM installed (Gemma 4 E2B + llama-server b12005)."
            llmJob.doneMessage = ""
            AgentService.error = ""
            root.checkLlmStatus()
            root.reload()
        }
    }

    readonly property Process checkoutJob: Process {
        stdout: StdioCollector { id: summary }
        stderr: StdioCollector { id: diagnostics }
        onExited: (code, status) => {
            const action = AgentService.operation
            AgentService.operation = ""
            if (status !== 0 || code !== 0) {
                root._chainLlmInstall = false
                root.checkoutError = diagnostics.text.trim() || (action === "delete" ? "Could not delete Tensey Agent."
                    : action === "delete-llm" ? "Could not delete LLM files." : "Git operation failed.")
                root.canReclone = action === "update" && code === 20
                return
            }
            if (action === "delete") {
                let parsed = null
                try { parsed = JSON.parse(summary.text) } catch (_) {}
                root.llmTargets = Array.isArray(parsed?.llm_targets) ? parsed.llm_targets : []
                root.llmChecked = false
                root.llmReady = false
                root.llmModelExists = false
                root.llmServerExists = false
                root.fields = ({})
                root.values = ({})
                root.changes = ({})
                root.sliderMaxima = ({})
                root.revision = ""
                root.conflict = false
                root.error = ""
                root.saved = false
                AgentService.resetUninstalled()
                root.checkoutNotice = root.llmTargets.length
                    ? "Tensey Agent removed cleanly. You can also remove the configured LLM below."
                    : "Tensey Agent removed cleanly."
                return
            }
            if (action === "delete-llm") {
                root.llmTargets = []
                root.checkoutNotice = summary.text.trim() || "Deleted LLM files."
                return
            }
            if (action === "clone" && root._chainLlmInstall) {
                root._chainLlmInstall = false
                AgentService.error = ""
                root.installLlm()
                return
            }
            root._chainLlmInstall = false
            root.checkoutNotice = summary.text.trim()
                || (action === "update" ? "Tensey Agent repository updated." : "")
            AgentService.error = ""
            root.reload()
        }
    }

    function problem(issue) {
        conflict = issue.code === "revision_conflict"
        error = conflict ? "Settings changed elsewhere. Review your draft before discarding it and reloading." : issue.message
        loading = false
        saving = false
    }

    function accept(data) {
        if (typeof data.revision !== "string" || !data.values) {
            problem({message: "Invalid Tensey Agent configuration snapshot."})
            return false
        }
        for (const section in fields)
            for (const key in fields[section])
                if (data.values[section]?.[key] === undefined) {
                    problem({message: "Missing setting " + section + "." + key})
                    return false
                }
        values = data.values
        revision = data.revision
        changes = ({})
        conflict = false
        error = ""
        return true
    }

    function reload(discardDraft) {
        if (anyBusy || (dirty && !discardDraft)) return
        checkoutError = ""
        canReclone = false
        if (discardDraft) changes = ({})
        loading = true
        error = ""
        saved = false
        AgentService.request(["config", "schema"], "", (schema, issue) => {
            if (issue || !schema.fields || !Object.keys(schema.fields).length) {
                problem(issue || {message: "Missing configuration schema."})
                return
            }
            AgentService.request(["config", "get"], "", (data, problem) => {
                if (problem) { root.problem(problem); return }
                fields = schema.fields
                accept(data)
                loading = false
                root.checkLlmStatus()
            })
        })
    }

    function discard() {
        if (anyBusy) return
        changes = ({})
        error = ""
        saved = false
        if (conflict) reload()
    }

    function read(section, key) {
        return changes[section]?.[key] ?? values[section]?.[key]
    }

    function edit(section, key, value) {
        if (!ready || saving) return
        const next = Object.assign({}, changes)
        const group = Object.assign({}, next[section])
        if (String(value) === String(values[section][key])) delete group[key]
        else group[key] = value
        if (Object.keys(group).length) next[section] = group
        else delete next[section]
        changes = next
        if (!conflict) error = ""
        saved = false
    }

    // Preserve the original JSON numeric literal, including 64-bit integer input.
    // Invalid text stays a string so the CLI can report the field error.
    function literal(type, value) {
        if (type === "number" || type === "integer") {
            try {
                const token = String(value).trim()
                if (typeof JSON.parse(token) === "number") return token
            } catch (_) {}
        }
        return JSON.stringify(value)
    }

    function payload(draft) {
        const groups = []
        for (const section in draft) {
            const entries = []
            for (const key in draft[section])
                entries.push(JSON.stringify(key) + ":" + literal(fields[section][key].type, draft[section][key]))
            groups.push(JSON.stringify(section) + ":{" + entries.join(",") + "}")
        }
        return '{"revision":' + JSON.stringify(revision) + ',"changes":{' + groups.join(",") + '}}'
    }

    function apply() {
        if (!canApply) return
        save(payload(changes))
    }

    function quickSliderLimit(section, key) {
        const field = fields[section]?.[key]
        if (!field) return 1
        const maximum = Number(field.maximum)
        if (Number.isSafeInteger(maximum)) return maximum
        if (sliderMaxima[section + "." + key] !== undefined) return sliderMaxima[section + "." + key]
        const extent = field.default > 0 ? field.default * 2 : 100
        return Math.min(Number.MAX_SAFE_INTEGER, Math.max(Number(values[section]?.[key]) || 0, extent || 1))
    }

    function save(input) {
        saving = true
        error = ""
        AgentService.request(["config", "validate", "--stdin"], input, (preview, issue) => {
            if (issue) { problem(issue); return }
            if (preview.revision !== revision) { problem({code: "revision_conflict"}); return }
            AgentService.request(["config", "set", "--stdin"], input, (data, failure) => {
                if (failure) { problem(failure); return }
                if (!accept(data)) return
                // config set reports changes to startup settings. Only status checks the live server.
                if (data.restart_required) AgentService.refreshStatus()
                saved = true
                saving = false
                root.checkLlmStatus()
            })
        })
    }
}
