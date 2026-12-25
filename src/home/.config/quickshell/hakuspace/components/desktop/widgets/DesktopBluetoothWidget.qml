import QtQuick
import "../../../services"
import "../../../config/UiCatalog.js" as UiCatalog

DesktopCompactTile {
    service: BluetoothService
    titleText: "Bluetooth"
    readonly property bool powered: previewMode || BluetoothService.powered
    selected: powered
    glyph: UiCatalog.icons.bluetooth
    valueText: previewMode ? "On" : !BluetoothService.available ? "Unavailable" : powered ? "On" : "Off"
    actionAvailable: previewMode || (BluetoothService.available && !BluetoothService.busy)
    onClicked: if (active && actionAvailable) BluetoothService.setPowered(!BluetoothService.powered)
}
