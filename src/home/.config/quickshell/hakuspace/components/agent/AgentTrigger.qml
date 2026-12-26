import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import "../base" as Base
import "../../services"

// Keep the bottom-edge 2s dwell trigger resident independently of AgentPanel content.
Base.LayerWindow {
    id: root
    required property var modelData

    readonly property real screenWidth: modelData ? modelData.width : 0
    readonly property real leftEdge: ScreenGeometry.contentLeftEdge
    readonly property real rightEdge: screenWidth - ScreenGeometry.rightInset
    readonly property real usableWidth: Math.max(0, rightEdge - leftEdge)
    readonly property real triggerWidth: Math.round(usableWidth * Theme.agentTriggerWidthRatio)
    readonly property real triggerX: Math.round(leftEdge + (usableWidth - triggerWidth) / 2)
    readonly property real triggerHeight: ChromeLayout.taskbarMode
        ? Theme.agentTriggerHeight
        : Math.max(Theme.agentTriggerHeight, ScreenGeometry.bottomInset)

    readonly property bool hasFullscreen: ToplevelManager.toplevels.values.some(w =>
        w.fullscreen && (w.activated || ToplevelManager.activeToplevel === w)
        && (!root.modelData || w.screens.length === 0 || w.screens.includes(root.modelData)
            || w.screens.some(s => s.name === root.modelData.name)))
    readonly property bool agentActiveHere: !!modelData
        && UiState.agentOpen
        && UiState.agentScreenName === modelData.name
    readonly property bool clickToOpen: ShellSettingsStore.agentOpenTrigger === "click"
    readonly property bool triggerEnabled: !!modelData
        && AppState.shellBackend === "hikai"
        && !LockState.locked
        && !hasFullscreen
        && !agentActiveHere

    property real dwellProgress: 0
    readonly property bool lineVisible: triggerEnabled && edgeHover.hovered
        && (clickToOpen || dwellProgress > 0.01)
    readonly property real flareMaxHeight: 10
    property real flareHeight: lineVisible ? flareMaxHeight : 0
    Behavior on flareHeight {
        NumberAnimation {
            duration: HAnimation.buttonHoverDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: HAnimation.buttonHoverCurve
        }
    }
    readonly property real flareBaseY: ChromeLayout.taskbarMode
        ? height
        : (height - ScreenGeometry.bottomInset)

    screen: root.modelData
    anchors { bottom: true; left: true; right: true }
    WlrLayershell.layer: ShellTransitionState.chromeOverlayLayer
    WlrLayershell.namespace: "hakuspace-agent-trigger"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    visible: root.triggerEnabled || root.flareHeight > 0.1
    color: "transparent"
    implicitHeight: Math.max(1, root.triggerHeight + root.flareMaxHeight + Theme.spaceSm)

    mask: Region {
        x: root.triggerX
        y: root.height - root.triggerHeight
        width: root.triggerEnabled ? root.triggerWidth : 0
        height: root.triggerEnabled ? root.triggerHeight : 0
    }

    function _resetDwell() {
        dwellTimer.stop()
        dwellBarAnim.stop()
        dwellProgress = 0
        if (root.modelData) UiState.setAgentTriggerHover(root.modelData.name, false, NaN)
    }

    onTriggerEnabledChanged: {
        if (!triggerEnabled) _resetDwell()
    }
    onClickToOpenChanged: _resetDwell()
    Component.onDestruction: {
        if (modelData) UiState.setAgentTriggerHover(modelData.name, false, NaN)
    }

    Timer {
        id: dwellTimer
        interval: Math.max(0, HAnimation.agentTriggerDelayMs)
        repeat: false
        onTriggered: {
            root.dwellProgress = 0
            if (root.triggerEnabled && edgeHover.hovered && root.modelData) {
                UiState.setAgentTriggerHover(root.modelData.name, false, NaN)
                UiState.openAgent(root.modelData.name)
            }
        }
    }

    NumberAnimation {
        id: dwellBarAnim
        target: root
        property: "dwellProgress"
        from: 0
        to: 1
        duration: Math.max(1, HAnimation.agentTriggerDelayMs)
        easing.type: Easing.Linear
    }

    HoverHandler {
        id: edgeHover
        onHoveredChanged: {
            if (hovered && root.triggerEnabled && root.modelData) {
                UiState.setAgentTriggerHover(root.modelData.name, true, point.position.x)
                if (ChromeLayout.dockbarActive)
                    UiState.dockRevealRequested(root.modelData.name)
                if (ChromeLayout.taskbarMode && ChromeLayout.statusBarAutoHide)
                    UiState.taskbarRevealRequested(root.modelData.name)

                if (!root.clickToOpen) {
                    if (HAnimation.agentTriggerDelayMs <= 0) {
                        UiState.setAgentTriggerHover(root.modelData.name, false, NaN)
                        UiState.openAgent(root.modelData.name)
                    } else {
                        dwellTimer.interval = Math.max(0, HAnimation.agentTriggerDelayMs)
                        dwellBarAnim.duration = Math.max(1, HAnimation.agentTriggerDelayMs)
                        dwellTimer.restart()
                        dwellBarAnim.restart()
                    }
                }
            } else {
                root._resetDwell()
            }
        }
        onPointChanged: {
            if (hovered && root.triggerEnabled && root.modelData) {
                UiState.setAgentTriggerHover(root.modelData.name, true, point.position.x)
            }
        }
    }

    TapHandler {
        enabled: root.clickToOpen && root.triggerEnabled
        acceptedButtons: Qt.LeftButton
        onTapped: {
            if (edgeHover.hovered && root.modelData) {
                UiState.setAgentTriggerHover(root.modelData.name, false, NaN)
                UiState.openAgent(root.modelData.name)
            }
        }
    }

    // Smooth hill-shaped backdrop that hugs only the active indicator line width.
    readonly property real lineWidth: root.clickToOpen
        ? (root.triggerWidth * 0.32)
        : Math.max(12, (root.triggerWidth - Theme.spaceLg * 2) * root.dwellProgress)

    Shape {
        id: hillBackdrop
        readonly property real h: root.flareHeight
        readonly property real slope: Math.max(18, Math.min(34, h * 3.0))
        readonly property real topSpan: root.lineWidth + Theme.spaceMd
        readonly property real totalW: topSpan + slope * 2
        readonly property real cx: root.triggerX + root.triggerWidth / 2

        visible: h > 0.1
        x: Math.round(cx - totalW / 2)
        y: root.flareBaseY - h
        width: totalW
        height: h + 2
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            fillColor: Theme.surface
            strokeColor: "transparent"
            PathSvg {
                path: {
                    var w = hillBackdrop.totalW
                    var h = hillBackdrop.h
                    var s = hillBackdrop.slope
                    return "M 0 " + h
                        + " C " + (s * 0.55) + " " + h + " " + (s * 0.45) + " 0 " + s + " 0"
                        + " L " + (w - s) + " 0"
                        + " C " + (w - s * 0.45) + " 0 " + (w - s * 0.55) + " " + h + " " + w + " " + h
                        + " L " + w + " " + (h + 2)
                        + " L 0 " + (h + 2) + " Z"
                }
            }
        }
    }

    // Subtle centered indicator that fades in inside the hill crest.
    Rectangle {
        height: Math.min(3, root.triggerHeight)
        width: root.lineWidth
        x: root.triggerX + (root.triggerWidth - width) / 2
        y: root.flareBaseY - (root.flareHeight + height) / 2
        radius: height / 2
        color: Theme.accent
        opacity: root.lineVisible ? (root.clickToOpen ? 0.85 : 1.0) : 0.0
        Behavior on opacity {
            NumberAnimation {
                duration: HAnimation.effects
                easing.type: Easing.BezierSpline
                easing.bezierCurve: HAnimation.effectsCurve
            }
        }
        visible: opacity > 0.01
    }
}
