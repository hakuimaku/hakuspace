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
    property string action: ""
    property var queued: []
    readonly property bool busy: !!action || snapshot?.busy === true
    readonly property string effective: snapshot?.effective || "unknown"
    readonly property string displayedMode: ["floating", "tiling", "recover", "delete"].includes(action) ? "unknown" : effective
    readonly property bool barsHidden: snapshot?.barsHidden === true
    readonly property bool barsEnabled: effective === "floating" && !barsHidden
    readonly property string reason: snapshot?.reason || ""
    readonly property string statusMessage: effective === "tiling" && reason === "config_errors"
        ? "The last switch failed because Hyprland reported configuration errors." : explanation(reason)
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
    readonly property bool canPrepare: !action && !snapshot?.busy && (!snapshot || reason !== "other_session_active")
    readonly property bool canDeleteHyprbar: !action && !snapshot?.busy && !!snapshot
        && (snapshot.prepared || effective === "floating" || recoverable)
    readonly property string progress: {
        if (action === "floating") return "Switching to Floating…"
        if (action === "tiling") return "Switching to Tiling…"
        if (action === "recover") return "Recovering Tiling…"
        if (action === "check") return "Checking controller…"
        if (action === "bars-show") return "Showing Hyprbar…"
        if (action === "bars-hide") return "Hiding Hyprbar…"
        if (action === "prepare") return "Updating Hyprbar plugin…"
        if (action === "delete") return "Removing Hyprbar…"
        return snapshot?.busy ? "A controller operation is in progress…" : ""
    }

    function explanation(code) {
        const messages = {
            artifact_missing: "The prepared titlebar plugin is missing.",
            manifest_unavailable: "The titlebar plugin has not been prepared.",
            artifact_integrity: "The titlebar plugin failed its integrity check.",
            invalid_file: "The prepared plugin or its manifest has invalid permissions or contents.",
            invalid_json: "The prepared plugin manifest is invalid.",
            abi_mismatch: "The titlebar plugin is incompatible with this Hyprland version.",
            plugin_conflict: "An unowned titlebar plugin is loaded.",
            other_session_active: "Another Hyprland session owns the titlebar plugin.",
            config_errors: "Hyprland reported configuration errors.",
            interrupted_transition: "A previous operation was interrupted. Recover to verify Tiling.",
            recover_required: "Recover to verify Tiling before switching again.",
            installation_rollback_disabled: "Floating is disabled after installation rollback. Verify and re-arm it after reinstalling.",
            transition_busy: "A controller operation is in progress.",
            window_policy_pending: "Window state is changing. Checking again…",
            window_policy_unverified: "The window policy could not be verified. Recover to return to Tiling.",
            window_worker_unverified: "The window policy worker stopped. Recover to return to Tiling."
        }
        return !code ? "" : (messages[code] || ("Controller reported " + code.replace(/_/g, " ") + "."))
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
        if (target === "prepare") return !snapshot || reason !== "other_session_active"
        if (target === "delete") return !!snapshot && (snapshot.prepared || effective === "floating" || recoverable)
        return target === "floating" && effective === "tiling" && snapshot.prepared
            && !recoverable && !["plugin_conflict", "other_session_active"].includes(reason)
    }

    function submit(target) {
        if (!supported || action || !allowed(target)) return
        actionError = ""
        actionErrorState = ""
        action = target
        queued = target === "floating" || target === "tiling" ? ["set", target] : [target]
        if (!runner.running) startQueued()
    }

    function setBarsVisible(visible) {
        const target = visible ? "bars-show" : "bars-hide"
        if (!supported || action || !allowed(target)) return
        actionError = ""
        actionErrorState = ""
        action = target
        queued = ["bars", visible ? "show" : "hide"]
        if (!runner.running) startQueued()
    }

    function prepareArtifact(filePath) {
        const path = String(filePath || "").trim()
        if (!path || !supported || action || !allowed("prepare")) return
        actionError = ""
        actionErrorState = ""
        action = "prepare"
        queued = reason === "installation_rollback_disabled"
            ? ["prepare", "--rearm", "--artifact", path]
            : ["prepare", "--artifact", path]
        if (!runner.running) startQueued()
    }

    function deleteHyprbar() {
        if (!supported || action || !allowed("delete")) return
        actionError = ""
        actionErrorState = ""
        action = "delete"
        queued = ["delete"]
        if (!runner.running) startQueued()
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
                    const state = JSON.stringify([data.effective, data.prepared, data.quarantine, data.reason])
                    if (!actionErrorState) actionErrorState = state
                    else if (state !== actionErrorState) actionError = ""
                }
            } catch (_) {
                snapshot = null
                readError = code === 127 ? "The Window Mode controller is unavailable." : "Window Mode could not be verified."
            }
            if (queued.length) Qt.callLater(startQueued)
            else action = ""
            return
        }
        if (code !== 0) {
            try {
                const response = JSON.parse(operation === "check" && output.text.trim() ? output.text : errors.text)
                actionError = explanation(response.reason) || "The controller could not complete the request."
                if (typeof response.detail === "string" && response.detail !== response.reason
                    && !["transition_busy", "config_errors"].includes(response.reason))
                    actionError += " " + response.detail.slice(0, 320)
            } catch (_) {
                actionError = code === 127 ? "The Window Mode controller is unavailable." : "The controller could not complete the request."
            }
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
