pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root

    property string activePanel: ""
    // Route the standalone image workspace to its owning output.
    property string imageEditorScreenName: ""
    // Keep keyboard ownership separate from persistent surface visibility.
    property string interactionOwner: ""
    property string interactionScreenName: ""
    signal interactionReleasing(string owner, string screenName)

    // Release the previous lease synchronously before announcing the new owner.
    function claimInteraction(owner, screenName) {
        if (interactionOwner === owner && interactionScreenName === screenName) return
        if (owner && owner !== "desktopWidgetDrawer") closeDesktopWidgetDrawer()
        interactionReleasing(interactionOwner, interactionScreenName)
        interactionOwner = ""
        interactionScreenName = screenName || ""
        interactionOwner = owner
    }

    // Native file dialogs need a normal application window above the requesting layer.
    property string nativeDialogOwner: ""
    property string nativeDialogScreenName: ""
    property int nativeDialogSerial: 0
    property string avatarReturnScreenName: ""
    property var avatarReturnAnchorRect: null
    property string wallpaperReturnScreenName: ""
    property string wallpaperReturnPresentation: ""
    signal nativeDialogFinished(string owner, string screenName)
    readonly property bool nativeDialogOpen: nativeDialogOwner.length > 0

    // Close Dashboard before opening the avatar chooser, then return to it afterwards.
    function beginDashboardAvatarPicker() {
        if (activePanel !== "navigation" || nativeDialogOpen) return 0
        var screenName = navigationScreenName
        if (!screenName) return 0
        avatarReturnScreenName = screenName
        avatarReturnAnchorRect = navigationAnchorRect
        closeNavigation()
        ++nativeDialogSerial
        nativeDialogScreenName = screenName
        nativeDialogOwner = "avatarPicker"
        claimInteraction("nativeDialog", screenName)
        return nativeDialogSerial
    }

    function clearDashboardAvatarReturn() {
        avatarReturnScreenName = ""
        avatarReturnAnchorRect = null
    }

    function reopenDashboardAfterAvatar() {
        var screenName = avatarReturnScreenName
        var anchorRect = avatarReturnAnchorRect
        clearDashboardAvatarReturn()
        if (!screenName || activePanel || !Quickshell.screens.length) return false
        var exists = Quickshell.screens.some(function(s) { return s.name === screenName })
        if (!exists) {
            screenName = Quickshell.screens[0].name
            anchorRect = null
        }
        openNavigation(screenName, anchorRect)
        beginNavigationHandoff("dashboard")
        return true
    }

    // Preserve the active wallpaper presentation so the editor returns to the same mode.
    function beginWallpaperEdit(screenName, presentation) {
        wallpaperReturnScreenName = screenName || wallpaperScreenName
        wallpaperReturnPresentation = presentation === "workspace" ? "workspace" : "quick"
    }

    function clearWallpaperEditReturn() {
        wallpaperReturnScreenName = ""
        wallpaperReturnPresentation = ""
    }

    function reopenWallpaperAfterEdit(savedPath) {
        var screenName = wallpaperReturnScreenName
        var presentation = wallpaperReturnPresentation
        clearWallpaperEditReturn()
        if (savedPath) WallpaperLibrary.pendingSelectPath = savedPath
        if (!screenName || activePanel || !Quickshell.screens.length) {
            if (savedPath) WallpaperLibrary.refresh()
            return false
        }
        var exists = Quickshell.screens.some(function(s) { return s.name === screenName })
        if (!exists) screenName = Quickshell.screens[0].name
        openWallpaperPresentation(screenName, presentation || "quick")
        return true
    }

    // Suspend the layer's keyboard lease without closing its draft-owning surface.
    function beginNativeDialog(owner) {
        var isActive = owner === "settings" ? settingsOpen
            : activePanel === owner
        if (nativeDialogOpen || !isActive) return 0
        nativeDialogOwner = owner
        nativeDialogScreenName = owner === "settings" ? settingsScreenName
            : interactionScreenName
        ++nativeDialogSerial
        claimInteraction("nativeDialog", nativeDialogScreenName)
        return nativeDialogSerial
    }

    // A stale dialog callback cannot restore focus on a replaced surface or output.
    function endNativeDialog(serial) {
        if (!nativeDialogOpen || serial !== nativeDialogSerial) return
        var owner = nativeDialogOwner
        var screenName = nativeDialogScreenName
        nativeDialogOwner = ""
        nativeDialogScreenName = ""
        var stillOpen = owner === "settings" ? settingsOpen
            : activePanel === owner
        if (interactionOwner === "nativeDialog") {
            if (stillOpen) claimInteraction(owner, screenName)
            else releaseInteraction("nativeDialog", screenName)
        }
        nativeDialogFinished(owner, screenName)
    }

    // Match both surface and output so a stale monitor cannot keep focus.
    function ownsInteraction(owner, screenName) {
        return interactionOwner === owner && interactionScreenName === screenName
    }

    // Only the current owner can release its lease.
    function releaseInteraction(owner, screenName) {
        if (ownsInteraction(owner, screenName)) claimInteraction("", "")
    }

    property string navigationMode: "closed"
    property string _prevNavigationMode: "closed"
    onNavigationModeChanged: {
        var prev = _prevNavigationMode
        var next = navigationMode
        if (next === prev) return
        _prevNavigationMode = next
        if (next === "handoff-dashboard") {
            SoundEffects.play("dashboard.open")
        } else if (next === "handoff-sidebar") {
            SoundEffects.play("sidebar.open")
        } else if (next === "open" || (next === "closed" && activePanel === "")) {
            if (prev === "handoff-dashboard") SoundEffects.play("dashboard.close")
            else if (prev === "handoff-sidebar") SoundEffects.play("sidebar.close")
        }
    }
    property string navigationScreenName: ""
    // Visual ownership intentionally outlives logical navigation state while
    // the close morph finishes, so TopBar left modules do not reappear under
    // an in-flight Navigation surface.
    property string navigationVisualScreenName: ""
    property bool navigationWorkspaceReturnReady: false
    property bool dashboardVisuallyActive: false
    // Captured module anchors use target-screen coordinates.
    property var navigationAnchorRect: null
    property var trayMenu: null
    property var appMenu: null
    property var notificationPanel: null
    // Select the root page independently of HakuMenu's retained submode.
    readonly property var hakuPanelTabs: ["hakumenu", "controlCenter", "taskManager"]
    property string hakuPanelTab: "hakumenu"
    onHakuPanelTabChanged: {
        if (activePanel === "hakumenu") SoundEffects.play("tab.switch")
    }
    property string hakuMenuMode: "closed"
    property string hakuMenuScreenName: ""
    // Retain the source-selected presentation for the current menu lifetime.
    property string hakuMenuStyle: "topFlare"
    property var hakuMenuAnchorRect: null
    // Keep the trigger owner separate from its visual attachment edge.
    property string hakuMenuSource: ""
    signal hakuMenuReturnRequested(string screenName)
    property string hakuMenuQuery: ""
    property string hakuMenuSelectionLabel: ""
    property bool hakuMenuPerformancePinned: false
    // Carry the requested domain until its Settings panel can select it.
    property string settingsGroup: ""
    // Wallpaper presentation shares one interaction owner and output.
    property string wallpaperPresentation: "closed"
    readonly property bool wallpaperQuickActive: activePanel === "wallpaper" && wallpaperPresentation === "quick"
    readonly property bool wallpaperWorkspaceActive: activePanel === "wallpaper" && wallpaperPresentation === "workspace"
    property string wallpaperScreenName: ""
    property bool wallpaperCloseRequested: false
    // Preserve the source menu's actual screen rectangle for a single geometry handoff.
    property string actionMenuScreenName: ""
    property string actionMenuFlow: ""
    property bool actionMenuCloseRequested: false
    // Keep Settings independent of mutually exclusive panels so it stays open across outside clicks and other layers.
    property bool settingsOpen: false
    property string settingsScreenName: ""
    property string settingsReturnScreenName: ""
    property string settingsReturnCategory: ""
    property var settingsPendingExternalCmd: null
    // Keep the pinned note independent of mutually exclusive panels.
    property bool tempNoteOpen: false
    // Assign the shared scratch editor to exactly one output.
    property string tempNoteScreenName: ""
    // Full-screen modal masks leave visible pinned-note pixels available for pointer handoff.
    property rect tempNoteRect: Qt.rect(0, 0, 0, 0)
    // Let the owning overlay flush and reset before hiding or transferring it.
    signal tempNoteClosing(string screenName)
    // Transfer keyboard input only after an explicit note focus request.
    signal tempNoteFocusRequested(string screenName)
    // Keep the Task Manager visible independently of mutually exclusive panels.
    property bool taskManagerOpen: false
    property string taskManagerScreenName: ""
    // Use the shared clockwise panel anchors: left by default, top for HakuMenu.
    property int taskManagerRevealPosition: 8
    property rect taskManagerRect: Qt.rect(0, 0, 0, 0)
    signal taskManagerClosing(string screenName)
    signal taskManagerFocusRequested(string screenName)
    readonly property string hakuMenuTabLabel: hakuPanelTab === "taskManager" ? "Performance"
                                                   : hakuPanelTab === "controlCenter" ? "Hub"
                                                   : hakuMenuMode === "general" ? "General"
                                                   : hakuMenuMode === "drun" ? "Drun"
                                                   : hakuMenuMode === "theme" ? "Theme"
                                                   : ""
    readonly property string hakuMenuBreadcrumb: hakuPanelTab !== "hakumenu"
                                                  ? hakuMenuTabLabel
                                                  : (hakuMenuSelectionLabel.length > 0
                                                     ? hakuMenuTabLabel + " → " + hakuMenuSelectionLabel
                                                     : hakuMenuTabLabel)


    // Clear captured transient anchors before transferring status ownership.
    property Connections chromeConnections: Connections {
        target: ChromeLayout
        function onDockbarActiveChanged() {
            if (!ChromeLayout.dockbarActive && root.hakuMenuSource === "dockbar" && root.hakuMenuMode !== "theme") root.closeHakuMenu()
        }
        function onStatusEdgeChanged() {
            TooltipManager.dismiss()
            root.closeTrayMenu()
            root.closeNotifications()
            if (root.hakuMenuMode !== "theme") root.closeHakuMenu()
            root.closeNavigation()
        }
    }

    // Open the note on one output, finishing any previous ownership first.
    function openTempNote(screenName) {
        if (tempNoteOpen && tempNoteScreenName === screenName) { tempNoteFocusRequested(screenName); return }
        if (activePanel === "navigation") closeNavigation()
        if (tempNoteOpen) closeTempNote()
        tempNoteScreenName = screenName
        tempNoteOpen = true
        tempNoteFocusRequested(screenName)
    }

    // Flush the owning overlay before clearing its visibility and ownership.
    function closeTempNote() {
        if (!tempNoteOpen) return
        tempNoteClosing(tempNoteScreenName)
        tempNoteOpen = false
        tempNoteRect = Qt.rect(0, 0, 0, 0)
        releaseInteraction("tempNote", tempNoteScreenName)
        tempNoteScreenName = ""
    }

    // Close on the same output or transfer ownership to the requested output.
    function toggleTempNote(screenName) {
        if (tempNoteOpen && tempNoteScreenName === screenName) closeTempNote()
        else openTempNote(screenName)
    }

    // Clear ownership when its output disappears.
    function closeTempNoteIfScreen(screenName) {
        if (tempNoteScreenName === screenName) closeTempNote()
    }

    // Open or transfer the utility without closing other floating surfaces.
    function openTaskManager(screenName, revealPosition) {
        if (!screenName) return
        if (taskManagerOpen && taskManagerScreenName === screenName) { taskManagerFocusRequested(screenName); return }
        if (activePanel === "navigation") closeNavigation()
        if (taskManagerOpen) closeTaskManager()
        taskManagerRevealPosition = Number.isInteger(revealPosition) && revealPosition >= 1 && revealPosition <= 8 ? revealPosition : 8
        taskManagerScreenName = screenName
        taskManagerOpen = true
        taskManagerFocusRequested(screenName)
    }

    // Hand the menu's output and keyboard ownership to the standalone utility.
    function openTaskManagerFromHakuMenu() {
        var screenName = hakuMenuScreenName
        if (!screenName || !Quickshell.screens.some(output => output.name === screenName)) return
        if (taskManagerOpen && taskManagerScreenName !== screenName) closeTaskManager()
        TaskManagerService.beginHandoff(screenName)
        closeHakuMenu()
        openTaskManager(screenName, 2)
    }

    // Notify the visual owner before releasing visibility and input ownership.
    function closeTaskManager() {
        TaskManagerService.finishHandoff()
        if (!taskManagerOpen) return
        taskManagerClosing(taskManagerScreenName)
        taskManagerOpen = false
        taskManagerRect = Qt.rect(0, 0, 0, 0)
        releaseInteraction("taskManager", taskManagerScreenName)
        taskManagerScreenName = ""
    }

    // Toggle on the current output or transfer to another output.
    function toggleTaskManager(screenName) {
        if (taskManagerOpen && taskManagerScreenName === screenName) closeTaskManager()
        else openTaskManager(screenName)
    }

    // Output destruction must not close a newer owner on another screen.
    function closeTaskManagerIfScreen(screenName) {
        if (taskManagerScreenName === screenName) closeTaskManager()
    }

    // Preserve pointer ownership when the Leftbar logo returns from its proxy.
    signal navigationLogoReturning(string screenName, bool pointerInside)

    // Opens navigation surface with anchor coordinates and updates active panel.
    function openNavigation(screenName, anchorRect) {
        if (activePanel === "navigation" && navigationScreenName === screenName && navigationMode !== "closed")
            return
        navigationWorkspaceReturnReady = false
        navigationAnchorRect = anchorRect || ScreenGeometry.fallbackModuleAnchor(screenName, Theme.pad, Theme.fontSize * 1.8)
        navigationScreenName = screenName
        navigationVisualScreenName = screenName
        navigationMode = "open"
        claimInteraction("navigation", screenName)
        activePanel = "navigation"
    }

    // Toggles navigation panel visibility for the specified screen.
    function toggleNavigation(screenName, anchorRect) {
        if (navigationMode !== "closed" && navigationScreenName === screenName) {
            closeNavigation()
            return
        }
        openNavigation(screenName, anchorRect)
    }

    // Transitions navigation mode into handoff state for dashboard, sidebar, or settings.
    function beginNavigationHandoff(target) {
        if (activePanel !== "navigation") return
        if (target !== "dashboard" && target !== "sidebar" && target !== "settings") return
        navigationMode = "handoff-" + target
    }

    // Cancels active handoff transition and returns navigation mode to open.
    function cancelNavigationHandoff() {
        if (activePanel === "navigation" && navigationMode.indexOf("handoff-") === 0) {
            navigationMode = "open"
            dashboardVisuallyActive = false
        }
    }

    // Closes navigation surface and clears active navigation coordinates and mode.
    function closeNavigation() {
        if (activePanel === "navigation") activePanel = ""
        navigationMode = "closed"
        navigationScreenName = ""
        dashboardVisuallyActive = false
        navigationAnchorRect = null
    }

    // Cleans up visual ownership after navigation close morph finishes on screen.
    function finishNavigationVisual(screenName) {
        if (navigationVisualScreenName !== screenName) return
        // A reopen on the same screen wins over a stale close-animation finish.
        if (activePanel === "navigation" && navigationScreenName === screenName) return
        navigationVisualScreenName = ""
        navigationWorkspaceReturnReady = false
        dashboardVisuallyActive = false
    }

    // Closes navigation if currently active on the matching screen.
    function closeNavigationIfScreen(screenName) {
        if (navigationScreenName === screenName) closeNavigation()
        else if (navigationVisualScreenName === screenName && activePanel !== "navigation")
            navigationVisualScreenName = ""
    }

    // Resolve source availability once; hosts never choose a presentation themselves.
    function resolveHakuMenuPresentation(source) {
        if (!source || source === "default") return ChromeLayout.defaultHakuMenuPresentation
        if (source === "edge") return ChromeLayout.topEdgeHakuMenuEnabled ? "topFlare" : ""
        if (source === "taskbar") return ChromeLayout.taskbarMode ? "bottomFlare" : ""
        if (source === "dockbar") return ChromeLayout.dockbarActive ? "bottomFlare" : ""
        return ""
    }

    // Open an available source with its interaction anchor or topology fallback.
    function openHakuMenu(screenName, mode, source, anchorRect) {
        var presentation = resolveHakuMenuPresentation(source)
        if (!presentation) return
        var captured = anchorRect
            && [anchorRect.x, anchorRect.y, anchorRect.width, anchorRect.height].every(Number.isFinite)
            && anchorRect.width > 0 && anchorRect.height > 0
            ? {x: anchorRect.x, y: anchorRect.y, width: anchorRect.width, height: anchorRect.height} : null
        if (source === "dockbar" && !captured) return
        hakuMenuStyle = presentation
        hakuMenuSource = source || "default"
        hakuMenuAnchorRect = captured
        if (!hakuMenuAnchorRect) {
            for (var output of Quickshell.screens) if (output.name === screenName) {
                var size = ShellSettingsStore.dockIconSize
                hakuMenuAnchorRect = presentation === "topFlare"
                    ? {x: output.width * 0.4, y: 0, width: output.width * 0.2, height: 4}
                    : {x: (output.width - size) / 2, y: output.height - ScreenGeometry.taskbarHeight + 4,
                        width: size, height: size}
                break
            }
        }
        hakuMenuScreenName = screenName
        hakuPanelTab = "hakumenu"
        claimInteraction("hakumenu", screenName)
        hakuMenuMode = (mode === "drun" || mode === "theme" || mode === "general") ? mode : "general"
        hakuMenuQuery = ""
        hakuMenuSelectionLabel = ""
        activePanel = "hakumenu"
    }

    // Toggle matching ownership; a different source presentation replaces the menu.
    function toggleHakuMenu(screenName, mode, source, anchorRect) {
        var nextStyle = resolveHakuMenuPresentation(source)
        if (!nextStyle) return
        if (activePanel === "hakumenu" && hakuMenuScreenName === screenName && hakuMenuStyle === nextStyle) closeHakuMenu()
        else openHakuMenu(screenName, mode, source, anchorRect)
    }

    // Switch root pages without changing the panel or HakuMenu submode.
    function setHakuPanelTab(tab) {
        if (hakuPanelTabs.indexOf(tab) < 0) return
        hakuPanelTab = tab
    }

    // Switches HakuMenu tab mode (general, drun, theme).
    function setHakuMenuMode(mode) {
        if (mode !== "general" && mode !== "drun" && mode !== "theme") return
        if (activePanel !== "hakumenu") return
        hakuMenuMode = mode
        hakuMenuSelectionLabel = ""
    }

    // Sets breadcrumb selection label for the active HakuMenu entry.
    function setHakuMenuSelectionLabel(label) {
        if (activePanel !== "hakumenu") return
        hakuMenuSelectionLabel = label || ""
    }

    // Updates HakuMenu search query and auto-switches mode based on prefix trigger.
    function setHakuMenuQuery(query) {
        if (hakuPanelTab !== "hakumenu") return
        hakuMenuQuery = query
        if (activePanel !== "hakumenu" || query.length === 0) return

        var nextMode = query.charAt(0) === ">" ? "general"
                     : query.charAt(0) === "~" ? "theme"
                     : "drun"
        if (hakuMenuMode !== nextMode) {
            hakuMenuMode = nextMode
            hakuMenuSelectionLabel = ""
        }
    }

    // Let the owning host reveal itself before the menu releases interaction.
    function returnFromHakuMenu() {
        if (activePanel !== "hakumenu" || !hakuMenuScreenName) return
        hakuMenuReturnRequested(hakuMenuScreenName)
        closeHakuMenu()
    }

    // Toggle pin state for keeping HakuMenu open on the Performance tab when the pointer exits.
    function toggleHakuMenuPerformancePinned() {
        hakuMenuPerformancePinned = !hakuMenuPerformancePinned
    }

    // Closes HakuMenu panel and resets query and selection state.
    function closeHakuMenu() {
        if (activePanel === "hakumenu") activePanel = ""
        hakuMenuMode = "closed"
        hakuPanelTab = "hakumenu"
        hakuMenuScreenName = ""
        hakuMenuQuery = ""
        hakuMenuSelectionLabel = ""
        hakuMenuPerformancePinned = false
        hakuMenuStyle = "topFlare"
        hakuMenuAnchorRect = null
        hakuMenuSource = ""
    }

    // Closes HakuMenu if active on the specified screen.
    function closeHakuMenuIfScreen(screenName) {
        if (hakuMenuScreenName === screenName) closeHakuMenu()
    }

    // Match wallpaper workspace ownership to one output.
    function wallpaperWorkspaceActiveFor(screenName) {
        return wallpaperWorkspaceActive && wallpaperScreenName === screenName
    }

    // Open either presentation without rescanning an existing browsing session.
    function openWallpaperPresentation(screenName, presentation) {
        if (!screenName) return
        if (activePanel !== "wallpaper") WallpaperLibrary.refresh()
        wallpaperCloseRequested = false
        wallpaperScreenName = screenName
        wallpaperPresentation = presentation
        TooltipManager.dismiss()
        claimInteraction("wallpaper", screenName)
        activePanel = "wallpaper"
    }

    // Existing menu and IPC callers open the quick overlay.
    function openWallpaper(screenName) { openWallpaperQuick(screenName) }
    function openWallpaperQuick(screenName) { openWallpaperPresentation(screenName, "quick") }
    function openWallpaperWorkspace(screenName) { openWallpaperPresentation(screenName, "workspace") }

    // Enter workspace without replacing the shared browsing session.
    function enterWallpaperWorkspace() {
        if (activePanel === "wallpaper") openWallpaperWorkspace(wallpaperScreenName)
    }
    function leaveWallpaperWorkspace() {
        if (wallpaperWorkspaceActive) closeWallpaper()
    }

    // Repeating the same shortcut reverses dismissal or closes its presentation.
    function toggleWallpaperPresentation(screenName, presentation) {
        if (activePanel === "wallpaper" && wallpaperScreenName === screenName && wallpaperPresentation === presentation) {
            if (wallpaperCloseRequested) wallpaperCloseRequested = false
            else closeWallpaper()
        } else openWallpaperPresentation(screenName, presentation)
    }
    function toggleWallpaper(screenName) { toggleWallpaperQuick(screenName) }
    function toggleWallpaperQuick(screenName) { toggleWallpaperPresentation(screenName, "quick") }
    function toggleWallpaperWorkspace(screenName) { toggleWallpaperPresentation(screenName, "workspace") }

    // The visual owner releases the surface after its closing animation finishes.
    function closeWallpaper() {
        if (activePanel === "wallpaper") wallpaperCloseRequested = true
    }
    function finishCloseWallpaper(screenName) {
        if (activePanel !== "wallpaper" || wallpaperScreenName !== screenName) return
        activePanel = ""
    }

    // Output removal cannot leave a presentation or keyboard lease behind.
    function forceCloseWallpaperIfScreen(screenName) {
        if (wallpaperScreenName === screenName && activePanel === "wallpaper") activePanel = ""
    }
    function closeWallpaperIfScreen(screenName) {
        if (wallpaperScreenName === screenName) closeWallpaper()
    }

    // Toggles notification center dropdown panel on a screen.
    function toggleNotifications(screenName, anchorRect) {
        if (activePanel === "notifications" && notificationPanel
                && notificationPanel.screenName === screenName) {
            closeNotifications()
            return
        }
        notificationPanel = { screenName: screenName, anchorRect: anchorRect }
        activePanel = "notifications"
    }

    // Closes notification center dropdown panel.
    function closeNotifications() {
        if (activePanel === "notifications") activePanel = ""
        notificationPanel = null
    }

    // Closes notification panel if active on the specified screen.
    function closeNotificationsIfScreen(screenName) {
        if (notificationPanel && notificationPanel.screenName === screenName)
            closeNotifications()
    }

    // Opens system tray popup menu anchored to a tray item.
    function openTrayMenu(item, handle, screenName, anchorRect) {
        trayMenu = {
            item: item,
            handle: handle,
            screenName: screenName,
            anchorRect: anchorRect
        }
        activePanel = "tray"
    }

    // Closes system tray popup menu.
    function closeTrayMenu() {
        if (activePanel === "tray") activePanel = ""
        trayMenu = null
    }

    // Closes system tray popup if currently anchored to the given item.
    function closeTrayMenuIfItem(item) {
        if (trayMenu && trayMenu.item === item) closeTrayMenu()
    }

    // Closes system tray popup if active on the specified screen.
    function closeTrayMenuIfScreen(screenName) {
        if (trayMenu && trayMenu.screenName === screenName) closeTrayMenu()
    }

    // Opens app bar popup menu anchored to an app icon.
    function openAppMenu(app, screenName, anchorRect) {
        appMenu = {
            app: app,
            screenName: screenName,
            anchorRect: anchorRect
        }
        activePanel = "appMenu"
    }

    // Closes app bar popup menu.
    function closeAppMenu() {
        if (activePanel === "appMenu") activePanel = ""
        appMenu = null
    }

    // Closes app bar popup if active on the specified screen.
    function closeAppMenuIfScreen(screenName) {
        if (appMenu && appMenu.screenName === screenName) closeAppMenu()
    }

    function openSettings(screenName, category) {
        closeAgent()
        settingsPendingExternalCmd = null
        settingsReturnScreenName = ""
        settingsReturnCategory = ""
        settingsScreenName = screenName
        if (category) settingsGroup = category
        settingsOpen = true
        claimInteraction("settings", screenName)
    }

    // Temporarily closes Settings, waits for full visual release, runs an external tool, then reopens Settings.
    function runExternalFromSettings(category, command) {
        if (!settingsOpen || settingsExternalProc.running || !Array.isArray(command) || !command.length) return false
        settingsReturnScreenName = settingsScreenName
        settingsReturnCategory = category || ""
        settingsPendingExternalCmd = command
        closeSettings()
        return true
    }

    // Launches the queued external command once Settings has fully finished closing.
    function notifySettingsReleased() {
        if (settingsOpen || !settingsPendingExternalCmd || settingsExternalProc.running) return
        var cmd = settingsPendingExternalCmd
        settingsPendingExternalCmd = null
        settingsExternalProc.command = cmd
        settingsExternalProc.running = true
    }

    property Process settingsExternalProc: Process {
        onExited: {
            var screenName = root.settingsReturnScreenName
            var category = root.settingsReturnCategory
            root.settingsReturnScreenName = ""
            root.settingsReturnCategory = ""
            if (!screenName || !Quickshell.screens.length) return
            var exists = Quickshell.screens.some(function(s) { return s.name === screenName })
            if (!exists) screenName = Quickshell.screens[0].name
            root.openSettings(screenName, category)
        }
    }

    // Toggles centered settings panel visibility for the specified screen.
    function toggleSettings(screenName) {
        if (settingsOpen && (!screenName || settingsScreenName === screenName)) {
            closeSettings()
            return
        }
        openSettings(screenName)
    }

    // Closes centered settings panel.
    function closeSettings() {
        if (!settingsOpen) return
        var prevScreen = settingsScreenName
        settingsOpen = false
        settingsScreenName = ""
        releaseInteraction("settings", prevScreen)
    }

    // Closes settings panel if active on the specified screen.
    function closeSettingsIfScreen(screenName) {
        if (settingsScreenName === screenName) closeSettings()
    }

    property bool desktopWidgetDrawerOpen: false
    property bool desktopWidgetDrawerCloseRequested: false
    property string desktopWidgetDrawerScreenName: ""

    property Connections desktopWidgetEvents: Connections {
        target: DesktopWidgetService
        function onEnabledChanged() {
            if (!DesktopWidgetService.enabled) root.closeDesktopWidgetDrawer()
        }
    }

    function openDesktopWidgetDrawer(screenName) {
        if (!screenName || AppState.shellBackend !== "hikai" || !DesktopWidgetService.enabled) return
        if (activePanel === "navigation") closeNavigation()
        if (activePanel === "hakumenu") closeHakuMenu()
        if (activePanel === "wallpaper") closeWallpaper()
        if (activePanel === "actionMenu") closeActionMenu()
        if (activePanel === "notifications") closeNotifications()
        if (activePanel === "tray") closeTrayMenu()
        if (activePanel === "appMenu") closeAppMenu()
        if (agentOpen) closeAgent()
        if (activePanel) activePanel = ""
        if (desktopWidgetDrawerScreenName && desktopWidgetDrawerScreenName !== screenName)
            forceCloseDesktopWidgetDrawerIfScreen(desktopWidgetDrawerScreenName)
        desktopWidgetDrawerScreenName = screenName
        desktopWidgetDrawerCloseRequested = false
        desktopWidgetDrawerOpen = true
        claimInteraction("desktopWidgetDrawer", screenName)
    }

    function openDesktopWidgetDrawerFromHakuMenu() {
        const screenName = hakuMenuScreenName || (Quickshell.screens.length ? Quickshell.screens[0].name : "")
        if (!DesktopWidgetService.enabled) return
        closeHakuMenu()
        openDesktopWidgetDrawer(screenName)
    }

    function closeDesktopWidgetDrawer() {
        if (!desktopWidgetDrawerOpen) return
        desktopWidgetDrawerCloseRequested = true
    }

    function finishCloseDesktopWidgetDrawer(screenName) {
        if (desktopWidgetDrawerScreenName !== screenName) return
        desktopWidgetDrawerOpen = false
        desktopWidgetDrawerCloseRequested = false
        releaseInteraction("desktopWidgetDrawer", screenName)
        desktopWidgetDrawerScreenName = ""
    }

    function forceCloseDesktopWidgetDrawerIfScreen(screenName) {
        finishCloseDesktopWidgetDrawer(screenName)
    }

    function toggleDesktopWidgetDrawer(screenName) {
        if (desktopWidgetDrawerOpen && !desktopWidgetDrawerCloseRequested && desktopWidgetDrawerScreenName === screenName)
            closeDesktopWidgetDrawer()
        else openDesktopWidgetDrawer(screenName)
    }

    // Bottom-center Hikai Agent panel lifecycle (persistent across outside clicks and other layers).
    property bool agentOpen: false
    property string agentScreenName: ""
    property bool agentCloseRequested: false
    property string agentTriggerScreenName: ""
    property real agentTriggerPointerX: NaN
    signal dockRevealRequested(string screenName)
    signal taskbarRevealRequested(string screenName)

    function setAgentTriggerHover(screenName, active, pointerX) {
        if (active && screenName) {
            agentTriggerScreenName = screenName
            agentTriggerPointerX = isFinite(pointerX) ? pointerX : NaN
        } else if (!screenName || agentTriggerScreenName === screenName) {
            agentTriggerScreenName = ""
            agentTriggerPointerX = NaN
        }
    }

    function openAgent(screenName) {
        if (!screenName) return
        agentCloseRequested = false
        agentScreenName = screenName
        agentOpen = true
        claimInteraction("agent", screenName)
    }

    function toggleAgent(screenName) {
        if (agentOpen && (!screenName || agentScreenName === screenName)) {
            if (agentCloseRequested) {
                agentCloseRequested = false
                return
            }
            closeAgent()
            return
        }
        openAgent(screenName)
    }

    function closeAgent() {
        if (agentOpen) agentCloseRequested = true
    }

    function finishCloseAgent(screenName) {
        if (!agentOpen || agentScreenName !== screenName) return
        agentCloseRequested = false
        agentOpen = false
        agentScreenName = ""
        releaseInteraction("agent", screenName)
    }

    function forceCloseAgentIfScreen(screenName) {
        if (agentScreenName !== screenName) return
        agentCloseRequested = false
        agentOpen = false
        agentScreenName = ""
        releaseInteraction("agent", screenName)
    }

    function closeAgentIfScreen(screenName) {
        if (agentScreenName === screenName) closeAgent()
        if (agentTriggerScreenName === screenName) setAgentTriggerHover(screenName, false, NaN)
    }

    // Opens action menu panel with specified flow page on a screen.
    function openActionMenu(screenName, flow) {
        actionMenuCloseRequested = false
        actionMenuScreenName = screenName
        actionMenuFlow = flow || ""
        claimInteraction("actionMenu", screenName)
        activePanel = "actionMenu"
    }

    // Toggles action menu panel visibility for the specified screen and flow.
    function toggleActionMenu(screenName, flow) {
        if (activePanel === "actionMenu" && actionMenuScreenName === screenName && actionMenuFlow === flow) {
            if (actionMenuCloseRequested) {
                actionMenuCloseRequested = false
                return
            }
            closeActionMenu()
            return
        }
        openActionMenu(screenName, flow)
    }

    function closeActionMenu() {
        if (activePanel === "actionMenu") actionMenuCloseRequested = true
    }

    // Finalizes action menu panel close after animation finishes.
    function finishCloseActionMenu(screenName) {
        if (activePanel !== "actionMenu" || actionMenuScreenName !== screenName) return
        actionMenuCloseRequested = false
        activePanel = ""
        actionMenuScreenName = ""
        actionMenuFlow = ""
    }

    // Immediately forces action menu closed without waiting for animation.
    function forceCloseActionMenuIfScreen(screenName) {
        if (actionMenuScreenName !== screenName) return
        actionMenuCloseRequested = false
        if (activePanel === "actionMenu") activePanel = ""
        actionMenuScreenName = ""
        actionMenuFlow = ""
    }

    // Requests animated close if action menu is active on the specified screen.
    function closeActionMenuIfScreen(screenName) {
        if (actionMenuScreenName === screenName) closeActionMenu()
    }

    signal actionMenuScrollNextRequested()
    signal actionMenuScrollPreviousRequested()
    signal actionMenuActivateRequested()

    onActivePanelChanged: {
        var output = activePanel === "navigation" ? navigationScreenName
            : activePanel === "imageEditor" ? imageEditorScreenName
            : activePanel === "wallpaper" ? wallpaperScreenName
            : activePanel === "actionMenu" ? actionMenuScreenName
            : activePanel === "hakumenu" ? hakuMenuScreenName
            : activePanel === "notifications" && notificationPanel ? notificationPanel.screenName
            : activePanel === "tray" && trayMenu ? trayMenu.screenName
            : activePanel === "appMenu" && appMenu ? appMenu.screenName : ""
        claimInteraction(activePanel, output)
        if (activePanel && activePanel !== "imageEditor") {
            clearDashboardAvatarReturn()
            clearWallpaperEditReturn()
        }
        if (activePanel !== "navigation") {
            navigationMode = "closed"
            navigationScreenName = ""
            navigationAnchorRect = null
        }
        if (activePanel !== "tray") trayMenu = null
        if (activePanel !== "appMenu") appMenu = null
        if (activePanel !== "notifications") notificationPanel = null
        if (activePanel !== "wallpaper") {
            wallpaperPresentation = "closed"
            wallpaperScreenName = ""
            wallpaperCloseRequested = false
        }
        if (activePanel !== "actionMenu") {
            actionMenuScreenName = ""
            actionMenuCloseRequested = false
            actionMenuFlow = ""
        }
        if (activePanel !== "hakumenu") {
            hakuPanelTab = "hakumenu"
            hakuMenuMode = "closed"
            hakuMenuScreenName = ""
            hakuMenuQuery = ""
            hakuMenuSelectionLabel = ""
            hakuMenuPerformancePinned = false
            hakuMenuStyle = "topFlare"
            hakuMenuAnchorRect = null
            hakuMenuSource = ""
        }
    }

    // Compositor-neutral state for suppressing edge triggers during active window drags.
    property bool windowDragActive: false
    property bool _edgeTriggerCooldown: false
    readonly property bool edgeTriggerSuppressed: windowDragActive || _edgeTriggerCooldown
    property Timer _windowDragWatchdog: Timer {
        interval: 30000
        repeat: false
        onTriggered: root.setWindowDragActive(false)
    }
    property Timer _edgeTriggerCooldownTimer: Timer {
        interval: 450
        repeat: false
        onTriggered: root._edgeTriggerCooldown = false
    }

    function setWindowDragActive(active: bool) {
        if (active) {
            _edgeTriggerCooldownTimer.stop()
            _edgeTriggerCooldown = false
            windowDragActive = true
            _windowDragWatchdog.restart()
        } else {
            _windowDragWatchdog.stop()
            if (windowDragActive) {
                windowDragActive = false
                _edgeTriggerCooldown = true
                _edgeTriggerCooldownTimer.restart()
            }
        }
    }

    // One panel name is active at a time; toggling it closes the panel.
    function toggle(panel: string) {
        if (activePanel === panel) {
            activePanel = ""
        } else {
            activePanel = panel
        }
    }
}
