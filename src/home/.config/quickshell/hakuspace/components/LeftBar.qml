import QtQuick
import Quickshell
import Quickshell.Wayland
import "../services"
import "bar" as Bar
import "base"

PanelWindow {
    id: root
    required property var modelData
    screen: modelData
    // RoundedScreen owns the only left exclusive zone; bound width to rail + tooltip headroom.
    anchors { top: true; bottom: true; left: true }
    implicitWidth: Math.min(root.modelData ? root.modelData.width : 580, Math.ceil(ScreenGeometry.leftBarWidth + 500 + ScreenGeometry.borderThickness * 2))
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "hakuspace-leftbar"
    readonly property bool statusActive: BarTransitionState.hostActive ? (BarTransitionState.visualEdge === "left") : ChromeLayout.leftBarMode
    readonly property bool always: ShellSettingsStore.barVisibilityMode === "always"
    readonly property bool autoHideActive: statusActive && !always
    readonly property bool reducedMotion: Quickshell.env("HAKUSPACE_REDUCED_MOTION") === "1"
    readonly property real triggerWidth: 4
    readonly property bool navigationHold: autoHideActive && !!modelData && (
        (UiState.activePanel === "navigation" && UiState.navigationMode !== "closed" && UiState.navigationScreenName === modelData.name)
        || UiState.navigationVisualScreenName === modelData.name
    )
    readonly property bool externalHold: autoHideActive && !!modelData && (
        navigationHold
        || (TooltipManager.activeBar === root && (TooltipManager.shown || TooltipManager.warm))
        || (UiState.trayMenu && UiState.trayMenu.screenName === modelData.name)
    )
    property bool revealed: false
    readonly property bool shown: statusActive && (always || revealed || externalHold)
    readonly property bool revealTarget: always || (statusActive && (revealed || externalHold))
    readonly property bool barReady: statusActive && revealProgress >= 0.99
    property string readyOutput: ""
    property real revealProgress: revealTarget ? 1.0 : 0.0
    Behavior on revealProgress {
        NumberAnimation {
            duration: root.reducedMotion ? 0 : (root.revealTarget ? HAnimation.dockOpenDuration : HAnimation.dockCloseDuration)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.revealTarget ? HAnimation.dockOpenCurve : HAnimation.dockCloseCurve
            onRunningChanged: {
                if (running) lifetime.beginAnimationLease()
                else lifetime.endAnimationLease()
            }
        }
    }
    readonly property real barOffsetX: -bar.width * (1 - root.revealProgress)

    color: "transparent"
    visible: BarTransitionState.leftWindowMapped
    contentItem.visible: root.statusActive

    function reveal() { if (autoHideActive) revealed = true }
    function close() { revealed = false }
    function syncReadyState() {
        var name = modelData ? modelData.name : ""
        if (readyOutput && readyOutput !== name) {
            ScreenGeometry.setStatusBarReady("left", readyOutput, false)
            ScreenGeometry.setStatusBarRevealed("left", readyOutput, false)
        }
        readyOutput = name
        ScreenGeometry.setStatusBarReady("left", name, barReady)
        ScreenGeometry.setStatusBarRevealed("left", name, shown)
    }

    function syncExternalLease() {
        if (!lifetime.active) return
        if (externalHold) lifetime.acquireExternalLease("external")
        else lifetime.releaseExternalLease("external", false)
    }

    Component.onCompleted: syncReadyState()
    Component.onDestruction: {
        ScreenGeometry.setStatusBarReady("left", readyOutput, false)
        ScreenGeometry.setStatusBarRevealed("left", readyOutput, false)
    }
    onModelDataChanged: syncReadyState()
    onBarReadyChanged: syncReadyState()

    onShownChanged: {
        syncReadyState()
        if (shown && autoHideActive) Qt.callLater(function() {
            if (!root || !root.modelData || !root.shown || !root.autoHideActive) return
            lifetime.forcePointerMode()
            if (hover.hovered) lifetime.pointerEntered(hover.point.position.x, hover.point.position.y)
        })
    }
    onAlwaysChanged: revealed = !always && hover.hovered
    onStatusActiveChanged: if (!statusActive) revealed = false
    onNavigationHoldChanged: {
        if (!navigationHold && !hover.hovered) revealed = false
    }
    onExternalHoldChanged: syncExternalLease()

    SafeZoneController {
        id: lifetime
        active: root.autoHideActive && root.shown
        closeOnPointerExit: true
        containsPoint: function(x, y) { return x >= 0 && x < ScreenGeometry.leftBarWidth && y >= 0 && y < root.height }
        onActiveChanged: root.syncExternalLease()
        onCloseRequested: root.close()
    }

    mask: Region {
        x: 0; y: 0
        width: root.autoHideActive && !root.shown ? root.triggerWidth : 0
        height: root.autoHideActive && !root.shown ? root.height : 0
        Region {
            x: 0; y: 0
            width: root.statusActive && (root.always || root.shown) ? ScreenGeometry.leftBarWidth : 0
            height: root.statusActive && (root.always || root.shown) ? root.height : 0
        }
    }

    HoverHandler {
        id: hover
        enabled: root.autoHideActive
        onHoveredChanged: {
            if (!hovered) lifetime.pointerExited()
            else {
                root.reveal()
                lifetime.forcePointerMode()
                lifetime.pointerEntered(point.position.x, point.position.y)
            }
        }
        onPointChanged: {
            if (hovered && point.position.x < root.triggerWidth) root.reveal()
            lifetime.pointerMoved(point.position.x, point.position.y)
        }
    }

    Rectangle {
        id: bar
        visible: root.statusActive && root.revealProgress > 0.001
        x: root.barOffsetX
        width: ScreenGeometry.leftBarWidth
        height: parent.height
        color: Theme.surface
        Bar.LeftStatusModules {
                chromeHostActive: root.statusActive
                chromeHostShown: root.shown
            anchors.fill: parent
            screenName: root.modelData.name
            ownerWindow: root
            opacity: BarTransitionState.hostActive ? BarTransitionState.modulesOpacity : 1
        }
    }
    TooltipLayer {
        anchors.fill: parent
        leftAttached: true
        sideAttachmentX: Math.max(ScreenGeometry.contentLeftEdge, bar.x + bar.width)
        screenName: root.modelData.name
    }
}
