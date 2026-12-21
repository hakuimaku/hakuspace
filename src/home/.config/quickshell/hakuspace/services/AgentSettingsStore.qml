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
    property string notice: ""
    property bool conflict: false
    property bool loading: false
    property bool saving: false
    property bool canReclone: false
    property string checkoutError: ""
    property string checkoutNotice: ""
    readonly property bool updating: ["clone", "update", "reclone"].includes(AgentService.operation)
    readonly property bool anyBusy: loading || saving || updating
    readonly property bool ready: revision !== "" && !loading && !AgentService.unavailable
    readonly property bool dirty: Object.keys(changes).length > 0
    readonly property bool valid: ready && !conflict
    readonly property var restartFields: {
        const pending = []
        for (const section in changes)
            for (const key in changes[section])
                if (fields[section][key].restart_required) pending.push(section + "." + key)
        return pending
    }

    function checkout(action) {
        if (anyBusy || AgentService.busy || dirty || (action === "reclone" && !canReclone)) return
        AgentService.operation = action
        checkoutError = ""
        checkoutNotice = ""
        canReclone = false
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

    readonly property Process checkoutJob: Process {
        stdout: StdioCollector { id: summary }
        stderr: StdioCollector { id: diagnostics }
        onExited: (code, status) => {
            AgentService.operation = ""
            if (status !== 0 || code !== 0) {
                root.checkoutError = diagnostics.text.trim() || "Git operation failed."
                root.canReclone = code === 20
                return
            }
            root.checkoutNotice = summary.text.trim()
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
        notice = ""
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
            })
        })
    }

    function discard() {
        if (anyBusy) return
        changes = ({})
        error = ""
        notice = ""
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
        notice = ""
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
        if (anyBusy || !dirty || !valid) return
        save(payload(changes))
    }

    function saveQuick(section, key, value) {
        const field = fields[section]?.[key]
        if (!valid || anyBusy || dirty || AgentService.busy || !field
                || String(values[section]?.[key]) === String(value)) return
        save(payload({[section]: {[key]: value}}))
    }

    function quickSliderLimit(section, key) {
        const field = fields[section]?.[key]
        if (!field) return 1
        const maximum = Number(field.maximum)
        if (Number.isSafeInteger(maximum)) return maximum
        if (sliderMaxima[section + "." + key] !== undefined) return sliderMaxima[section + "." + key]
        const extent = field.default > 0 ? field.default * 2
            : key === "reasoning_budget" ? Number(values.runtime?.ctx_size) : 100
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
                notice = data.restart_required ? "Saved. Restart the runtime to apply " + data.restart_fields.join(", ") : "Saved."
                saving = false
            })
        })
    }
}
