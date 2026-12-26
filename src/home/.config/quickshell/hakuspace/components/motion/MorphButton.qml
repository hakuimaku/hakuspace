import QtQuick
import "../../services"

Rectangle {
    id: root

    property string text: ""
    property string fontFamily: Theme.fontFamily
    property int fontSize: 0
    property bool selected: false
    property bool focused: false
    property bool interactive: true
    property bool externalHovered: false
    property bool externalPressed: false
    property bool selectedOverridesHover: true
    property bool hoverScaleOnly: false
    property bool customContent: false
    property string clickSound: "ui.click"
    property string hoverSound: "ui.hover"
    readonly property alias pointerArea: hitArea

    property color idleColor: Theme.surface
    property color hoverColor: idleColor
    property color pressedColor: selected ? selectedColor : idleColor
    property color selectedColor: Theme.accent
    property color focusColor: hoverColor
    property color disabledColor: idleColor
    property color disabledSelectedColor: selectedColor

    property color foregroundColor: Theme.fg
    property color hoverForegroundColor: foregroundColor
    property color pressedForegroundColor: selected ? selectedForegroundColor : foregroundColor
    property color selectedForegroundColor: Theme.onAccentColor
    property color focusForegroundColor: foregroundColor
    property color disabledForegroundColor: Theme.fgMuted
    property color disabledSelectedForegroundColor: selectedForegroundColor

    property real hoverScaleDelta: 0.008
    property real pressScaleDelta: 0.030
    property real selectedScaleDelta: 0.0
    property real maximumScale: Infinity
    // Optional horizontal-only expansion. When disabled, standard 2D scaling is used.
    // expandedVisual draws a dedicated centered background shell so the expansion is
    // unmistakable without changing the control's allocated layout width or hitbox.
    property real hoverXScaleDelta: 0.0
    property real pressXScaleDelta: 0.0
    property bool expandedVisual: false
    property int expandedBorderWidth: 0
    property color expandedBorderColor: "transparent"
    property real hoverFadeAmount: 0.0
    readonly property real horizontalScale: 1
        + motion.hoverProgress * (hoverScaleOnly ? 0 : hoverXScaleDelta)
        - motion.pressProgress * pressXScaleDelta
    property real disabledOpacity: 0.45

    readonly property bool hovered: interactive ? hitArea.containsMouse : externalHovered
    readonly property bool pressed: interactive ? hitArea.pressed : externalPressed
    readonly property bool selectedWins: selected && selectedOverridesHover
    readonly property color targetBackground: !enabled ? (selected ? disabledSelectedColor : disabledColor)
        : selectedWins ? selectedColor
        : pressed ? pressedColor
        : hovered && !hoverScaleOnly ? hoverColor
        : focused ? focusColor
        : selected ? selectedColor
        : idleColor
    readonly property color targetForeground: !enabled ? (selected ? disabledSelectedForegroundColor : disabledForegroundColor)
        : selectedWins ? selectedForegroundColor
        : pressed ? pressedForegroundColor
        : hovered && !hoverScaleOnly ? hoverForegroundColor
        : focused ? focusForegroundColor
        : selected ? selectedForegroundColor
        : foregroundColor
    property bool _wasSelected: false
    onSelectedChanged: {
        _wasSelected = !selected;
        if (!selected) {
            _unselectTimer.restart();
        }
    }
    Timer {
        id: _unselectTimer
        interval: HAnimation.selectionMorphDuration + 50
        onTriggered: root._wasSelected = false
    }
    readonly property bool inSelectionTransition: selected || _wasSelected

    readonly property int transitionDuration: pressed ? HAnimation.buttonPressDuration
        : inSelectionTransition ? HAnimation.selectionMorphDuration
        : focused ? HAnimation.buttonFocusDuration
        : hovered ? HAnimation.buttonHoverDuration
        : HAnimation.buttonReleaseDuration
    readonly property var transitionCurve: pressed ? HAnimation.buttonPressCurve
        : inSelectionTransition ? HAnimation.selectionMorphCurve
        : focused ? HAnimation.buttonFocusCurve
        : hovered ? HAnimation.buttonHoverCurve
        : HAnimation.buttonReleaseCurve

    property color animatedForeground: targetForeground
    readonly property color foreground: animatedForeground

    signal clicked()

    color: expandedVisual ? "transparent" : targetBackground
    opacity: enabled ? 1 : disabledOpacity
    scale: Math.min(maximumScale, motion.scale)
    transformOrigin: Item.Center
    transform: Scale {
        origin.x: root.width / 2
        origin.y: root.height / 2
        xScale: root.expandedVisual ? 1 : root.horizontalScale
        yScale: 1
    }

    // Centered background shell rendered during horizontal visual expansion.
    Rectangle {
        id: expandedBackground
        visible: root.expandedVisual
        z: 0
        anchors.centerIn: parent
        width: root.width * root.horizontalScale
        height: root.height
        radius: root.radius
        color: root.targetBackground
        border.width: root.expandedBorderWidth
        border.color: root.expandedBorderColor
        opacity: Math.max(0, Math.min(1,
            root.hoverScaleOnly ? 1 : 1 - root.hoverFadeAmount + motion.hoverProgress * root.hoverFadeAmount))

        // Animate background color transition across interactive states.
        Behavior on color {
            ColorAnimation {
                duration: root.transitionDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.transitionCurve
            }
        }
    }

    // Animate root surface color transition across interactive states.
    Behavior on color {
        ColorAnimation {
            duration: root.transitionDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.transitionCurve
        }
    }

    // Animate text/icon foreground color transition across interactive states.
    Behavior on animatedForeground {
        ColorAnimation {
            duration: root.transitionDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.transitionCurve
        }
    }

    // Animate disabled/enabled opacity fade on state transition.
    Behavior on opacity {
        NumberAnimation {
            duration: HAnimation.buttonReleaseDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: HAnimation.buttonReleaseCurve
        }
    }

    ButtonMotion {
        id: motion
        hovered: root.hovered
        pressed: root.pressed
        selected: root.selected
        focused: root.focused
        available: root.enabled
        hoverScaleDelta: root.hoverScaleOnly ? 0.05 : root.hoverScaleDelta
        pressScaleDelta: root.pressScaleDelta
        selectedScaleDelta: root.selectedScaleDelta
    }

    Text {
        id: label
        z: 1
        anchors.centerIn: parent
        visible: !root.customContent && root.text.length > 0
        text: root.text
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: root.fontSize > 0 ? root.fontSize : Theme.fontSize
    }

    MouseArea {
        id: hitArea
        z: 1000
        anchors.fill: parent
        enabled: root.interactive && root.enabled
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: {
            if (root.hoverSound.length > 0) SoundEffects.play(root.hoverSound)
        }
        onClicked: mouse => {
            if (mouse.button !== Qt.LeftButton) return
            if (root.clickSound.length > 0) SoundEffects.play(root.clickSound)
            root.clicked()
        }
    }
}
