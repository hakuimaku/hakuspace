import QtQuick
import Quickshell.Io

QtObject {
    id: root

    property bool busy: false
    signal finished(string error)

    function run(command, surviveShell) {
        if (busy) return false
        busy = true
        // Quickshell kills tracked children on teardown. Keep the worker and its stderr independent.
        process.command = surviveShell ? [
            "setsid", "--fork", "--wait", "sh", "-c",
            'log=$(mktemp) || exit 1; "$@" >/dev/null 2>"$log"; result=$?; '
                + 'if [ "$result" -ne 0 ]; then cat "$log" >&2; fi; rm -f -- "$log"; exit "$result"',
            "hakuspace-action"
        ].concat(command) : ["sh", "-c", 'exec "$@"', "hakuspace-action"].concat(command)
        process.running = true
        return true
    }

    function complete(error) {
        busy = false
        finished(error)
    }

    property Process process: Process {
        id: worker
        stderr: StdioCollector { id: stderrOutput }
        onExited: (code, status) => root.complete(code === 0 && status === 0 ? ""
            : stderrOutput.text.trim() || "Command failed (exit code " + code + ").")
        onRunningChanged: {
            if (!worker.running && root.busy) {
                // A failed spawn clears running without emitting exited.
                Qt.callLater(function() {
                    if (root.busy && !worker.running) root.complete("Could not launch the command.")
                })
            }
        }
    }
}
