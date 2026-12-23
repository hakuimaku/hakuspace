import QtQuick
import "../../services"
import "../ui" as UI

UI.Button {
    id: root
    // Arrow targets are independent from compatibility Tab traversal.
    property bool settingsNavItem: true
    property string settingsNavRole: "control"
    property Item settingsNavGroup: null
    property bool showFocusUnderline: false
    activeFocusOnTab: false
    fontSize: Theme.fontMd
    fontWeight: Font.Normal
    // Moderate corners and quiet tonal fills keep small actions distinct from pills.
    radius: Theme.radiusMd
    idleColor: Theme.surfaceQuiet
    hoverColor: idleColor
    focusColor: selected ? selectedColor : idleColor
    focusForegroundColor: hoverForegroundColor
    // Transparent controls let their shared selection pill own the surface.
    readonly property bool flat: idleColor.a === 0 && selectedColor.a === 0
    border.width: 0
    expandedBorderWidth: 0
    border.color: activeFocus ? Theme.borderFocus : Theme.hoverMuted
    // An inset underline keeps keyboard focus visible without another pill outline.
    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.gap
        width: Math.max(0, Math.min(parent.width - Theme.pad * 2, Theme.fontSize * 2))
        height: 1
        color: root.selected ? Theme.onAccentColor : Theme.accent
        visible: root.showFocusUnderline && root.activeFocus
    }
    hoverScaleDelta: Theme.controlHoverScaleDelta
    pressScaleDelta: Theme.controlPressScaleDelta
    hoverXScaleDelta: 0
    pressXScaleDelta: 0
}
