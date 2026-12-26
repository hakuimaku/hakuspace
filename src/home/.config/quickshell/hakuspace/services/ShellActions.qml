pragma Singleton
import QtQuick
import Quickshell
import "."

QtObject {
    id: root

    readonly property bool backendBusy: backendAction.busy
    property string backendError: ""
    signal backendFinished(bool success)

    readonly property bool sessionBusy: sessionAction.busy
    property string sessionActionTitle: ""

    function switchBackend(backendId) {
        if (backendBusy || (backendId !== "hikai" && backendId !== "classic")) return false
        backendError = ""
        return backendAction.run([Env.binDir + "/haku_backend.sh", "set", backendId], true)
    }

    function exitSession() {
        return runSessionAction("Session exit failed", [Env.binDir + "/session_exit_ctl.sh", "execute"])
    }

    function reboot() {
        return runSessionAction("Reboot failed", ["systemctl", "reboot"])
    }

    function power(action) {
        return runSessionAction("Power action failed", [Env.binDir + "/power_ctl.sh", action])
    }

    function runSessionAction(title, command) {
        if (sessionBusy) return false
        sessionActionTitle = title
        return sessionAction.run(command, true)
    }

    property ActionProcess backendAction: ActionProcess {
        onFinished: error => {
            root.backendError = error
            if (error) console.warn("Backend switch failed:", error)
            root.backendFinished(!error)
        }
    }

    property ActionProcess sessionAction: ActionProcess {
        onFinished: error => {
            if (!error) return
            console.warn(root.sessionActionTitle + ":", error)
            Quickshell.execDetached(["notify-send", "--", root.sessionActionTitle, error])
        }
    }
}
