pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root
    readonly property string desktop: (Quickshell.env("XDG_CURRENT_DESKTOP") || "").toLowerCase()
    readonly property bool supported: WM.supportsWindowModeSettings
        && /^[a-f0-9]{40}_[0-9]+_[0-9]+$/.test(Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") || "")
        && (!desktop || desktop.split(":").includes("hyprland"))
    readonly property string controller: Env.binDir + "/hyprland_mode_ctl.sh"

    property bool active: false
    property var _consumers: ({})
    readonly property bool polling: active || Object.keys(_consumers).length > 0
    property var snapshot: null
    property string readError: ""
    property string actionError: ""
    property string actionErrorState: ""
    property string actionNotice: ""
    property string action: ""
    property var queued: []
    readonly property bool busy: !!action || snapshot?.busy === true
    readonly property string effective: snapshot?.effective || "unknown"
    readonly property string displayedMode: ["floating", "tiling", "recover", "delete"].includes(action) ? "unknown" : effective
    readonly property bool installed: snapshot?.installed === true || snapshot?.prepared === true
    readonly property bool prepared: snapshot?.prepared === true
    readonly property string version: typeof snapshot?.version === "string" ? snapshot.version : ""
    readonly property bool needsUpdate: installed && !prepared && reason === "abi_mismatch"
    readonly property bool barsHidden: snapshot?.barsHidden === true
    readonly property bool barsEnabled: effective === "floating" && !barsHidden
    readonly property string reason: snapshot?.reason || ""
    readonly property string statusMessage: effective === "tiling" && reason === "config_errors"
        ? "Could not switch because Hyprland reported a configuration error." : explanation(reason)
    readonly property bool recoverable: !!snapshot && reason !== "plugin_conflict"
        && reason !== "other_session_active" && (snapshot.quarantine !== null
            || ["recover_required", "interrupted_transition", "owned_plugin_missing",
                "window_policy_unavailable", "window_worker_unverified", "window_policy_unverified",
                "plugin_unverified"].includes(reason))
    readonly property bool canCheck: !action && allowed("check")
    readonly property bool canRecover: !action && allowed("recover")
    readonly property bool canTiling: !action && allowed("tiling")
    readonly property bool canFloating: !action && allowed("floating")
    readonly property bool canToggleBars: !action && !snapshot?.busy && effective === "floating" && !recoverable
    readonly property bool canInstall: !action && !snapshot?.busy && !!snapshot && !installed && reason !== "other_session_active"
    readonly property bool canUpdate: !action && !snapshot?.busy && installed && reason !== "other_session_active"
    readonly property bool canPrepare: !action && !snapshot?.busy && (!snapshot || reason !== "other_session_active")
    readonly property bool canDeleteHyprbar: !action && !snapshot?.busy && !!snapshot
        && (installed || effective === "floating" || recoverable)
    readonly property string progress: {
        if (action === "install") return "Installing Hyprbar… Downloading and building (takes ~15s)."
        if (action === "update") return "Updating Hyprbar… Rebuilding for your current Hyprland version."
        if (action === "delete") return "Removing Hyprbar and switching back to Tiling…"
        if (action === "floating") return "Switching to Floating mode…"
        if (action === "tiling") return "Switching to Tiling mode…"
        if (action === "recover") return "Repairing window mode…"
        if (action === "check") return "Checking status…"
        if (action === "bars-show") return "Showing titlebars…"
        if (action === "bars-hide") return "Hiding titlebars…"
        if (action === "prepare") return "Updating Hyprbar plugin…"
        return snapshot?.busy ? "Working…" : ""
    }

    function explanation(code) {
        const messages = {
            artifact_missing: "Hyprbar is not installed yet.",
            manifest_unavailable: "Hyprbar is not installed yet.",
            artifact_integrity: "Hyprbar files look damaged. Click Update or Delete and reinstall.",
            invalid_file: "Hyprbar files have invalid permissions or contents.",
            invalid_json: "Hyprbar metadata is invalid. Click Update or Delete and reinstall.",
            abi_mismatch: "Hyprland was updated. Click Update to rebuild Hyprbar for this version.",
            build_tools_missing: "Missing build tools (git, cmake, g++, pkg-config).",
            headers_missing: "Hyprland development headers are missing. Install them or run hyprpm update.",
            clone_failed: "Could not download Hyprbar. Check your internet connection and try again.",
            build_failed: "Could not build Hyprbar for this Hyprland version.",
            plugin_conflict: "Another titlebar plugin is already loaded in Hyprland.",
            other_session_active: "Another Hyprland session is currently using Hyprbar.",
            config_errors: "Hyprland reported configuration errors.",
            interrupted_transition: "The last switch was interrupted. Click Repair to return to Tiling.",
            recover_required: "Window mode needs a quick reset. Click Repair to return to Tiling.",
            installation_rollback_disabled: "Floating mode was disabled after rollback. Reinstall to enable it again.",
            transition_busy: "Another Hyprbar operation is already running.",
            window_policy_pending: "Updating windows…",
            window_policy_unverified: "Window mode ran into an issue. Click Repair to safely return to Tiling.",
            window_worker_unverified: "Window manager helper stopped. Click Repair to safely return to Tiling."
        }
        return !code ? "" : (messages[code] || ("Something went wrong (" + code.replace(/_/g, " ") + ")."))
    }

    function verified(data) {
        return data && ["floating", "tiling", "unknown"].includes(data.effective)
            && ["floating", "tiling"].includes(data.requested)
            && typeof data.prepared === "boolean" && typeof data.busy === "boolean"
            && (data.reason === null || typeof data.reason === "string")
            && (data.quarantine === null || typeof data.quarantine === "string")
    }

    function acquire(consumerId) {
        if (!consumerId || _consumers[consumerId]) return
        const next = Object.assign({}, _consumers)
        next[consumerId] = true
        _consumers = next
    }

    function release(consumerId) {
        if (!consumerId || !_consumers[consumerId]) return
        const next = Object.assign({}, _consumers)
        delete next[consumerId]
        _consumers = next
    }

    function refresh() {
        if (supported && polling && !runner.running && !action)
            execute(["status"])
    }
    onPollingChanged: if (polling) refresh()

    function allowed(target) {
        if (snapshot?.busy) return false
        if (target === "check") return true
        if (target === "recover") return recoverable
        if (target === "tiling") return effective === "floating" && !recoverable
        if (target === "bars-show" || target === "bars-hide") return effective === "floating" && !recoverable
        if (target === "install") return !!snapshot && !installed && reason !== "other_session_active"
        if (target === "update") return installed && reason !== "other_session_active"
        if (target === "prepare") return !snapshot || reason !== "other_session_active"
        if (target === "delete") return !!snapshot && (installed || effective === "floating" || recoverable)
        return target === "floating" && effective === "tiling" && snapshot.prepared
            && !recoverable && !["plugin_conflict", "other_session_active"].includes(reason)
    }

    function _beginAction(name, args) {
        actionError = ""
        actionErrorState = ""
        actionNotice = ""
        action = name
        queued = args
        if (!runner.running) startQueued()
    }

    function submit(target) {
        if (!supported || action || !allowed(target)) return
        _beginAction(target, target === "floating" || target === "tiling" ? ["set", target] : [target])
    }

    function installHyprbar() {
        if (!supported || action || !allowed("install")) return
        _beginAction("install", ["install"])
    }

    function updateHyprbar() {
        if (!supported || action || !allowed("update")) return
        _beginAction("update", ["update"])
    }

    function setBarsVisible(visible) {
        const target = visible ? "bars-show" : "bars-hide"
        if (!supported || action || !allowed(target)) return
        _beginAction(target, ["bars", visible ? "show" : "hide"])
    }

    function prepareArtifact(filePath) {
        const path = String(filePath || "").trim()
        if (!path || !supported || action || !allowed("prepare")) return
        _beginAction("prepare", reason === "installation_rollback_disabled"
            ? ["prepare", "--rearm", "--artifact", path]
            : ["prepare", "--artifact", path])
    }

    function deleteHyprbar() {
        if (!supported || action || !allowed("delete")) return
        _beginAction("delete", ["delete"])
    }

    function startQueued() {
        const args = queued
        queued = []
        if (supported && allowed(action)) execute(args)
        else action = ""
    }

    function execute(args) {
        runner.operation = args[0]
        runner.command = ["sh", "-c",
            "if [ -x \"$1\" ]; then exec \"$@\"; fi; exit 127", "hakuspace", controller].concat(args)
        runner.running = true
    }

    function finished(code, operation) {
        if (operation === "status") {
            try {
                const data = JSON.parse(output.text)
                if (code !== 0 || !verified(data)) throw new Error("Invalid controller status")
                snapshot = data
                readError = ""
                if (actionError && !data.busy) {
                    const state = JSON.stringify([data.effective, data.installed, data.prepared, data.quarantine, data.reason])
                    if (!actionErrorState) actionErrorState = state
                    else if (state !== actionErrorState) actionError = ""
                }
            } catch (_) {
                snapshot = null
                readError = code === 127 ? "The Window Mode controller is unavailable." : "Could not check Hyprbar status."
            }
            if (queued.length) Qt.callLater(startQueued)
            else action = ""
            return
        }
        if (code !== 0) {
            actionNotice = ""
            try {
                const response = JSON.parse(operation === "check" && output.text.trim() ? output.text : errors.text)
                actionError = explanation(response.reason) || "Could not complete the action."
                if (typeof response.detail === "string" && response.detail !== response.reason
                    && !["transition_busy", "config_errors"].includes(response.reason))
                    actionError += " " + response.detail.slice(0, 320)
            } catch (_) {
                actionError = code === 127 ? "The Window Mode controller is unavailable." : "Could not complete the action."
            }
        } else if (operation === "install") {
            actionNotice = "Hyprbar installed and ready. You can now switch to Floating mode."
        } else if (operation === "update") {
            actionNotice = "Hyprbar updated for your current Hyprland version."
        } else if (operation === "delete") {
            actionNotice = "Hyprbar removed cleanly."
        }
        Qt.callLater(function() { root.execute(["status"]) })
    }

    property Timer poll: Timer {
        interval: 900
        repeat: true
        running: root.polling && root.supported
        onTriggered: root.refresh()
    }
    property Process runner: Process {
        property string operation: ""
        stdout: StdioCollector { id: output }
        stderr: StdioCollector { id: errors }
        onExited: code => root.finished(code, operation)
    }
}
