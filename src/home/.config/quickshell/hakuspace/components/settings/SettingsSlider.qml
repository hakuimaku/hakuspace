import QtQuick
import QtQuick.Controls
import "../../services"

Slider {
    id: root
    // Arrow targets are independent from compatibility Tab traversal.
    property bool settingsNavItem: true
    property string settingsNavRole: "control"
    property Item settingsNavGroup: null
    property bool audioStyle: false
    property int trackHeight: audioStyle ? 18 : 20
    property real markerValue: NaN
    stepSize: 1
    snapMode: Slider.SnapAlways
    live: true
    implicitWidth: 260
    implicitHeight: 36
    padding: 10
    focusPolicy: Qt.StrongFocus
    // Enter separates spatial navigation from native slider adjustment.
    property Item shortcutTarget: null
    property bool keyboardEditing: false
    property bool animateStepsWhilePressed: false
    readonly property bool settingsNavEditing: keyboardEditing
    Keys.forwardTo: shortcutTarget ? [shortcutTarget] : []
    Keys.onPressed: event => {
        if (!keyboardEditing && event.modifiers === Qt.NoModifier
                && [Qt.Key_Left, Qt.Key_Right, Qt.Key_Up, Qt.Key_Down, Qt.Key_Home, Qt.Key_End].includes(event.key))
            event.accepted = true
    }
    Keys.onReturnPressed: keyboardEditing = !keyboardEditing
    Keys.onEnterPressed: keyboardEditing = !keyboardEditing
    Keys.onEscapePressed: event => {
        if (keyboardEditing) keyboardEditing = false
        else event.accepted = false
    }
    onActiveFocusChanged: { if (!activeFocus) keyboardEditing = false }
    onMoved: SoundEffects.play("ui.slider.tick")
    Accessible.description: keyboardEditing ? "Arrow keys adjust the value. Enter or Escape finishes editing."
        : "Enter edits the value. Arrow keys move focus."

    // Keep platform slider keyboard/accessibility behavior with native Hikai visuals.
    background: Rectangle {
        x: root.leftPadding
        y: root.topPadding + root.availableHeight / 2 - height / 2
        width: root.availableWidth
        height: root.trackHeight
        radius: height / 2
        color: root.audioStyle ? Theme.surface : Theme.hoverMuted
        Rectangle {
            id: trackFill
            // Follow the animated handle so the solid fill and marker stay joined.
            width: root.handle ? Math.max(0, Math.min(parent.width, root.handle.x - parent.x + root.handle.width)) : 0
            height: parent.height
            radius: parent.radius
            color: Theme.accent
        }
    }
    Rectangle {
        visible: root.to > root.from && root.markerValue >= root.from && root.markerValue <= root.to
        readonly property real position: root.to > root.from ? (root.markerValue - root.from) / (root.to - root.from) : 0
        x: root.leftPadding + (root.mirrored ? 1 - position : position) * (root.availableWidth - root.handle.width)
            + (root.handle.width - width) / 2
        y: root.topPadding + (root.availableHeight - height) / 2
        width: 2
        height: root.audioStyle ? Math.round(root.trackHeight * 0.55) : root.trackHeight + Theme.spaceSm
        radius: 1
        readonly property bool covered: trackFill.width >= x - root.leftPadding + width
        color: root.audioStyle ? (covered ? Theme.onAccentColor : Theme.fgMuted)
            : position <= root.position ? Theme.onAccentColor : Theme.accent
        opacity: root.audioStyle ? (covered ? 0.45 : 0.5) : 1
    }
    handle: Item {
        x: root.leftPadding + root.visualPosition * (root.availableWidth - width)
        y: root.topPadding + root.availableHeight / 2 - height / 2
        width: root.audioStyle ? 20 : 24
        height: width
        // Keep a circular grip inside the filled track without shrinking its hitbox.
        Rectangle {
            anchors.centerIn: parent
            width: root.audioStyle ? (root.pressed ? 14 : 12) : (root.activeFocus || root.keyboardEditing ? 16 : 14)
            height: width
            radius: width / 2
            color: Theme.onAccentColor
            opacity: root.pressed || root.activeFocus ? 1 : root.audioStyle ? 0.85 : 0.8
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
