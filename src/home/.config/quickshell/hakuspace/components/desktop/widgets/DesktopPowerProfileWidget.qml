import QtQuick
import "../../../services"
import "../../../config/UiCatalog.js" as UiCatalog

DesktopCompactTile {
    service: PpdProfile
    titleText: "Power Profile"
    readonly property string profile: previewMode ? "balanced" : PpdProfile.profile
    glyph: profile === "power-saver" ? UiCatalog.icons.leaf : profile === "balanced" ? UiCatalog.icons.balanced : UiCatalog.icons.bolt
    valueText: profile === "power-saver" ? "Saver" : profile === "balanced" ? "Balanced" : profile === "performance" ? "Fast" : "Unavailable"
    actionAvailable: profile !== ""
    onClicked: if (active && actionAvailable) PpdProfile.cycle()
}
