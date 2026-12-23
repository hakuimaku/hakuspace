import QtQuick
import Quickshell
import "../services"
import "agent" as Agent
import "base" as Base
import "imageeditor" as ImageEditing
import "taskmanager" as TaskManager

Item {
    id: root
    required property var modelData
    // Keep lightweight view state after the owning visual trees are destroyed.
    property string settingsCategory: "General"
    property QtObject dashboardState: QtObject {
        property int widgetIndex: 0
        property int calendarMonthOffset: 0
        property real customWidth: 0
        property real customHeight: 0
    }
    // Expose resource counts without retaining destroyed surface objects.
    readonly property var loaders: [navigation, settings, widgetDrawer, agent, note, taskManager, taskMetricOverlay, tray, appMenu, center, wallpaper, wallpaperWorkspace, action, popup, osd, centerPrompt, navigator, imageEditor, avatarEditor, wallpaperEditor, workareaTooltip]
    readonly property int loadedCount: loaders.filter(function(loader) { return loader.active }).length + menu.loadedCount
    readonly property var navigationItem: navigation.active ? navigation.item : null
    readonly property var avatarPickerItem: avatarPicker.active ? avatarPicker.item : null
    readonly property bool centerPromptWanted: !!root.modelData
        && ChromeLayout.topBarMode
        && ChromeLayout.statusBarAutoHide
        && !BarTransitionState.active
        && CenterState.promptVisible
        && !CenterState.osdVisible && CenterState.osdExpansion === 0
        && !UiState.dashboardVisuallyActive
        && !(UiState.activePanel === "hakumenu" && UiState.hakuMenuMode !== "closed" && UiState.hakuMenuScreenName === root.modelData.name)
        && !ScreenGeometry.isStatusBarRevealed("top", root.modelData.name)
        && !(ShellSettingsStore.notificationPopupPosition === "center" && NotificationStore._started && NotificationStore.popupForScreen(root.modelData.name).length > 0)

    Base.LifecycleLoader {
        id: imageEditor
        requested: !!root.modelData && UiState.activePanel === "imageEditor" && UiState.imageEditorScreenName === root.modelData.name && ImageEditor.mode !== "avatar" && ImageEditor.mode !== "wallpaper"
        ImageEditing.ImageEditorOverlay { modelData: root.modelData }
    }

    Base.LifecycleLoader {
        id: avatarEditor
        requested: !!root.modelData && UiState.activePanel === "imageEditor" && UiState.imageEditorScreenName === root.modelData.name && ImageEditor.mode === "avatar"
        ImageEditing.AvatarEditorOverlay { modelData: root.modelData }
    }

    Base.LifecycleLoader {
        id: wallpaperEditor
        requested: !!root.modelData && UiState.activePanel === "imageEditor" && UiState.imageEditorScreenName === root.modelData.name && ImageEditor.mode === "wallpaper"
        ImageEditing.WallpaperEditorOverlay { modelData: root.modelData }
    }

    Base.LifecycleLoader {
        id: avatarPicker
        requested: !!root.modelData && UiState.nativeDialogOwner === "avatarPicker" && UiState.nativeDialogScreenName === root.modelData.name
        ImageEditing.AvatarFileChooser { screenName: root.modelData.name }
    }

    HakuMenuPanel { id: menu; modelData: root.modelData }
    readonly property var popupItem: popup.active ? popup.item : null
    LazyLoader {
        active: !!root.popupItem
        NotificationPopupFlare { modelData: root.modelData; popup: root.popupItem }
    }

    Base.LifecycleLoader {
        id: navigation
        requested: UiState.activePanel === "navigation" && UiState.navigationScreenName === root.modelData.name
        NavigationPanel { modelData: root.modelData; dashboardState: root.dashboardState }
    }
    Base.LifecycleLoader {
        id: settings
        requested: UiState.settingsOpen && UiState.settingsScreenName === root.modelData.name
        SettingsPanel {
            modelData: root.modelData
            Component.onCompleted: selectCategory(root.settingsCategory)
            onSelectedCategoryChanged: root.settingsCategory = selectedCategory
        }
    }
    Base.LifecycleLoader {
        id: widgetDrawer
        requested: !!root.modelData && UiState.desktopWidgetDrawerOpen && UiState.desktopWidgetDrawerScreenName === root.modelData.name
        DesktopWidgetDrawerPanel { modelData: root.modelData }
    }
    Agent.AgentTrigger { modelData: root.modelData }
    Base.LifecycleLoader {
        id: agent
        requested: UiState.agentOpen && UiState.agentScreenName === root.modelData.name
        AgentPanel { modelData: root.modelData }
    }
    Base.LifecycleLoader {
        id: note
        requested: UiState.tempNoteOpen && UiState.tempNoteScreenName === root.modelData.name
        TempNoteOverlay { modelData: root.modelData }
    }
    TaskManagerHost {
        id: taskManager
        modelData: root.modelData
    }
    Base.LifecycleLoader {
        id: taskMetricOverlay
        requested: !!root.modelData && TaskManagerOverlayState.screenHasOverlayOrDrag(root.modelData.name)
        TaskManager.TaskManagerOverlayMonitor { modelData: root.modelData }
    }
    Base.LifecycleLoader {
        id: tray
        requested: UiState.activePanel === "tray" && !!UiState.trayMenu && UiState.trayMenu.screenName === root.modelData.name
        TrayMenuPanel { modelData: root.modelData }
    }
    Base.LifecycleLoader {
        id: appMenu
        requested: UiState.activePanel === "appMenu" && !!UiState.appMenu && UiState.appMenu.screenName === root.modelData.name
        AppBarMenuPanel { modelData: root.modelData }
    }
    Base.LifecycleLoader {
        id: appPreview
        requested: !!root.modelData && AppBarPreviewService.open && AppBarPreviewService.screenName === root.modelData.name
        AppBarPreviewPanel { modelData: root.modelData }
    }
    Base.LifecycleLoader {
        id: center
        requested: UiState.activePanel === "notifications" && !!UiState.notificationPanel
            && UiState.notificationPanel.screenName === root.modelData.name
        NotificationCenterPanel { modelData: root.modelData }
    }
    Base.LifecycleLoader {
        id: wallpaper
        requested: UiState.wallpaperQuickActive && UiState.wallpaperScreenName === root.modelData.name
        WallpaperQuickOverlay { modelData: root.modelData }
    }
    Base.LifecycleLoader {
        id: wallpaperWorkspace
        requested: UiState.wallpaperWorkspaceActiveFor(root.modelData.name)
        WallpaperWorkspace { modelData: root.modelData }
    }
    Base.LifecycleLoader {
        id: action
        requested: UiState.activePanel === "actionMenu" && UiState.actionMenuScreenName === root.modelData.name
        ActionMenuPanel { modelData: root.modelData }
    }
    Base.LifecycleLoader {
        id: popup
        requested: NotificationStore._started && NotificationStore.popupForScreen(root.modelData.name).length > 0
        NotificationPopup { modelData: root.modelData }
    }
    Base.LifecycleLoader {
        id: osd
        requested: CenterState.osdVisible || CenterState.osdExpansion > 0
        LevelOsdOverlay { modelData: root.modelData }
    }
    Base.LifecycleLoader {
        id: centerPrompt
        requested: root.centerPromptWanted
        CenterPromptOverlay { modelData: root.modelData; wanted: root.centerPromptWanted }
    }
    Base.LifecycleLoader {
        id: navigator
        requested: WindowNavigator.active && WindowNavigator.screenName === root.modelData.name
        WindowNavigatorOverlay { modelData: root.modelData }
    }
    Base.LifecycleLoader {
        id: workareaTooltip
        requested: !!root.modelData && TooltipManager.workareaRequestedFor(root.modelData.name)
        WorkareaTooltipHost { modelData: root.modelData }
    }
}
