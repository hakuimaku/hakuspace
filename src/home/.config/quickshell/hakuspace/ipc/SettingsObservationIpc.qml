import QtQuick
import Quickshell
import Quickshell.Io
import "../services"
import "../services/WM"

Scope {
    id: root
    readonly property bool compositorReady: !!WM.backendItem && WM.workspaces.length > 0
    readonly property var fields: Object.freeze({
        "shell.sound.volume": "volume",
        "shell.sound.controls": "controls",
        "shell.sound.hover": "hover"
    })

    IpcHandler {
        target: "hikaiSettingsObservation"
        function observeV1(nonce: string, requested: string): string {
            if (!/^[0-9a-f]{32}$/.test(nonce) || requested.length > 72) return ""
            var ids = requested.split(",")
            if (ids.length > 3 || new Set(ids).size !== ids.length ||
                    ids.some(id => !Object.prototype.hasOwnProperty.call(root.fields, id))) return ""
            var store = ShellSettingsStore
            var observation = store.acceptedObservation
            return JSON.stringify({
                version: 1, provider: "hakuspace.hikai.sound", nonce: nonce,
                instance: Quickshell.instanceId, shell_id: Quickshell.shellId, pid: Quickshell.processId,
                shell: AppState.shellBackend, compositor: WM.backendName,
                wayland: /^wayland(?:-|$)/.test(Qt.platform.pluginName) && Quickshell.screens.length > 0,
                compositor_ready: root.compositorReady,
                ready: store.ready, loading: store.loading, saving: store.saving, pending: store.reloadQueued,
                dirty: store.dirty, conflicted: !!store.conflictMessage, invalid: store.snapshotInvalid,
                canonical: observation ? observation.canonical : null,
                revision: observation ? observation.revision : null, source: observation ? observation.source : null,
                sound: {
                    master: store.soundEnabled, enabled: SoundEffects.enabled, available: SoundEffects.available,
                    master_draft: store.values.sound.enabled !== store.savedValues.sound.enabled,
                    daemon: SoundEffects.daemonState,
                    mute: Audio.volume < 0 ? "unknown" : Audio.muted ? "reported_muted" : "reported_unmuted"
                },
                settings: ids.map(function(id) {
                    var key = root.fields[id]
                    return {
                        id: id,
                        value: key === "volume" ? Math.round(SoundEffects.volume * 100) : SoundEffects._groupEnabled(key),
                        draft: store.values.sound[key] !== store.savedValues.sound[key],
                        conflict: store.conflicts["sound." + key] === true
                    }
                }),
                sampled_ms: Date.now()
            })
        }
    }
}
