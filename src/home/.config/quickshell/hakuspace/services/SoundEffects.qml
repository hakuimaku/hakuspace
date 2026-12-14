pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "."

QtObject {
    id: root

    readonly property bool enabled: ShellSettingsStore.ready
        && ShellSettingsStore.soundEnabled
        && AppState.shellBackend === "hikai"
    readonly property real volume: Math.max(0.0, Math.min(1.0, ShellSettingsStore.soundVolume / 100.0))
    property bool available: true
    property bool workerReady: false
    readonly property string daemonState: !available ? "failed"
        : daemon.processId > 0 && workerReady ? "ready"
        : daemon.running ? "starting" : "stopped"
    property int _restartAttempts: 0
    property bool _tearingDown: false
    property var _lastPlayedMs: ({})

    function _localPath(resolved) {
        var s = resolved ? resolved.toString() : ""
        if (s.startsWith("file://")) s = decodeURIComponent(s.slice(7))
        return s
    }

    readonly property string _scriptPath: _localPath(Qt.resolvedUrl("sound/hikai_sound_daemon.py"))
    readonly property string _soundsDir: _localPath(Qt.resolvedUrl("../assets/sounds/obsidian"))

    readonly property var _events: ({
        "ui.hover": { group: "hover", cooldownMs: 45 },
        "ui.click": { group: "controls", cooldownMs: 35 },
        "ui.toggle.on": { group: "controls", cooldownMs: 40 },
        "ui.toggle.off": { group: "controls", cooldownMs: 40 },
        "ui.slider.tick": { group: "controls", cooldownMs: 40 },
        "ui.confirm": { group: "controls", cooldownMs: 80 },
        "ui.error": { group: "controls", cooldownMs: 100 },
        "drawer.open": { group: "panels", cooldownMs: 80 },
        "drawer.close": { group: "panels", cooldownMs: 80 },
        "dashboard.open": { group: "panels", cooldownMs: 120 },
        "dashboard.close": { group: "panels", cooldownMs: 120 },
        "sidebar.open": { group: "panels", cooldownMs: 90 },
        "sidebar.close": { group: "panels", cooldownMs: 90 },
        "tab.switch": { group: "panels", cooldownMs: 55 },
        "osd.volume": { group: "system", cooldownMs: 45 },
        "osd.brightness": { group: "system", cooldownMs: 45 },
        "osd.mute": { group: "system", cooldownMs: 60 },
        "notify.normal": { group: "system", cooldownMs: 150 },
        "notify.critical": { group: "system", cooldownMs: 150 },
        "notify.dismiss": { group: "system", cooldownMs: 60 },
        "timer.start": { group: "system", cooldownMs: 100 },
        "timer.pause": { group: "system", cooldownMs: 100 },
        "timer.complete": { group: "system", cooldownMs: 300 },
        "recorder.start": { group: "system", cooldownMs: 150 },
        "recorder.stop": { group: "system", cooldownMs: 150 },
        "lock.engage": { group: "system", cooldownMs: 300 },
        "lock.unlock": { group: "system", cooldownMs: 300 },
        "lock.error": { group: "system", cooldownMs: 150 },
        "device.connect": { group: "system", cooldownMs: 150 },
        "device.disconnect": { group: "system", cooldownMs: 150 },
        "power.profile": { group: "system", cooldownMs: 100 }
    })

    function _groupEnabled(group) {
        if (group === "hover") return ShellSettingsStore.soundHover
        if (group === "controls") return ShellSettingsStore.soundControls
        if (group === "panels") return ShellSettingsStore.soundPanels
        if (group === "system") return ShellSettingsStore.soundSystem
        return false
    }

    function _stopDaemon() {
        workerReady = false
        if (daemon.running) {
            daemon.write("quit\n")
            daemon.running = false
        }
    }

    onEnabledChanged: {
        if (_tearingDown) return
        if (enabled) {
            _restartAttempts = 0
            if (available && _scriptPath.length > 0 && _soundsDir.length > 0) {
                daemon.running = true
            }
        } else {
            _stopDaemon()
        }
    }

    Component.onCompleted: {
        if (enabled && available && _scriptPath.length > 0 && _soundsDir.length > 0) {
            daemon.running = true
        }
    }

    Component.onDestruction: {
        _tearingDown = true
        restartTimer.stop()
        // Readiness bindings no longer need to publish while the singleton is being destroyed.
        if (daemon.running) daemon.write("quit\n")
    }

    property Process daemon: Process {
        running: false
        stdinEnabled: true
        command: ["python3", "-B", root._scriptPath, root._soundsDir]
        stdout: SplitParser {
            onRead: data => {
                if (!root._tearingDown && data.trim() === "ready") root.workerReady = true
            }
        }
        stderr: SplitParser {
            onRead: data => console.warn("SoundEffects:", data.trim())
        }
        onExited: (code, status) => {
            if (root._tearingDown) return
            root.workerReady = false
            if (!root.enabled) return
            root._restartAttempts += 1
            if (root._restartAttempts >= 3) {
                root.available = false
                console.warn("SoundEffects daemon stopped (exit " + code + "), disabling")
            } else if (root.available) {
                restartTimer.restart()
            }
        }
    }

    property Timer restartTimer: Timer {
        interval: 500
        repeat: false
        onTriggered: {
            if (!root._tearingDown && root.enabled && root.available && !daemon.running) {
                daemon.running = true
            }
        }
    }

    function play(eventId) {
        if (!enabled || !available || volume <= 0) return false
        var meta = _events[eventId]
        if (!meta) return false
        if (!_groupEnabled(meta.group)) return false
        if (Audio.muted) return false
        if ((eventId === "notify.normal" || eventId === "notify.critical") && NotificationStore.dnd) return false

        var now = Date.now()
        var last = _lastPlayedMs[eventId] || 0
        if (now - last < meta.cooldownMs) return false
        _lastPlayedMs[eventId] = now

        if (!daemon.running) {
            daemon.running = true
            return false
        }
        daemon.write("play " + eventId + " " + volume.toFixed(3) + "\n")
        return true
    }
}
