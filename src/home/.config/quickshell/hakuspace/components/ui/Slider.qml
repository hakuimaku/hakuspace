import QtQuick
import QtQuick.Controls as Controls
import "../../services"

Controls.Slider {
    id: root

    property bool compact: false
    property int trackHeight: compact ? 16 : 20
    property real markerValue: NaN
    property color trackColor: Theme.hoverMuted
    property bool playSound: true
    property bool animateStepsWhilePressed: false
    property Item shortcutTarget: null

    stepSize: 1
    snapMode: Controls.Slider.SnapAlways
    live: true
    implicitWidth: 240
    implicitHeight: Theme.controlHeight
    padding: 8
    focusPolicy: Qt.StrongFocus
    Keys.forwardTo: shortcutTarget ? [shortcutTarget] : []
    onMoved: if (playSound) SoundEffects.play("ui.slider.tick")

    background: Rectangle {
        x: root.leftPadding
        y: root.topPadding + root.availableHeight / 2 - height / 2
        width: root.availableWidth
        height: root.trackHeight
        radius: height / 2
        color: root.trackColor

        Rectangle {
            id: trackFill
            width: root.handle ? Math.max(0, Math.min(parent.width, root.handle.x - parent.x + root.handle.width)) : 0
            height: parent.height
            radius: parent.radius
            color: Theme.accent
        }
    }

    Rectangle {
        visible: root.to > root.from && root.markerValue >= root.from && root.markerValue <= root.to
        readonly property real markerPos: root.to > root.from ? (root.markerValue - root.from) / (root.to - root.from) : 0
        readonly property real handleWidth: root.handle ? root.handle.width : 0
        x: root.leftPadding + (root.mirrored ? 1 - markerPos : markerPos) * (root.availableWidth - handleWidth)
            + (handleWidth - width) / 2
        y: root.topPadding + (root.availableHeight - height) / 2
        width: 2
        height: root.trackHeight + Theme.spaceSm
        radius: 1
        color: markerPos <= root.position ? Theme.onAccentColor : Theme.accent
    }

    handle: Item {
        x: root.leftPadding + root.visualPosition * (root.availableWidth - width)
        y: root.topPadding + root.availableHeight / 2 - height / 2
        width: root.compact ? 20 : 24
        height: width

        Rectangle {
            anchors.centerIn: parent
            width: root.compact ? (root.pressed ? 14 : 12) : (root.activeFocus || root.pressed ? 16 : 14)
            height: width
            radius: width / 2
            color: Theme.onAccentColor
            opacity: root.pressed || root.activeFocus ? 1 : 0.85
        }

        Behavior on x {
            enabled: !root.pressed || root.animateStepsWhilePressed
            NumberAnimation {
                duration: HAnimation.fast
                easing.type: root.animateStepsWhilePressed ? Easing.BezierSpline : Easing.Linear
                easing.bezierCurve: HAnimation.buttonHoverCurve
            }
        }
    }
}
