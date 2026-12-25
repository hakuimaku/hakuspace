import QtQuick
import "../../../services"
import "../../../config/UiCatalog.js" as UiCatalog

DesktopCompactTile {
    titleText: "Do Not Disturb"
    readonly property bool dnd: previewMode || NotificationStore.dnd
    selected: dnd
    glyph: dnd ? UiCatalog.icons.bellOff : UiCatalog.icons.bell
    valueText: dnd ? "DND On" : "DND Off"
    badgeCount: previewMode ? 3 : NotificationStore.count
    onClicked: if (active) NotificationStore.toggleDnd()
}
