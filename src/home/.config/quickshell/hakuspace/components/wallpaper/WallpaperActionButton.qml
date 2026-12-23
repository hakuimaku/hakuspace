import QtQuick
import "../../services"
import "../ui" as UI

// A file-backed type remains stable across Quickshell configuration reloads.
UI.Button {
    id: root
    fontSize: Theme.fontSm
    // Expand the background independently so the label and hitbox remain stable.
    expandedVisual: true
    border.width: 0
    idleColor: Theme.hoverMuted
    hoverColor: idleColor
    focusColor: selected ? selectedColor : hoverColor
    focusForegroundColor: hoverForegroundColor
    selectedOverridesHover: true
    hoverXScaleDelta: 0.08
    pressXScaleDelta: 0.13
    hoverScaleDelta: Theme.controlHoverScaleDelta
    pressScaleDelta: 0.045
    radius: pressed ? 6 : hovered ? height / 2 : 10
    z: hovered || pressed || activeFocus ? 2 : 1
    Behavior on radius {
        NumberAnimation {
            duration: transitionDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: transitionCurve
        }
    }
}
