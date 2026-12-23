import QtQuick
import "../motion" as Motion
import "../../services"

Motion.MorphButton {
    idleColor: Theme.hoverMuted
    foregroundColor: Theme.accent
    hoverColor: idleColor
    hoverForegroundColor: foregroundColor
    selectedColor: Theme.accent
    selectedForegroundColor: Theme.onAccentColor
    focusColor: idleColor
    focusForegroundColor: Theme.accent
    hoverScaleDelta: Theme.controlHoverScaleDeltaStrong
    pressScaleDelta: 0.05
    border.width: focused ? Theme.controlBorderWidth : 0
    border.color: Theme.accent
}
