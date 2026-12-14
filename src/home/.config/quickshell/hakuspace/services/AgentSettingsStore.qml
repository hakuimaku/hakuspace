pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root

    property var values: defaults()
    property var savedValues: defaults()
    property var writingSnapshot: defaults()
    property var repoStatus: defaultRepoStatus()
    property var storageStatus: defaultStorageStatus()
    property var modelRegistry: null
    property bool ready: false
    property bool loading: false
    property bool saving: false
    property bool repoBusy: false
    property string repoOperation: ""
    property string error: ""
    property string repoError: ""
    property string statusMessage: ""
    property string repoMessage: ""
    readonly property bool dirty: JSON.stringify(values.env) !== JSON.stringify(savedValues.env)
    readonly property bool valid: validate(values)
    readonly property bool anyBusy: loading || saving || repoBusy

    signal envApplied(var changedKeys)
    signal repoChanged(string operation, var details)

    function defaults() {
        return {
            version: 1,
            repo: { repoPath: "~/.local/share/hakuspace/tensey" },
            env: {
                storageDir: "",
                model: "balanced",
                level: "medium",
                llamaServer: "",
                port: 8089,
                maxTempC: 82,
                minAvailRamMb: 3072,
                threads: 0,
                gpuLayers: "0",
                fastGpuLayers: null,
                balancedGpuLayers: null,
                powerGpuLayers: null
            }
        }
    }

    function defaultRepoStatus() {
        return {
            path: "",
            displayPath: "~/.local/share/hakuspace/tensey",
            url: "https://github.com/hakuimaku/tensey.git",
            installed: false,
            isGitRepo: false,
            branch: "",
            commit: "",
            wrapperPath: "",
            wrapperSynced: false,
            warning: ""
        }
    }

    function defaultStorageStatus() {
        return {
            configured: "",
            effectivePath: "",
            displayPath: "~/.local/share/tensey",
            usingDefault: true,
            exists: false,
            readable: false,
            modelsFound: [],
            llamaServerPath: "",
            llamaServerExists: false,
            llamaServerWarning: "",
            severity: "ok",
            warning: ""
        }
    }

    function validate(draft) {
        if (!draft || draft.version !== 1 || !draft.repo || !draft.env) return false
        if (typeof draft.repo.repoPath !== "string" || !draft.repo.repoPath.trim() || /[\r\n\0]/.test(draft.repo.repoPath)) return false
        var env = draft.env
        if (typeof env.storageDir !== "string" || /[\r\n\0]/.test(env.storageDir)) return false
        if (typeof env.llamaServer !== "string" || /[\r\n\0]/.test(env.llamaServer)) return false
        if (typeof env.model !== "string" || /[\r\n\0]/.test(env.model)) return false
        if (["low", "medium", "high"].indexOf(env.level) < 0) return false
        if (!Number.isInteger(env.port) || env.port < 1024 || env.port > 65535) return false
        if (!Number.isInteger(env.maxTempC) || env.maxTempC < 50 || env.maxTempC > 100) return false
        if (!Number.isInteger(env.minAvailRamMb) || env.minAvailRamMb < 512 || env.minAvailRamMb > 65536) return false
        if (!Number.isInteger(env.threads) || env.threads < 0 || env.threads > 128) return false
        // Keep existing .env values visible and validate GPU edits independently.
        if (typeof env.gpuLayers !== "string") return false
        for (var key of ["fastGpuLayers", "balancedGpuLayers", "powerGpuLayers"]) {
            if (env[key] !== null && typeof env[key] !== "string") return false
        }
        return true
    }

    function command(action) {
        return ["python3", Env.binDir + "/hikai_agent_ctl.py", action]
    }

    function setValue(section, key, value) {
        if (!ready || loading || section !== "env") return
        var next = JSON.parse(JSON.stringify(values))
        if (!next.env || !Object.prototype.hasOwnProperty.call(next.env, key)) return
        next.env[key] = value
        if (validate(next)) {
            values = next
            error = ""
            statusMessage = ""
        }
    }

    function discard() {
        if (!loading && !saving) {
            values = JSON.parse(JSON.stringify(savedValues))
            error = ""
        }
    }

    function reload() {
        if (loading || saving || repoBusy) return
        loading = true
        reader.command = command("read")
        reader.running = true
    }

    property var _pendingChangedKeys: []

    function apply(keys) {
        if (!ready || (!dirty && !(keys && keys.length)) || !valid || loading || saving) return
        var patch = {}
        var changedKeys = []
        for (var key in values.env) {
            if (keys ? !keys.includes("env." + key) : values.env[key] === savedValues.env[key]) continue
            patch[key] = values.env[key]
            changedKeys.push(key)
        }
        if (!changedKeys.length) return
        writingSnapshot = JSON.parse(JSON.stringify(savedValues))
        Object.assign(writingSnapshot.env, patch)
        _pendingChangedKeys = changedKeys
        saving = true
        writer.environment = { HAKUSPACE_AGENT_SETTINGS_JSON: JSON.stringify({ env: patch }) }
        writer.command = command("write")
        writer.running = true
    }

    function cloneRepo() {
        if (repoBusy || loading || saving || AgentService.busy) return false
        repoBusy = true
        repoOperation = "clone"
        repoError = ""
        repoMessage = "Cloning Tensey repository…"
        repoProc.environment = ({})
        repoProc.command = command("clone")
        repoProc.running = true
        return true
    }

    function moveRepo(targetPath) {
        var trimmed = String(targetPath || "").trim()
        if (!trimmed || repoBusy || loading || saving || AgentService.busy) return false
        repoBusy = true
        repoOperation = "move"
        repoError = ""
        repoMessage = repoStatus.installed ? "Moving Tensey repository…" : "Saving repository path…"
        repoProc.environment = { HAKUSPACE_AGENT_REPO_PATH: trimmed }
        repoProc.command = command("move-repo")
        repoProc.running = true
        return true
    }

    function updateRepo() {
        if (repoBusy || loading || saving || AgentService.busy) return false
        repoBusy = true
        repoOperation = "update"
        repoError = ""
        repoMessage = "Updating Tensey repository…"
        repoProc.environment = ({})
        repoProc.command = command("update-repo")
        repoProc.running = true
        return true
    }

    function _acceptPayload(text, preserveEnvDraft) {
        var data = JSON.parse(text)
        if (!data.ok || !validate(data.values)) throw new Error("Invalid agent settings response")
        var pendingEnv = preserveEnvDraft ? JSON.parse(JSON.stringify(values.env)) : null
        var saved = JSON.parse(JSON.stringify(data.values))
        saved.env.model = data.status?.modelRegistry?.settingsSelector || saved.env.model
        savedValues = saved
        if (data.status) {
            if (data.status.repo) repoStatus = data.status.repo
            if (data.status.storage) storageStatus = data.status.storage
            modelRegistry = data.status.modelRegistry || null
        }
        var next = JSON.parse(JSON.stringify(saved))
        if (preserveEnvDraft && pendingEnv && writingSnapshot && writingSnapshot.env) {
            for (var key in pendingEnv) {
                if (pendingEnv[key] !== writingSnapshot.env[key]) next.env[key] = pendingEnv[key]
            }
        }
        values = next
        ready = true
        error = ""
        return data
    }

    Component.onCompleted: reload()

    property Process reader: Process {
        stdout: StdioCollector { id: readOut }
        stderr: StdioCollector { id: readErr }
        onExited: code => {
            root.loading = false
            if (code !== 0) {
                root.error = readErr.text.trim() || "Could not read Agent settings"
                return
            }
            try {
                root._acceptPayload(readOut.text, false)
            } catch (e) {
                root.error = String(e)
            }
        }
    }

    property Process writer: Process {
        stdout: StdioCollector { id: writeOut }
        stderr: StdioCollector { id: writeErr }
        onExited: code => {
            root.saving = false
            var keys = root._pendingChangedKeys.slice()
            root._pendingChangedKeys = []
            if (code !== 0) {
                root.error = writeErr.text.trim() || "Could not save Tensey .env settings"
                return
            }
            try {
                root._acceptPayload(writeOut.text, true)
                root.statusMessage = "Tensey .env saved"
                root.envApplied(keys)
            } catch (e) {
                root.error = String(e)
            }
        }
    }

    property Process repoProc: Process {
        stdout: StdioCollector { id: repoOut }
        stderr: StdioCollector { id: repoErr }
        onExited: code => {
            var op = root.repoOperation
            root.repoBusy = false
            root.repoOperation = ""
            if (code !== 0) {
                root.repoError = repoErr.text.trim() || ("Repository operation failed (" + op + ")")
                root.repoMessage = ""
                return
            }
            try {
                // Preserve any unsaved .env edits while updating the repo snapshot.
                var keepEnvDraft = root.dirty
                var savedEnvDraft = keepEnvDraft ? JSON.parse(JSON.stringify(root.values.env)) : null
                var data = root._acceptPayload(repoOut.text, false)
                if (keepEnvDraft && savedEnvDraft) {
                    var merged = JSON.parse(JSON.stringify(root.values))
                    merged.env = savedEnvDraft
                    root.values = merged
                }
                root.repoError = ""
                if (op === "clone") {
                    var cloneInfo = data.clone || {}
                    root.repoMessage = cloneInfo.alreadyInstalled ? "Tensey repository already present" : "Tensey repository cloned"
                    if (cloneInfo.warning) root.repoMessage += " · " + cloneInfo.warning
                } else if (op === "move") {
                    var moveInfo = data.move || {}
                    root.repoMessage = moveInfo.moved
                        ? ("Moved repository to " + root.repoStatus.displayPath)
                        : ("Repository path saved (" + root.repoStatus.displayPath + ")")
                    if (moveInfo.warning) root.repoMessage += " · " + moveInfo.warning
                } else if (op === "update") {
                    var upd = data.update || {}
                    root.repoMessage = upd.message || "Repository updated"
                    if (upd.warning) root.repoMessage += " · " + upd.warning
                }
                root.repoChanged(op, data)
            } catch (e) {
                root.repoError = String(e)
                root.repoMessage = ""
            }
        }
    }
}
