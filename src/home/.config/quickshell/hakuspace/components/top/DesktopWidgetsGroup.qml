import QtQuick
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"
import ".."

TopModule {
    required property string screenName
    objectName: "desktop-widgets-launcher"
    icon: UiCatalog.icons.widgets
    visible: DesktopWidgetService.enabled
    isAccent: UiState.desktopWidgetDrawerOpen && UiState.desktopWidgetDrawerScreenName === screenName
    tooltip: "Desktop Widgets"
    Accessible.role: Accessible.Button
    Accessible.name: tooltip
    onClicked: UiState.toggleDesktopWidgetDrawer(screenName)
}
