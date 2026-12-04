pragma Singleton
import QtQuick
import Quickshell
import "."

QtObject {
    id: root

    readonly property bool enabled: ShellSettingsStore.ready
        && ShellSettingsStore.soundEnabled
        && AppState.shellBackend === "hikai"
    readonly property real volume: Math.max(0.0, Math.min(1.0, ShellSettingsStore.soundVolume / 100.0))
    property bool available: true
    property var _engine: null
    property var _lastPlayedMs: ({})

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
        "workspace.switch": { group: "panels", cooldownMs: 65 },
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

    function _ensureEngine() {
        if (_engine || !available) return
        var comp = Qt.createComponent(Qt.resolvedUrl("sound/SoundEffectEngine.qml"))
        if (comp.status !== Component.Ready) {
            available = false
            console.warn("SoundEffects unavailable:", comp.errorString())
            return
        }
        _engine = comp.createObject(root, {
            baseUrl: Qt.resolvedUrl("../assets/sounds/obsidian/"),
            masterVolume: root.volume
        })
        if (!_engine) {
            available = false
        }
    }

    function _releaseEngine() {
        if (_engine) {
            _engine.destroy()
            _engine = null
        }
    }

    onEnabledChanged: {
        if (enabled) _ensureEngine()
        else _releaseEngine()
    }

    onVolumeChanged: {
        if (_engine) _engine.masterVolume = volume
    }

    Component.onCompleted: {
        if (enabled) _ensureEngine()
    }

    Component.onDestruction: _releaseEngine()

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

        _ensureEngine()
        if (!_engine) return false
        return _engine.play(eventId)
    }
}
