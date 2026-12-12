import QtQuick
import Quickshell
import Quickshell.Wayland
import "../services"
import "flare" as Flare
import "agent" as Agent

Item {
    id: root
    required property var modelData

    readonly property bool panelOpen: !!modelData
        && UiState.activePanel === "agent"
        && UiState.agentScreenName === modelData.name
    readonly property bool panelClosing: panelOpen && UiState.agentCloseRequested
    readonly property bool choosingPath: UiState.nativeDialogOwner === "agent"
        && UiState.nativeDialogScreenName === modelData?.name
    readonly property bool releaseReady: !panelOpen && reveal <= 0.001 && !revealAnim.running
    readonly property bool hasFullscreen: ToplevelManager.toplevels.values.some(w =>
        w.fullscreen && (w.activated || ToplevelManager.activeToplevel === w)
        && (!root.modelData || w.screens.length === 0 || w.screens.includes(root.modelData)
            || w.screens.some(s => s.name === root.modelData.name)))

    readonly property real screenWidth: modelData ? modelData.width : 0
    readonly property real screenHeight: modelData ? modelData.height : 0
    readonly property real leftEdge: ScreenGeometry.contentLeftEdge
    readonly property real rightEdge: screenWidth - ScreenGeometry.rightInset
    readonly property real usableWidth: Math.max(0, rightEdge - leftEdge)
    readonly property real leftLimit: leftEdge + Theme.hugRadius
    readonly property real rightLimit: rightEdge - Theme.hugRadius
    readonly property real maxUsableWidth: Math.max(360, rightLimit - leftLimit)
    readonly property real panelWidth: Math.round(Math.min(Math.max(Theme.agentPanelMinWidth, usableWidth * Theme.agentPanelWidthRatio), maxUsableWidth))
    readonly property real attachY: ChromeLayout.taskbarMode
        ? (screenHeight - ScreenGeometry.taskbarHeight)
        : (screenHeight - ScreenGeometry.bottomInset)
    readonly property real maxUsableHeight: Math.max(260, attachY - ScreenGeometry.topChromeHeight - 32)
    readonly property real panelHeight: Math.round(Math.min(Math.max(Theme.agentPanelMinHeight, screenHeight * Theme.agentPanelHeightRatio), maxUsableHeight))
    readonly property real startX: Math.round(leftLimit + (maxUsableWidth - panelWidth) / 2)
    readonly property real endX: startX + panelWidth

    property real reveal: 0
    readonly property real currentHeight: Math.max(0, panelHeight * reveal)
    readonly property bool interactionReady: panelOpen && !panelClosing && reveal >= 0.98

    function _syncAnimation() {
        revealAnim.stop()
        if (panelOpen && !panelClosing) {
            revealAnim.to = 1
            revealAnim.duration = Math.max(1, Math.round(HAnimation.slow * (1 - reveal)))
            revealAnim.easing.bezierCurve = HAnimation.shellCurve
            revealAnim.start()
        } else {
            revealAnim.to = 0
            revealAnim.duration = Math.max(1, Math.round(HAnimation.slow * reveal))
            revealAnim.easing.bezierCurve = HAnimation.shellCurve
            revealAnim.start()
        }
    }

    onPanelOpenChanged: {
        _syncAnimation()
        if (panelOpen) {
            AgentService.openPanel()
            Qt.callLater(function() {
                if (root && root.panelOpen && agentSurface) agentSurface.focusInput()
            })
        }
    }

    onPanelClosingChanged: {
        if (panelOpen) _syncAnimation()
    }

    onInteractionReadyChanged: {
        if (interactionReady && agentSurface) agentSurface.focusInput()
    }

    Component.onDestruction: {
        if (modelData) UiState.forceCloseAgentIfScreen(modelData.name)
    }

    NumberAnimation {
        id: revealAnim
        target: root
        property: "reveal"
        easing.type: Easing.BezierSpline
        onFinished: {
            if (root.panelClosing && root.reveal <= 0.001 && root.modelData) {
                UiState.finishCloseAgent(root.modelData.name)
            }
        }
    }

    // Layer 1: visual Flare bed with bottom-attached hug ears on Top layer.
    PanelWindow {
        id: visualLayer
        screen: root.modelData
        anchors { top: true; bottom: true; left: true; right: true }
        WlrLayershell.layer: root.choosingPath ? WlrLayer.Bottom : WlrLayer.Top
        WlrLayershell.namespace: "hakuspace-agent-flare"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore
        exclusiveZone: 0
        color: "transparent"
        visible: true
        mask: Region {}

        Flare.FlareSurface {
            id: visualSurface
            visible: !root.hasFullscreen && !!root.modelData && (root.panelOpen || root.reveal > 0.001)
            attach: Flare.FlareHost.Bottom
            x: 0
            y: root.attachY
            width: visualLayer.width
            height: 1
            start: root.startX
            end: root.endX
            currentHeight: root.currentHeight
            bounds: ({ start: root.leftEdge, end: root.rightEdge })
            r: Theme.largeRadius + 8
            rf: Theme.hugRadius
            bottomRadius: Theme.hugRadius
            surfaceColor: Theme.surface
        }
    }

    // Layer 2: interactive core on Overlay layer.
    PanelWindow {
        id: contentLayer
        screen: root.modelData
        anchors { top: true; bottom: true; left: true; right: true }
        WlrLayershell.layer: root.choosingPath ? WlrLayer.Bottom : ShellTransitionState.chromeOverlayLayer
        WlrLayershell.namespace: "hakuspace-agent"
        WlrLayershell.keyboardFocus: root.panelOpen && !root.panelClosing && UiState.ownsInteraction("agent", root.modelData.name)
            ? WlrKeyboardFocus.Exclusive
            : WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore
        exclusiveZone: 0
        color: "transparent"
        visible: !!root.modelData && (root.panelOpen || root.reveal > 0.001)
        mask: Region {
            width: root.panelOpen && !root.panelClosing && !root.choosingPath ? root.screenWidth : 0
            height: root.panelOpen && !root.panelClosing && !root.choosingPath ? root.screenHeight : 0
        }

        MouseArea {
            anchors.fill: parent
            enabled: root.panelOpen && !root.panelClosing && !root.choosingPath
            onClicked: UiState.closeAgent()
        }

        Rectangle {
            id: bodyContainer
            x: root.startX
            y: root.attachY - root.currentHeight
            width: root.panelWidth
            height: root.currentHeight
            topLeftRadius: Theme.hugRadius
            topRightRadius: Theme.hugRadius
            bottomLeftRadius: root.hasFullscreen ? Theme.hugRadius : 0
            bottomRightRadius: root.hasFullscreen ? Theme.hugRadius : 0
            color: Theme.surface
            clip: true
            visible: root.currentHeight > 0.5

            // Prevent clicks inside the panel from falling through to outside dismiss.
            MouseArea {
                anchors.fill: parent
                onPressed: mouse => {
                    if (root.modelData) UiState.claimInteraction("agent", root.modelData.name)
                    mouse.accepted = true
                }
            }

            Agent.AgentSurface {
                id: agentSurface
                anchors.fill: parent
                opacity: Math.max(0, Math.min(1, (root.reveal - 0.35) / 0.65))
                onRequestClose: UiState.closeAgent()
            }
        }

        Item {
            id: keyBridge
            focus: root.panelOpen && !root.panelClosing
            Keys.onEscapePressed: event => {
                UiState.closeAgent()
                event.accepted = true
            }
        }
    }
}
