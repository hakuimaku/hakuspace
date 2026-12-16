import QtQuick
import Quickshell
import Quickshell.Io
import "services"
import "ipc" as Ipc

ShellRoot {
    Ipc.SettingsObservationIpc { id: observationIpc }
    SettingsMutationFixture { id: mutationIpc }

    IpcHandler {
        target: "settingsFixture"
        function state(): string {
            var store = ShellSettingsStore
            return JSON.stringify({instance: Quickshell.instanceId, ready: store.ready, loading: store.loading,
                saving: store.saving, pending: store.reloadQueued, invalid: store.snapshotInvalid,
                active: store.values.sound, saved: store.savedValues.sound, dirty: store.dirty,
                conflicts: store.conflicts, canApply: store.canApply, daemon: SoundEffects.daemonState,
                compositorReady: observationIpc.compositorReady,
                guard: store.mutationTarget.startsWith("sound.") ? store.mutationTarget.slice(6) : store.mutationTarget, awaitingGrant: mutationIpc.awaitingGrant, commitWorker: mutationIpc.workerPid,
                revision: store.acceptedObservation ? store.acceptedObservation.revision : null})
        }
        function draft(key: string, json: string) { ShellSettingsStore.setValue("sound", key, JSON.parse(json)) }
        function apply() { ShellSettingsStore.apply() }
        function discard() { ShellSettingsStore.discard() }
        function reset() { ShellSettingsStore.reset() }
        function reload() { ShellSettingsStore.reload() }
        function reloadDelay(milliseconds: int) { ShellSettingsStore.reloadTimer.interval = milliseconds }
        function watch(enabled: bool) { ShellSettingsStore.preferenceWatch.watchChanges = enabled }
    }
}
