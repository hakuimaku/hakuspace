import QtQuick
import QtQuick.Controls as Controls
import "../../services"

Item {
    id: root

    property string text: ""
    property bool checked: false
    property real disabledOpacity: Theme.disabledOpacity
    property bool playSound: true
    property string hoverScale: "normal"
    property int borderWidth: Theme.controlBorderWidth
    property color borderColor: Theme.borderSubtle
    property color focusBorderColor: Theme.borderFocus
    property Item shortcutTarget: null
    readonly property alias controlItem: control

    signal toggled(bool value)

    implicitWidth: text.length > 0
        ? Math.max(220, caption.implicitWidth + control.width + Theme.spaceMd)
        : control.width
    implicitHeight: Math.max(Theme.controlHeight, caption.implicitHeight)

    Text {
        id: caption
        visible: root.text.length > 0
        width: Math.max(0, root.width - control.width - Theme.spaceMd)
        anchors.verticalCenter: parent.verticalCenter
        text: root.text
        color: root.enabled ? Theme.fg : Theme.fgMuted
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontMd
        font.weight: Font.DemiBold
        wrapMode: Text.Wrap
    }

    Controls.Switch {
        id: control
        x: root.text.length > 0 ? root.width - width : 0
        width: 56
        height: root.height
        padding: 0
        checked: root.checked
        focusPolicy: Qt.StrongFocus
        Accessible.name: root.Accessible.name || root.text
        Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
        onToggled: {
            if (root.playSound) SoundEffects.play(checked ? "ui.toggle.on" : "ui.toggle.off")
            root.toggled(checked)
        }
        contentItem: Item {}
        indicator: Rectangle {
            anchors.centerIn: parent
            width: 56
            height: 26
            radius: 13
            opacity: root.enabled ? 1 : root.disabledOpacity
            color: control.checked ? Theme.accent : Theme.hoverMuted
            border.width: control.activeFocus ? root.borderWidth : 0
            border.color: control.activeFocus ? root.focusBorderColor : root.borderColor
            scale: control.hovered && root.enabled ? (1 + Theme.hoverScaleDelta(root.hoverScale)) : 1.0

            Behavior on scale {
                NumberAnimation {
                    duration: control.hovered ? HAnimation.buttonHoverDuration : HAnimation.buttonReleaseDuration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: control.hovered ? HAnimation.buttonHoverCurve : HAnimation.buttonReleaseCurve
                }
            }

            Rectangle {
                x: control.checked ? parent.width - width - 4 : 4
                y: 4
                width: 18
                height: 18
                radius: 9
                color: control.checked ? Theme.onAccentColor : Theme.fgDim

                Behavior on x {
                    NumberAnimation {
                        duration: HAnimation.fast
                    }
                }
            }
        }
    }
}
