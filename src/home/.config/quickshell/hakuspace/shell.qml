//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "services"
import "components"
import "components/wallpaper" as Wallpaper
import "components/desktop" as Desktop

import "ipc" as Ipc

ShellRoot {
    id: root
    Component.onCompleted: BarTransitionState.hostActive = true
    // Stop wallpaper workers before Quickshell interrupts the departing configuration.
    Component.onDestruction: WallpaperService.shutdown()
    // Keep idle, sound, health and display hotplug recovery hooks resident at startup.
    readonly property bool nativeIdleEnabled: IdleService.enabled
    readonly property bool soundEffectsEnabled: SoundEffects.enabled
    readonly property bool shellHealthDegraded: ShellHealth.degraded
    readonly property bool displayRecoveryActive: DisplayService.hotplugRecoveryActive

    DesktopColorScheme {}

    // Bootstrap keeps all ordinary surfaces absent until the cover barrier.
    readonly property var hikaiScreenModel: ShellTransitionState.chromeEnabled ? Quickshell.screens : []

    // Consume the bootstrap guard once, including across in-process reloads.
    PersistentProperties {
        id: transitionMemory
        reloadableId: "hakuspace-shell-transition-bootstrap"
        property bool bootstrapComplete: false
        onLoaded: {
            if (bootstrapComplete) ShellTransitionState.chromeEnabled = true
        }
    }

    Connections {
        target: ShellTransitionState
        function onFinishedAndQuit() { Qt.quit() }
        function onChromeEnabledChanged() {
            if (ShellTransitionState.chromeEnabled) transitionMemory.bootstrapComplete = true
        }
    }

    PersistentProperties {
        id: notificationMemory
        reloadableId: "hakuspace-notification-records"
        property string recordsJson: "[]"
        property int nextKey: 1
        // Restore history before the native server activates.
        onLoaded: NotificationStore.start(notificationMemory)
    }

    Ipc.SystemIpc {
        id: systemIpc
    }

    Ipc.MediaIpc {}
    Ipc.NavigationIpc {}
    Ipc.SettingsObservationIpc {}
    Ipc.SettingsMutationOwner {}
    Ipc.UtilityIpc {}

    PersistentProperties {
        id: lockMemory
        reloadableId: "hakuspace-lock-state"
        property bool locked: false
        onLoaded: {
            if (locked && !LockState.locked) LockState.requestLock()
        }
    }

    Connections {
        target: LockState
        function onLockedChanged() {
            lockMemory.locked = LockState.locked
        }
    }



    LockSession { id: lockSession }

    // Classic instantiates neither the telemetry service nor its timers/processes.
    LazyLoader {
        active: AppState.shellBackend === "hikai"
        MemoryMaintenanceHost {
            hosts: ephemeralHosts.instances
            externalBusy: systemIpc.maintenanceBusy || lockSession.releaseActive
        }
    }

    Variants {
        model: root.hikaiScreenModel
        RoundedScreen {}
    }

    Variants {
        model: root.hikaiScreenModel
        LazyLoader {
            id: topBarLoader
            required property var modelData
            active: BarTransitionState.topWindowMapped
            TopBar { modelData: topBarLoader.modelData }
        }
    }

    Variants {
        model: root.hikaiScreenModel
        LazyLoader {
            id: leftBarLoader
            required property var modelData
            active: BarTransitionState.keepLeftBarMounted || BarTransitionState.leftWindowMapped
            LeftBar { modelData: leftBarLoader.modelData }
        }
    }

    // Separate hosts reuse the same app content without sharing enable policy.
    Variants {
        model: root.hikaiScreenModel
        LazyLoader {
            id: taskbarLoader
            required property var modelData
            active: BarTransitionState.bottomWindowMapped
            Taskbar { modelData: taskbarLoader.modelData }
        }
    }
    Variants {
        model: root.hikaiScreenModel
        LazyLoader {
            id: dockBarLoader
            required property var modelData
            active: ChromeLayout.dockbarActive || (!!item && item.keepMounted)
            DockBar { modelData: dockBarLoader.modelData }
        }
    }


    // Cava owns its audio processing and animated surfaces in a separate process.
    CavaRendererHost { service: CavaService; screens: root.hikaiScreenModel }

    // Enumerate screens cheaply and create heavy surfaces only while needed.
    Variants {
        id: ephemeralHosts
        model: root.hikaiScreenModel
        EphemeralSurfaces {}
    }

    Variants {
        model: root.hikaiScreenModel
        LazyLoader {
            id: desktopWidgetsLoader
            required property var modelData
            active: AppState.shellBackend === "hikai" && DesktopWidgetService.enabled
            Desktop.DesktopWidgetsWindow { modelData: desktopWidgetsLoader.modelData }
        }
    }

    // Persistent wallpaper renderers are independent from browser visibility.
    Variants {
        model: root.hikaiScreenModel
        Wallpaper.WallpaperSurface {}
    }

    Variants {
        model: root.hikaiScreenModel
        LazyLoader {
            id: barTransitionLoader
            required property var modelData
            active: BarTransitionState.active || BarTransitionState.overlayVisible
            BarTransitionOverlay { modelData: barTransitionLoader.modelData }
        }
    }

    // Map last so an active wipe sits above existing Hikai overlay panels.
    Variants {
        model: Quickshell.screens
        LazyLoader {
            id: shellTransitionLoader
            required property var modelData
            active: ShellTransitionState.active
            ShellTransitionOverlay { modelData: shellTransitionLoader.modelData }
        }
    }
}
