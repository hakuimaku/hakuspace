import QtQuick
import Quickshell
import Quickshell.Wayland
import "../services"
import "base" as Base
import "flare" as Flare

Base.LayerWindow {
    id: root
    required property var modelData
    required property bool wanted
    readonly property bool hasFullscreen: ToplevelManager.toplevels.values.some(function(w) {
        return w.fullscreen && (w.activated || ToplevelManager.activeToplevel === w)
            && (!root.modelData || w.screens.length === 0 || w.screens.includes(root.modelData)
                || w.screens.some(function(s) { return s.name === root.modelData.name }))
    })
    readonly property bool activePrompt: wanted && !hasFullscreen
    readonly property bool reducedMotion: Quickshell.env("HAKUSPACE_REDUCED_MOTION") === "1"
    readonly property bool releaseReady: !activePrompt && openProgress === 0
    property string displayedText: ""
    property real openProgress: 0

    Behavior on openProgress {
        NumberAnimation {
            duration: root.reducedMotion ? 0 : (root.activePrompt ? HAnimation.dockOpenDuration : HAnimation.dockCloseDuration)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.activePrompt ? HAnimation.dockOpenCurve : HAnimation.dockCloseCurve
        }
    }

    screen: modelData
    anchors { top: true; bottom: true; left: true; right: true }
    WlrLayershell.layer: ShellTransitionState.chromeOverlayLayer
    WlrLayershell.namespace: "hakuspace-center-prompt"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    color: "transparent"
    // Visual-only overlay; keep pointer input passing through to windows and edge triggers.
    mask: Region {}

    readonly property var screenBounds: ScreenGeometry.horizontalBounds(width)
    readonly property real horizontalPadding: Theme.pad + Theme.spaceSm
    readonly property real maxFlareWidth: Math.min(Theme.fontSize * 36, Math.max(0, screenBounds.end - screenBounds.start - 2 * (Theme.largeRadius + 8)))
    readonly property real flareWidth: Math.min(maxFlareWidth, Math.max(Math.min(maxFlareWidth, Theme.fontSize * 12),
        Math.ceil(prefixLabel.implicitWidth + Theme.gap + promptMarquee.implicitWidth + horizontalPadding * 2)))
    readonly property real promptHeight: Math.max(Theme.topBarHeight, Theme.fontSize * 2.4 + Theme.spaceXs * 2)

    onActivePromptChanged: openProgress = activePrompt ? 1 : 0
    Component.onCompleted: {
        if (CenterState.activePromptText !== "") displayedText = CenterState.activePromptText
        Qt.callLater(function() { if (root && root.activePrompt) root.openProgress = 1 })
    }

    Connections {
        target: CenterState
        function onActivePromptTextChanged() {
            if (CenterState.activePromptText !== "") root.displayedText = CenterState.activePromptText
        }
    }

    Flare.FlareSurface {
        y: ScreenGeometry.topBorderThickness
        attach: Flare.FlareHost.Top
        start: (root.width - root.flareWidth) / 2
        end: (root.width + root.flareWidth) / 2
        currentHeight: root.promptHeight * root.openProgress
        bounds: root.screenBounds
        r: Theme.largeRadius + 6
        rf: Theme.hugRadius
        surfaceColor: Theme.surface
        visible: root.openProgress > 0 && root.flareWidth > 0

        Row {
            id: contentRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: root.horizontalPadding
            anchors.rightMargin: root.horizontalPadding
            y: Math.round((parent.height - height) / 2)
            height: root.promptHeight
            spacing: Theme.gap
            opacity: root.activePrompt && root.openProgress > 0.35 ? 1 : 0
            visible: opacity > 0

            Behavior on opacity {
                NumberAnimation { duration: root.reducedMotion ? 0 : HAnimation.fast }
            }

            Text {
                id: prefixLabel
                anchors.verticalCenter: parent.verticalCenter
                text: "H A K U ● "
                color: Theme.accent
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize
                font.weight: Font.Bold
            }

            Base.MarqueeText {
                id: promptMarquee
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, contentRow.width - prefixLabel.implicitWidth - contentRow.spacing)
                height: parent.height
                text: root.displayedText
                color: Theme.fg
                fontFamily: Theme.fontFamily
                fontPixelSize: Theme.fontSize
                fontWeight: Font.Bold
            }
        }
    }
}
