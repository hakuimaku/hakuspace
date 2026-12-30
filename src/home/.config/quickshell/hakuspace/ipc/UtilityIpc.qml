import QtQuick
import Quickshell
import Quickshell.Io
import "../services"

Scope {
    id: root

    readonly property var desktopWidgetBridge: DesktopWidgetService
    function widgetScreen(name) {
        return name || (Quickshell.screens.length ? Quickshell.screens[0].name : "")
    }

    IpcHandler {
        target: "desktopWidgets"
        function openDrawer(screenName: string) { UiState.openDesktopWidgetDrawer(root.widgetScreen(screenName)) }
        function closeDrawer() { UiState.closeDesktopWidgetDrawer() }
        function toggleDrawer(screenName: string) { UiState.toggleDesktopWidgetDrawer(root.widgetScreen(screenName)) }
        function add(type: string, screenName: string) { DesktopWidgetService.addWidget(root.widgetScreen(screenName), type) }
        function addAt(type: string, screenName: string, col: int, row: int) { DesktopWidgetService.addWidgetAt(root.widgetScreen(screenName), type, col, row) }
        function duplicate(id: string, screenName: string) { DesktopWidgetService.duplicateWidget(root.widgetScreen(screenName), id) }
        function move(id: string, screenName: string, col: int, row: int) { DesktopWidgetService.moveWidget(root.widgetScreen(screenName), id, col, row) }
        function updateText(id: string, screenName: string, text: string) { DesktopWidgetService.updateWidgetConfig(root.widgetScreen(screenName), id, {text: text}) }
        function remove(id: string, screenName: string) { DesktopWidgetService.removeWidget(root.widgetScreen(screenName), id) }
        function status(): string { return JSON.stringify(DesktopWidgetService.status()) }
    }

    IpcHandler {
        target: "taskManager"
        function open(screenName: string) {
            if (AppState.shellBackend !== "hikai") return
            for (var screen of Quickshell.screens) if (screen.name === screenName) {
                UiState.openTaskManager(screenName)
                return
            }
        }
        function openDefault() {
            if (AppState.shellBackend === "hikai" && Quickshell.screens.length) UiState.openTaskManager(ScreenGeometry.focusedScreen.name)
        }
        function toggle() {
            if (UiState.taskManagerOpen) UiState.closeTaskManager()
            else openDefault()
        }
        function close() { UiState.closeTaskManager() }
        function status(): string {
            return JSON.stringify(Object.assign(TaskManagerService.status(), {
                open: UiState.taskManagerOpen, screen: UiState.taskManagerScreenName,
                interactionOwner: UiState.interactionOwner
            }))
        }
    }

    IpcHandler {
        target: "settings"
        enabled: true
        function open(screenName: string) {
            for (var screen of Quickshell.screens) {
                if (screen.name === screenName) {
                    UiState.openSettings(screenName)
                    return
                }
            }
        }
        function openDefault() {
            if (Quickshell.screens.length > 0)
                UiState.openSettings(ScreenGeometry.focusedScreen.name)
        }
        function toggleDefault() {
            if (Quickshell.screens.length > 0)
                UiState.toggleSettings(ScreenGeometry.focusedScreen.name)
        }
        function close() { UiState.closeSettings() }
    }

    // Toggle only the floating note, independently of Navigation and Sidebar.
    IpcHandler {
        target: "tempNote"
        function toggle() {
            if (UiState.tempNoteOpen) UiState.closeTempNote()
            else if (Quickshell.screens.length > 0)
                UiState.openTempNote(ScreenGeometry.focusedScreen.name)
        }
    }

    IpcHandler {
        target: "notif"
        function toggleCenter() {
            if (!NotificationStore._started || Quickshell.screens.length === 0) return
            var screen = ScreenGeometry.focusedScreen
            UiState.toggleNotifications(screen.name, ScreenGeometry.barAnchor(screen.height, screen.width - Theme.pad - Theme.fontSize * 2,
                                        Theme.fontSize * 2))
        }
        function closeCenter() {
            UiState.closeNotifications()
        }
        function toggleDnd() { NotificationStore.toggleDnd() }
        function clearAll() { NotificationStore.clearAll() }
        function count(): string { return String(NotificationStore.count) }
    }

    IpcHandler {
        target: "agent"
        function open(screenName: string) {
            if (AppState.shellBackend !== "hikai") return
            for (var screen of Quickshell.screens) if (screen.name === screenName) {
                UiState.openAgent(screenName)
                return
            }
        }
        function openDefault() {
            if (AppState.shellBackend === "hikai" && Quickshell.screens.length > 0)
                UiState.openAgent(ScreenGeometry.focusedScreen.name)
        }
        function toggle() {
            if (AppState.shellBackend !== "hikai") return
            if (UiState.agentOpen) UiState.closeAgent()
            else openDefault()
        }
        function close() { UiState.closeAgent() }
        function verify() { AgentService.verify() }
        function status(): string {
            return JSON.stringify(Object.assign(AgentService.status(), {
                open: UiState.agentOpen,
                screen: UiState.agentScreenName
            }))
        }
    }
}
