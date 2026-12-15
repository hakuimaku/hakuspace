import QtQuick
import Quickshell
import Quickshell.Io
import "../services"
import "../services/WM"

Scope {
    id: root
    property bool qualification: false
    property bool chromeQualification: false
    property bool visualQualification: false
    property bool geometryQualification: false
    property bool legacyFixture: false
    property string workerPath: ""
    property string workerDigest: ""
    property int fixtureGrantDelay: 0
    readonly property string workerEntry: qualification ? "settings-owner-worker" : "settings-fixture-worker"
    readonly property bool enabled: (qualification !== legacyFixture)
        && workerPath.startsWith("/") && /^[a-f0-9]{64}$/.test(workerDigest)
    property var operation: null
    property string guardedKey: ""
    property string guardedLayout: ""
    property bool awaitingGrant: false
    property bool cancelRequested: false
    property bool answered: false
    readonly property int workerPid: worker.processId || 0

    // The worker executes only the sealed controller snapshot pinned by this owner.
    readonly property string bootstrap: `
import fcntl, hashlib, os, stat, sys
from pathlib import Path
expected, path, entry = sys.argv[1:]
interpreter = Path('/usr/bin/python3').resolve(strict=True)
if interpreter.parent != Path('/usr/bin'):
    raise SystemExit(1)
for item in (interpreter, *interpreter.parents):
    info = item.lstat()
    if info.st_uid != 0 or info.st_mode & 0o022 or stat.S_ISLNK(info.st_mode):
        raise SystemExit(1)
python_fd = os.open(interpreter, os.O_PATH | os.O_NOFOLLOW | os.O_CLOEXEC)
if not os.path.samestat(os.fstat(python_fd), os.stat('/proc/self/exe')):
    raise SystemExit(1)
if str(Path(path).resolve(strict=True)) != path:
    raise SystemExit(1)
fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC | os.O_NONBLOCK)
with os.fdopen(fd, 'rb') as stream:
    before = os.fstat(stream.fileno())
    if (not stat.S_ISREG(before.st_mode) or before.st_uid not in (0, os.getuid())
            or before.st_mode & 0o022
            or (entry == 'settings-fixture-worker' and stat.S_IMODE(before.st_mode) != 0o400)):
        raise SystemExit(1)
    data = stream.read(131073)
    after = os.fstat(stream.fileno())
if not 0 < len(data) <= 131072 or len(data) != before.st_size or before.st_ctime_ns != after.st_ctime_ns:
    raise SystemExit(1)
if hashlib.sha256(data).hexdigest() != expected:
    raise SystemExit(1)
mem = os.memfd_create('hikai-settings-owner', os.MFD_ALLOW_SEALING)
if os.write(mem, data) != len(data):
    raise SystemExit(1)
fcntl.fcntl(mem, fcntl.F_ADD_SEALS, fcntl.F_SEAL_WRITE | fcntl.F_SEAL_GROW | fcntl.F_SEAL_SHRINK | fcntl.F_SEAL_SEAL)
os.set_inheritable(mem, True)
os.execve(python_fd, ['/usr/bin/python3', '-I', '-S', '-B', '/proc/self/fd/' + str(mem), entry], os.environ)
`

    function eligible(key) {
        return AppState.shellBackend === "hikai" && WM.backendName === "niri" && !!WM.backendItem
            && WM.workspaces.length > 0 && /^wayland(?:-|$)/.test(Qt.platform.pluginName)
            && (key.startsWith("sound.") ? SoundEffects.enabled && SoundEffects.available && SoundEffects.daemonState === "ready"
                : ChromeSettingsState.keys.includes(key) ? qualification && chromeQualification && !!ChromeSettingsState.layoutIdentity(key)
                : ChromeSettingsState.visualKeys.includes(key) ? qualification && visualQualification && !!ChromeSettingsState.visualIdentity(key)
                : qualification && geometryQualification && GeometrySettingsState.stable)
    }

    function layoutIdentity(key) {
        if (key.startsWith("sound.")) return ""
        if (ChromeSettingsState.visualKeys.includes(key)) return ChromeSettingsState.visualIdentity(key)
        return ChromeSettingsState.keys.includes(key) ? ChromeSettingsState.layoutIdentity(key) : GeometrySettingsState.layoutIdentity()
    }

    function grant() {
        if (!awaitingGrant || !operation) return
        awaitingGrant = false
        answered = true
        var accepted = eligible(guardedKey) && ShellSettingsStore.mutationTarget === guardedKey
            && ShellSettingsStore.mutationEligible(guardedKey, operation.revision, qualification, geometryQualification, chromeQualification, visualQualification)
            && (!guardedLayout || layoutIdentity(guardedKey) === guardedLayout)
        worker.write(cancelRequested ? "cancel\n" : accepted ? "publish\n" : "reject\n")
    }

    IpcHandler {
        enabled: root.enabled
        target: root.qualification ? "hikaiSettingsMutationOwner" : "hikaiSettingsMutationFixture"
        function beginV1(payload: string): bool {
            if (!root.enabled || worker.running || root.operation || payload.length > 1024) return false
            var data
            try { data = JSON.parse(payload) } catch (error) { return false }
            if (!data || Object.keys(data).sort().join(",") !== "claim,dispatch_until_ms,operation,revision,session,setting"
                    || !/^[a-f0-9]{32}$/.test(data.operation) || !/^[a-f0-9]{32}$/.test(data.claim)
                    || data.session !== Quickshell.instanceId || !/^sha256:[a-f0-9]{64}$/.test(data.revision)
                    || !Number.isSafeInteger(data.dispatch_until_ms) || typeof data.setting !== "string"
                    || !data.setting.startsWith("shell.")) return false
            const key = data.setting.slice(6)
            if (!root.eligible(key) || !ShellSettingsStore.guardMutation(key, data.revision, root.qualification,
                                                                        root.geometryQualification, root.chromeQualification, root.visualQualification)) return false
            root.guardedKey = key
            root.guardedLayout = layoutIdentity(key)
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
        command: ["/usr/bin/python3", "-I", "-S", "-B", "-c", root.bootstrap, root.workerDigest, root.workerPath, root.workerEntry]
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
            root.guardedLayout = ""
        }
    }
}
