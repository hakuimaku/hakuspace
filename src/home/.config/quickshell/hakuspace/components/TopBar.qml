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

    readonly property bool statusActive: BarTransitionState.hostActive ? (BarTransitionState.visualEdge === "top") : ChromeLayout.topStatusBarVisible
    readonly property bool always: ShellSettingsStore.barVisibilityMode === "always"
    readonly property bool autoHideActive: statusActive && !always
    readonly property bool reducedMotion: Quickshell.env("HAKUSPACE_REDUCED_MOTION") === "1"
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
    contentItem.visible: root.statusActive

    property real barH: Theme.topBarHeight
    property real tipAreaH: 220
    readonly property real triggerHeight: 4
    readonly property real barOffsetY: -root.barH * (1 - root.revealProgress)
    // Bound the drawing plane to bar + tooltip/OSD headroom while keeping screen-origin (0, 0).
    anchors { top: true; left: true; right: true }
    implicitHeight: Math.ceil(root.barH + root.tipAreaH)
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "hakuspace-bar"

    function reveal() { if (autoHideActive) revealed = true }
    function close() { revealed = false }
    function syncReadyState() {
        var name = modelData ? modelData.name : ""
        if (readyOutput && readyOutput !== name) {
            ScreenGeometry.setStatusBarReady("top", readyOutput, false)
            ScreenGeometry.setStatusBarRevealed("top", readyOutput, false)
        }
        readyOutput = name
        ScreenGeometry.setStatusBarReady("top", name, barReady)
        ScreenGeometry.setStatusBarRevealed("top", name, shown)
    }

    function syncExternalLease() {
        if (!lifetime.active) return
        if (externalHold) lifetime.acquireExternalLease("external")
        else lifetime.releaseExternalLease("external", false)
    }

    Component.onCompleted: syncReadyState()
    Component.onDestruction: {
        ScreenGeometry.setStatusBarReady("top", readyOutput, false)
        ScreenGeometry.setStatusBarRevealed("top", readyOutput, false)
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
        containsPoint: function(x, y) { return y >= 0 && y < root.barH && x >= 0 && x < root.width }
        onActiveChanged: root.syncExternalLease()
        onCloseRequested: root.close()
    }

    // Keep visuals and live tooltip anchors screen-local on every compositor.
    exclusionMode: ExclusionMode.Ignore
    // Reserve the upper chassis separately from the full-width visual window.
    PanelWindow {
        screen: root.modelData
        anchors { top: true; left: true; right: true }
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.namespace: "hakuspace-bar-reservation"
        color: "transparent"
        implicitHeight: ChromeLayout.statusBarAutoHide ? ScreenGeometry.borderThickness : root.barH
        exclusiveZone: ChromeLayout.statusBarAutoHide ? ScreenGeometry.borderThickness : root.barH
        visible: ChromeLayout.topStatusBarVisible && (!ChromeLayout.statusBarAutoHide || ScreenGeometry.borderThickness > 0)
        mask: Region {}
    }

    color: "transparent"
    visible: BarTransitionState.topWindowMapped

    // Keep the input mask static across slide frames; reserve center 20% top-edge strip when hidden.
    mask: Region {
        x: 0; y: 0
        width: root.autoHideActive && !root.shown ? Math.floor(root.width * 0.40) : 0
        height: root.autoHideActive && !root.shown ? root.triggerHeight : 0
        Region {
            readonly property real rightStart: Math.ceil(root.width * 0.60)
            x: rightStart; y: 0
            width: root.autoHideActive && !root.shown ? Math.max(0, root.width - rightStart) : 0
            height: root.autoHideActive && !root.shown ? root.triggerHeight : 0
        }
        Region {
            x: 0; y: 0
            width: root.statusActive && (root.always || root.shown) ? root.width : 0
            height: root.statusActive && (root.always || root.shown) ? root.barH : 0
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
            if (hovered && point.position.y < root.triggerHeight) root.reveal()
            lifetime.pointerMoved(point.position.x, point.position.y)
        }
    }

    // Primary background chassis and container of the top status bar.
    Rectangle {
        id: barBg
        visible: root.statusActive && root.revealProgress > 0.001
        y: root.barOffsetY
        width: parent.width
        height: root.barH
        color: Theme.surface
        border.width: Theme.borderWidth
        border.color: Theme.border

        Bar.StatusModules {
                chromeHostActive: root.statusActive
                chromeHostShown: root.shown
            objectName: "topbarModules"
            ownerWindow: root
            screenName: root.modelData.name
            opacity: BarTransitionState.hostActive ? BarTransitionState.modulesOpacity : 1
        }
    }

    Bar.LevelOsdBridge {
        id: osdSurface
        visible: ChromeLayout.topBarReserved && CenterState.osdExpansion > 0 && spanWidth > 0
        y: ScreenGeometry.chromeAttachmentY(root.modelData.height)
    }

    SafeZoneDebugOverlay {
        anchors.fill: parent
        screenWidth: root.modelData.width
        screenHeight: root.modelData.height
        anchorRect: TooltipManager.current ? ScreenGeometry.itemRect(TooltipManager.current.target) : null
        localizedAnchorRect: anchorRect
        flareStart: osdSurface.start
        flareEnd: osdSurface.end
    }

    TooltipLayer {
        id: tooltipLayer
        y: barBg.y + root.barH
        tipAreaHeight: root.tipAreaH
    }
}
