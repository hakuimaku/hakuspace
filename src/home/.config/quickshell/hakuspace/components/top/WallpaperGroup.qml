import QtQuick
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"
import ".."

TopModule {
    id: root
    required property string screenName
    objectName: "wallpaper-workspace-launcher"
    icon: UiCatalog.icons.wallpaper
    tooltip: "Open wallpaper workspace"
    Accessible.role: Accessible.Button
    Accessible.name: tooltip

    // Open mode 2 on the output that owns this bar.
    onClicked: UiState.openWallpaperWorkspace(screenName)
}
