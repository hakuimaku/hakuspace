import QtQuick
import "../../../services"
import "../../../config/UiCatalog.js" as UiCatalog

DesktopCompactTile {
    service: NetworkService
    titleText: "Wi-Fi"
    readonly property bool wifiEnabled: previewMode || NetworkService.enabled
    selected: wifiEnabled
    glyph: wifiEnabled ? UiCatalog.icons.wifi : UiCatalog.icons.wifiOff
    valueText: previewMode ? "Hikai Wi-Fi" : !NetworkService.available ? "Unavailable"
        : !wifiEnabled ? "Off" : NetworkService.active ? (NetworkService.active.ssid || "Connected") : "On"
    actionAvailable: previewMode || (NetworkService.available && !NetworkService.busy)
    onClicked: if (active && actionAvailable) NetworkService.setEnabled(!NetworkService.enabled)
}
