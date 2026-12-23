import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root
    // Only the main shell owns desktop preference changes, including covered cutovers.
    readonly property string scheme: ShellTransitionState.chromeEnabled && ShellSettingsStore.colorMode === "light"
                                     ? "prefer-light" : "prefer-dark"
    readonly property bool visualEcosystem: ShellSettingsStore.visualEcosystem
    readonly property bool visualEcosystemGtk: ShellSettingsStore.visualEcosystemGtk
    readonly property bool visualEcosystemIcons: ShellSettingsStore.visualEcosystemIcons
    readonly property bool visualEcosystemCursor: ShellSettingsStore.visualEcosystemCursor
    property bool prevEcosystem: ShellSettingsStore.visualEcosystem
    property bool prevEcosystemGtk: ShellSettingsStore.visualEcosystemGtk
    property bool prevEcosystemIcons: ShellSettingsStore.visualEcosystemIcons
    property bool prevEcosystemCursor: ShellSettingsStore.visualEcosystemCursor
    property bool ecosystemInitialized: false
    property bool syncPending: false
    property bool accentPending: false
    property bool forcePending: false
    readonly property string kittyPalette: JSON.stringify([scheme === "prefer-light" ? "light" : "dark",
                                                         String(Theme.surface), String(Theme.accent)])

    // Serialize writes and let the latest preview win after an in-flight request.
    function sync(syncAccent, forceManaged) {
        if (!ShellSettingsStore.ready || !writer || writer.running) return
        if (SystemAppearanceStore.saving || ShellSettingsStore.saving) {
            syncPending = true
            accentPending = accentPending || !!syncAccent
            forcePending = forcePending || !!forceManaged
            return
        }
        syncAccent = syncAccent || accentPending
        forceManaged = forceManaged || forcePending
        syncPending = false
        accentPending = false
        forcePending = false
        var anyEco = visualEcosystem && (visualEcosystemGtk || visualEcosystemIcons || visualEcosystemCursor)
        writer.requestedScheme = scheme
        writer.requestedEcosystem = visualEcosystem
        writer.requestedGtk = visualEcosystemGtk
        writer.requestedIcons = visualEcosystemIcons
        writer.requestedCursor = visualEcosystemCursor
        writer.requestedForce = !!forceManaged
        if (!anyEco) {
            writer.command = ["gsettings", "set", "org.gnome.desktop.interface", "color-scheme", scheme]
        } else {
            var mode = scheme === "prefer-light" ? "light" : "dark"
            var applyCmd = forceManaged
                ? 'gsettings set org.gnome.desktop.interface color-scheme "$1" && bash "$2" apply-mode "$3" --force-managed'
                : 'gsettings set org.gnome.desktop.interface color-scheme "$1" && bash "$2" apply-mode "$3"'
            if (syncAccent && visualEcosystemIcons) {
                applyCmd += ' && exec bash "$2" sync-accent'
            }
            writer.command = ["sh", "-c", applyCmd, "--", scheme, Env.binDir + "/appearance_ctl.sh", mode]
        }
        writer.running = true
    }

    function snapshotEcosystem() {
        prevEcosystem = visualEcosystem
        prevEcosystemGtk = visualEcosystemGtk
        prevEcosystemIcons = visualEcosystemIcons
        prevEcosystemCursor = visualEcosystemCursor
    }

    function handleEcosystemChange() {
        if (!ShellSettingsStore.ready) return
        if (!ecosystemInitialized) {
            ecosystemInitialized = true
            snapshotEcosystem()
            return
        }
        var turnedOnMaster = !prevEcosystem && visualEcosystem
        var turnedOnChild = visualEcosystem && (
            (!prevEcosystemGtk && visualEcosystemGtk) ||
            (!prevEcosystemIcons && visualEcosystemIcons) ||
            (!prevEcosystemCursor && visualEcosystemCursor)
        )
        var shouldSyncAccent = turnedOnMaster || (!prevEcosystemIcons && visualEcosystemIcons)
        snapshotEcosystem()
        if (turnedOnMaster || turnedOnChild) {
            sync(shouldSyncAccent && visualEcosystemIcons, true)
        }
    }

    onSchemeChanged: sync(false, false)
    onVisualEcosystemChanged: handleEcosystemChange()
    onVisualEcosystemGtkChanged: handleEcosystemChange()
    onVisualEcosystemIconsChanged: handleEcosystemChange()
    onVisualEcosystemCursorChanged: handleEcosystemChange()
    Component.onCompleted: {
        if (ShellSettingsStore.ready) {
            ecosystemInitialized = true
            snapshotEcosystem()
        }
        sync(false, false)
        syncKitty()
    }
    onKittyPaletteChanged: syncKitty()

    // Keep live surface and accent previews serialized across mode reversals.
    function syncKitty() {
        if (!ShellSettingsStore.ready || !kittyWriter || kittyWriter.running) return
        kittyWriter.requestedPalette = kittyPalette
        kittyWriter.command = ["python3", Env.binDir + "/kitty_theme_ctl.py"].concat(JSON.parse(kittyPalette))
        kittyWriter.running = true
    }

    property Connections appearanceWrites: Connections {
        target: SystemAppearanceStore
        function onSavingChanged() { if (!SystemAppearanceStore.saving && root.syncPending) root.sync(false, false) }
    }
    property Connections settings: Connections {
        target: ShellSettingsStore
        function onSavingChanged() { if (!ShellSettingsStore.saving && root.syncPending) root.sync(false, false) }
        function onReadyChanged() {
            if (ShellSettingsStore.ready && !root.ecosystemInitialized) {
                root.ecosystemInitialized = true
                root.snapshotEcosystem()
            }
            root.sync(false, false)
            root.syncKitty()
        }
    }
    property Process kittyWriter: Process {
        property string requestedPalette: ""
        stderr: StdioCollector { id: kittyError }
        onExited: (code, status) => {
            if (code !== 0) console.warn("Could not synchronize Kitty theme: " + kittyError.text.trim())
            if (requestedPalette !== root.kittyPalette) root.syncKitty()
        }
    }
    property Process writer: Process {
        onRunningChanged: SystemAppearanceStore.ecosystemApplying = running
        property string requestedScheme: ""
        property bool requestedEcosystem: true
        property bool requestedGtk: true
        property bool requestedIcons: true
        property bool requestedCursor: true
        property bool requestedForce: false
        stderr: StdioCollector { id: errorOutput }
        onExited: (code, status) => {
            if (code !== 0) console.warn("Could not synchronize desktop color scheme: " + errorOutput.text.trim())
            var turnedOn = (!requestedEcosystem && root.visualEcosystem)
                || (root.visualEcosystem && (
                    (!requestedGtk && root.visualEcosystemGtk) ||
                    (!requestedIcons && root.visualEcosystemIcons) ||
                    (!requestedCursor && root.visualEcosystemCursor)
                ))
            if (requestedScheme !== root.scheme || turnedOn) {
                var wantAccent = turnedOn && root.visualEcosystemIcons
                root.sync(wantAccent, turnedOn)
            } else {
                Theme.reloadTray(requestedIcons || requestedForce)
                if (code === 0) SystemAppearanceStore.refresh()
            }
        }
    }
}
