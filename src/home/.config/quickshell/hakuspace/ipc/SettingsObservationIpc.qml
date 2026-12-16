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
        "shell.sound.hover": "hover",
        "shell.sound.system": "system",
        "shell.sound.panels": "panels"
    })

    function sample(nonce, requested, version) {
        const extended = version === 2
        if (!/^[0-9a-f]{32}$/.test(nonce) || requested.length > (extended ? 95 : 72)) return ""
        const ids = requested.split(",")
        if (ids.length > (extended ? 5 : 3) || new Set(ids).size !== ids.length ||
                ids.some(id => !Object.prototype.hasOwnProperty.call(root.fields, id)
                    || (!extended && (id === "shell.sound.system" || id === "shell.sound.panels")))) return ""
        var store = ShellSettingsStore
        var observation = store.acceptedObservation
        return JSON.stringify({
            version: version, provider: "hakuspace.hikai.sound", nonce: nonce,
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

    IpcHandler {
        target: "hikaiSettingsObservation"
        function observeV1(nonce: string, requested: string): string {
            return root.sample(nonce, requested, 1)
        }
        function observeV2(nonce: string, requested: string): string {
            return root.sample(nonce, requested, 2)
        }
    }

    IpcHandler {
        target: "hikaiGeometryObservation"
        function observeV1(nonce: string, requested: string): string {
            const keys = ["appearance.baseRadius", "roundedScreen.radius"]
            if (!/^[0-9a-f]{32}$/.test(nonce) || requested.length > 96) return ""
            const ids = requested.split(",")
            if (ids.length > keys.length || new Set(ids).size !== ids.length ||
                    ids.some(id => !id.startsWith("shell.") || !keys.includes(id.slice(6)))) return ""
            const store = ShellSettingsStore
            const accepted = store.acceptedObservation
            return JSON.stringify({
                version: 1, provider: "hakuspace.hikai.geometry", nonce: nonce,
                instance: Quickshell.instanceId, shell_id: Quickshell.shellId, pid: Quickshell.processId,
                shell: AppState.shellBackend, compositor: WM.backendName,
                wayland: /^wayland(?:-|$)/.test(Qt.platform.pluginName),
                compositor_ready: root.compositorReady,
                ready: store.ready, loading: store.loading, saving: store.saving, pending: store.reloadQueued,
                dirty: store.dirty, conflicted: !!store.conflictMessage, invalid: store.snapshotInvalid,
                canonical: accepted ? accepted.canonical : null,
                revision: accepted ? accepted.revision : null, source: accepted ? accepted.source : null,
                stable: GeometrySettingsState.stable,
                settings: ids.map(id => {
                    const key = id.slice(6)
                    return {id: id, value: GeometrySettingsState.value(key), draft: GeometrySettingsState.draft(key),
                            conflict: store.conflicts[key] === true,
                            dependencies_clean: GeometrySettingsState.guardsClean(key),
                            consumer: GeometrySettingsState.evidence(key)}
                }),
                sampled_ms: Date.now()
            })
        }
    }

    IpcHandler {
        target: "hikaiChromeObservation"
        function observeV1(nonce: string, requested: string): string {
            return root.chromeSample(nonce, requested, false)
        }
    }
    IpcHandler {
        target: "hikaiVisualObservation"
        function observeV1(nonce: string, requested: string): string {
            return root.chromeSample(nonce, requested, true)
        }
    }
    function chromeSample(nonce, requested, visual) {
        const keys = visual ? ChromeSettingsState.visualKeys : ChromeSettingsState.keys
        if (!/^[0-9a-f]{32}$/.test(nonce) || requested.length > 144) return ""
        const ids = requested.split(",")
        if (ids.length > keys.length || new Set(ids).size !== ids.length ||
                ids.some(id => !id.startsWith("shell.") || !keys.includes(id.slice(6)))) return ""
        const store = ShellSettingsStore
        const accepted = store.acceptedObservation
        return JSON.stringify({
            version: 1, provider: visual ? "hakuspace.hikai.visual-effects" : "hakuspace.hikai.chrome", nonce: nonce,
            instance: Quickshell.instanceId, shell_id: Quickshell.shellId, pid: Quickshell.processId,
            shell: AppState.shellBackend, compositor: WM.backendName,
            wayland: /^wayland(?:-|$)/.test(Qt.platform.pluginName),
            compositor_ready: root.compositorReady,
            ready: store.ready, loading: store.loading, saving: store.saving, pending: store.reloadQueued,
            dirty: store.dirty, conflicted: !!store.conflictMessage, invalid: store.snapshotInvalid,
            canonical: accepted ? accepted.canonical : null,
            revision: accepted ? accepted.revision : null, source: accepted ? accepted.source : null,
            stable: ChromeSettingsState.settled,
            settings: ids.map(id => {
                const key = id.slice(6)
                return {id: id, value: ChromeSettingsState.preference(key, store.values), draft: ChromeSettingsState.draft(key),
                        conflict: store.conflicts[key] === true,
                        dependencies_clean: visual ? ChromeSettingsState.visualDependenciesClean(key) : ChromeSettingsState.dependenciesClean(),
                        consumer: visual ? ChromeSettingsState.visualEvidence(key) : ChromeSettingsState.evidence(key)}
            }),
            sampled_ms: Date.now()
        })
    }
}
