import QtQuick
import "../../services"
import "../base" as Base

Item {
    id: root

    property string text: ""
    property string tooltipText: ""
    property bool selected: false
    property bool enabled: true
    property bool compact: false
    property bool italic: false
    property bool bold: false
    property string fontFamily: Theme.fontFamily
    property real customWidth: 0
    property real customHeight: 0
    property bool tooltipAlignRight: false

    signal triggered()

    readonly property real defaultWidth: compact ? 22 : 30
    readonly property real defaultHeight: compact ? 22 : 30

    width: customWidth > 0 ? customWidth : defaultWidth
    height: customHeight > 0 ? customHeight : defaultHeight

    Rectangle {
        id: buttonBody
        anchors.fill: parent
        radius: root.compact ? 4 : 6
        color: !root.enabled ? "transparent"
               : (root.selected
                  ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                  : (mouseArea.pressed
                     ? Theme.surfaceSubtle(1.15)
                     : (mouseArea.containsMouse ? Theme.hoverMuted : "transparent")))
        border.width: root.selected ? 1 : 0
        border.color: Theme.accent
        opacity: root.enabled ? 1.0 : 0.4
        scale: mouseArea.pressed && root.enabled ? 0.94 : 1.0

        Behavior on color { ColorAnimation { duration: HAnimation.buttonHoverDuration } }
        Behavior on scale {
            NumberAnimation {
                duration: mouseArea.pressed ? HAnimation.buttonPressDuration : HAnimation.buttonReleaseDuration
                easing.bezierCurve: mouseArea.pressed ? HAnimation.buttonPressCurve : HAnimation.buttonReleaseCurve
            }
        }

        Text {
            anchors.centerIn: parent
            text: root.text
            font.family: root.fontFamily
            font.bold: root.bold || root.selected
            font.italic: root.italic
            font.pixelSize: root.compact
                            ? Math.max(10, Theme.fontSize - 3)
                            : Math.max(12, Theme.fontSize - 1)
            color: root.selected ? Theme.accent : (mouseArea.containsMouse ? Theme.fg : Theme.fgDim)

            Behavior on color { ColorAnimation { duration: HAnimation.buttonHoverDuration } }
        }

        MouseArea {
            id: mouseArea
            anchors.fill: parent
            enabled: root.enabled
            hoverEnabled: true
            cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            acceptedButtons: Qt.LeftButton
            onClicked: root.triggered()
        }
    }

    Base.FloatingTooltip {
        target: root
        text: root.tooltipText
        active: mouseArea.containsMouse && root.tooltipText.length > 0
        x: root.tooltipAlignRight ? (root.width - width) : ((root.width - width) / 2)
    }
}
