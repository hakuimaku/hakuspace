import QtQuick
import Quickshell
import Quickshell.Io
import "services"
import "services/WM"

Scope {
    id: root
    readonly property string workerDigest: Quickshell.env("HAKUSPACE_S22_WORKER_DIGEST") || ""
    readonly property int fixtureGrantDelay: Math.min(5000, Math.max(0, Number(Quickshell.env("HAKUSPACE_S22_GRANT_DELAY_MS")) || 0))
    property var operation: null
    property string guardedKey: ""
    property bool awaitingGrant: false
    property bool cancelRequested: false
    property bool answered: false
    readonly property int workerPid: worker.processId

    // The fixture pins the known controller bytes before executing them through the system interpreter.
    readonly property string bootstrap: `
import fcntl, hashlib, os, stat, sys
expected = sys.argv[1]
path = os.environ['HOME'] + '/.local/state/hakuspace/settings-mutation-fixture/controller.py'
fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC | os.O_NONBLOCK)
with os.fdopen(fd, 'rb') as stream:
    before = os.fstat(stream.fileno())
    if not stat.S_ISREG(before.st_mode) or before.st_uid != os.getuid() or stat.S_IMODE(before.st_mode) != 0o400:
        raise SystemExit(1)
    data = stream.read(131073)
    after = os.fstat(stream.fileno())
if not 0 < len(data) <= 131072 or len(data) != before.st_size or before.st_ctime_ns != after.st_ctime_ns:
    raise SystemExit(1)
if hashlib.sha256(data).hexdigest() != expected:
    raise SystemExit(1)
mem = os.memfd_create('hikai-settings-fixture', os.MFD_ALLOW_SEALING)
if os.write(mem, data) != len(data):
    raise SystemExit(1)
fcntl.fcntl(mem, fcntl.F_ADD_SEALS, fcntl.F_SEAL_WRITE | fcntl.F_SEAL_GROW | fcntl.F_SEAL_SHRINK | fcntl.F_SEAL_SEAL)
os.set_inheritable(mem, True)
os.execv(sys.executable, [sys.executable, '-I', '-S', '-B', '/proc/self/fd/' + str(mem), 'settings-fixture-worker'])
`

    function eligible() {
        return AppState.shellBackend === "hikai" && WM.backendName === "niri" && !!WM.backendItem
            && WM.workspaces.length > 0 && /^wayland(?:-|$)/.test(Qt.platform.pluginName)
            && SoundEffects.enabled && SoundEffects.available && SoundEffects.daemonState === "ready"
    }

    function grant() {
        if (!awaitingGrant || !operation) return
        awaitingGrant = false
        answered = true
        var accepted = eligible() && ShellSettingsStore.mutationTarget === guardedKey
            && ShellSettingsStore.mutationEligible(guardedKey, operation.revision)
        worker.write(cancelRequested ? "cancel\n" : accepted ? "publish\n" : "reject\n")
    }

    IpcHandler {
        enabled: /^[a-f0-9]{64}$/.test(root.workerDigest)
        target: "hikaiSettingsMutationFixture"
        function beginV1(payload: string): bool {
            if (worker.running || root.operation || payload.length > 1024 || !root.eligible()) return false
            var data
            try { data = JSON.parse(payload) } catch (error) { return false }
            if (!data || Object.keys(data).sort().join(",") !== "claim,dispatch_until_ms,operation,revision,session,setting"
                    || !/^[a-f0-9]{32}$/.test(data.operation) || !/^[a-f0-9]{32}$/.test(data.claim)
                    || data.session !== Quickshell.instanceId || !/^sha256:[a-f0-9]{64}$/.test(data.revision)
                    || !Number.isSafeInteger(data.dispatch_until_ms) || typeof data.setting !== "string"
                    || !/^shell\.sound\.(volume|controls|hover)$/.test(data.setting)) return false
            var key = data.setting.split(".")[2]
            if (!ShellSettingsStore.guardMutation(key, data.revision)) return false
            root.guardedKey = key
            root.operation = Object.assign(data, {owner_pid: Quickshell.processId})
            worker.running = true
            watchdog.restart()
            return true
        }
        function cancelV1(operationId: string, sessionId: string): bool {
            if (!root.operation || root.answered || root.operation.operation !== operationId
                    || sessionId !== Quickshell.instanceId) return false
            root.cancelRequested = true
            root.grant()
            return true
        }
    }

    Timer { id: grantDelay; interval: root.fixtureGrantDelay; onTriggered: root.grant() }
    Timer { id: watchdog; interval: 1600; onTriggered: worker.running = false }
    Process {
        id: worker
        command: ["/usr/bin/python3", "-I", "-S", "-B", "-c", root.bootstrap, root.workerDigest]
        stdinEnabled: true
        clearEnvironment: true
        environment: {"HOME": Quickshell.env("HOME"), "XDG_RUNTIME_DIR": Quickshell.env("XDG_RUNTIME_DIR"), "LANG": "C.UTF-8"}
        onStarted: write(JSON.stringify(root.operation) + "\n")
        stdout: SplitParser {
            onRead: data => {
                if (data.trim() !== "prepared" || !root.operation) return
                root.awaitingGrant = true
                if (root.fixtureGrantDelay && !root.cancelRequested) grantDelay.restart()
                else root.grant()
            }
        }
        onExited: {
            watchdog.stop()
            grantDelay.stop()
            root.awaitingGrant = false
            root.cancelRequested = false
            root.answered = false
            root.operation = null
            ShellSettingsStore.releaseMutation(root.guardedKey)
            root.guardedKey = ""
        }
    }
}
