import QtQuick
import Quickshell
import Quickshell.Wayland
import "../services"
import "appbar" as AppBar
import "bar" as Bar
import "base" as Base
import "base/SafeZoneGeometry.js" as Safe

Item {
    id: root
    required property var modelData
    readonly property bool active: !!modelData && ChromeLayout.taskbarMode
    readonly property bool visualActive: !!modelData && (BarTransitionState.hostActive ? (BarTransitionState.visualEdge === "bottom") : ChromeLayout.taskbarMode)
    readonly property bool always: ShellSettingsStore.barVisibilityMode === "always"
    readonly property bool autoHideActive: visualActive && !always
    readonly property bool reducedMotion: Quickshell.env("HAKUSPACE_REDUCED_MOTION") === "1"
    readonly property real triggerHeight: 4
    // Default and IPC callers share the same output-specific bottom presentation.
    readonly property bool menuOwned: active && UiState.activePanel === "hakumenu"
        && UiState.hakuMenuStyle === "bottomFlare" && UiState.hakuMenuMode !== "closed"
        && UiState.hakuMenuScreenName === modelData.name
    readonly property bool navigationHold: autoHideActive && !!modelData && (
        (UiState.activePanel === "navigation" && UiState.navigationMode !== "closed" && UiState.navigationScreenName === modelData.name)
        || UiState.navigationVisualScreenName === modelData.name
    )
    readonly property bool agentHold: autoHideActive && !!modelData
        && UiState.agentOpen && UiState.agentScreenName === modelData.name
    readonly property bool agentTriggerHold: autoHideActive && !!modelData
        && UiState.agentTriggerScreenName === modelData.name
    readonly property bool externalHold: autoHideActive && !!modelData && (
        navigationHold
        || agentHold
        || agentTriggerHold
        || (TooltipManager.ownsWindow(taskbarWindow) && (TooltipManager.shown || TooltipManager.warm))
        || (UiState.trayMenu && UiState.trayMenu.screenName === modelData.name)
        || (UiState.activePanel === "appMenu" && UiState.appMenu && UiState.appMenu.screenName === modelData.name)
        || (AppBarPreviewService.open && AppBarPreviewService.screenName === modelData.name)
    )
    property bool revealed: false
    readonly property bool shown: active && (always || revealed || externalHold)
    readonly property bool revealTarget: always || (visualActive && (revealed || externalHold))
    readonly property bool barReady: visualActive && revealProgress >= 0.99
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
    readonly property real slideOffsetY: root.targetHeight * (1 - root.revealProgress)
    readonly property real targetHeight: ScreenGeometry.taskbarHeight
    readonly property var safeRect: Safe.rect((taskbarWindow.width - appContent.viewportWidth) / 2 - Theme.hugRadius,
        taskbarWindow.height - targetHeight - appContent.headroom, appContent.viewportWidth + Theme.hugRadius * 2,
        targetHeight + appContent.headroom)
    // Publish only the live center lane in screen coordinates; status modules keep their own input.
    readonly property var centerRect: active ? Safe.rect(
        (taskbarWindow.width - Math.min(taskbarWindow.width, statusModules.centerViewportWidth)) / 2,
        (root.modelData ? root.modelData.height : taskbarWindow.height) - targetHeight,
        Math.min(taskbarWindow.width, statusModules.centerViewportWidth), targetHeight) : null
    property string registeredOutput: ""
    property string readyOutput: ""
    onCenterRectChanged: syncGeometry()
    onModelDataChanged: { syncGeometry(); syncReadyState() }
    Component.onCompleted: { syncGeometry(); syncReadyState() }
    Component.onDestruction: {
        ScreenGeometry.setTaskbarCenterRect(registeredOutput, null)
        ScreenGeometry.setStatusBarReady("bottom", readyOutput, false)
        ScreenGeometry.setStatusBarRevealed("bottom", readyOutput, false)
    }

    function reveal() { if (autoHideActive && !menuOwned) revealed = true }
    function close() { appContent.cancelTermination(); revealed = false }
    function syncReadyState() {
        var name = modelData ? modelData.name : ""
        if (readyOutput && readyOutput !== name) {
            ScreenGeometry.setStatusBarReady("bottom", readyOutput, false)
            ScreenGeometry.setStatusBarRevealed("bottom", readyOutput, false)
        }
        readyOutput = name
        ScreenGeometry.setStatusBarReady("bottom", name, barReady)
        ScreenGeometry.setStatusBarRevealed("bottom", name, visualActive && (always || revealed || externalHold))
    }
    function syncExternalLease() {
        if (!lifetime.active) return
        if (externalHold) lifetime.acquireExternalLease("external")
        else lifetime.releaseExternalLease("external", false)
    }
    onBarReadyChanged: syncReadyState()
    onVisualActiveChanged: {
        if (!visualActive) revealed = false
        syncReadyState()
    }
    onShownChanged: {
        syncReadyState()
        if (shown && autoHideActive) Qt.callLater(function() {
            if (!root || !root.modelData || !root.shown || !root.autoHideActive || !lifetime || !hover) return
            lifetime.forcePointerMode()
            if (hover.hovered) lifetime.pointerEntered(hover.point.position.x, hover.point.position.y)
        })
    }
    onAlwaysChanged: {
        appContent.cancelTermination()
        revealed = !always && hover.hovered
    }
    onNavigationHoldChanged: {
        if (!navigationHold && !agentHold && !hover.hovered) revealed = false
    }
    onAgentHoldChanged: {
        if (!agentHold && !navigationHold && !hover.hovered) revealed = false
    }
    Connections {
        target: UiState
        function onTaskbarRevealRequested(screenName) {
            if (root.autoHideActive && !root.menuOwned && root.modelData && root.modelData.name === screenName)
                root.reveal()
        }
    }
    onExternalHoldChanged: syncExternalLease()

    // Revoke the previous output before publishing resized or restored geometry.
    function syncGeometry() {
        var name = modelData ? modelData.name : ""
        if (registeredOutput && registeredOutput !== name) ScreenGeometry.setTaskbarCenterRect(registeredOutput, null)
        registeredOutput = name
        ScreenGeometry.setTaskbarCenterRect(name, centerRect)
    }
    // Cancel transient feedback without interrupting persisted pin mutations.
    onMenuOwnedChanged: {
        if (!menuOwned) return
        if (TooltipManager.ownsWindow(taskbarWindow)) TooltipManager.dismiss()
        appContent.cancelTermination()
        appContent.cancelReorder()
        appContent.clearPinFeedback()
        appContent.pendingPin = null
        lifetime.reset()
    }

    // Taskbar reserves either the full bar height or the bottom screen rail in autohide mode.
    PanelWindow {
        screen: root.modelData
        anchors { bottom: true; left: true; right: true }
        WlrLayershell.layer: WlrLayer.Bottom
        WlrLayershell.namespace: "hakuspace-taskbar-reservation"
        visible: root.active && (!ChromeLayout.statusBarAutoHide || ScreenGeometry.borderThickness > 0)
        color: "transparent"
        implicitHeight: ChromeLayout.statusBarAutoHide ? ScreenGeometry.borderThickness : root.targetHeight
        exclusiveZone: ChromeLayout.statusBarAutoHide ? ScreenGeometry.borderThickness : root.targetHeight
        mask: Region {}
    }
    Base.SafeZoneController {
        id: lifetime
        active: root.active && !root.menuOwned && (root.always || root.shown)
        closeOnPointerExit: true
        containsPoint: function(x, y) {
            return Safe.contains(root.safeRect, x, y)
                || (root.autoHideActive && y >= taskbarWindow.height - root.targetHeight && y <= taskbarWindow.height && x >= 0 && x < taskbarWindow.width)
        }
        onActiveChanged: root.syncExternalLease()
        onCloseRequested: root.close()
    }
    PanelWindow {
        id: taskbarWindow
        readonly property bool bottomChromeHost: true
        readonly property string tooltipEdge: "bottom"
        readonly property real tooltipAttachOffset: root.targetHeight
        screen: root.modelData
        // Bound the bottom drawing plane to bar + icon lift/feedback headroom; tooltips live on WorkareaTooltipHost.
        anchors { bottom: true; left: true; right: true }
        implicitHeight: Math.ceil(root.targetHeight + appContent.headroom + 64)
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.namespace: "hakuspace-taskbar"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore
        visible: !!root.modelData && BarTransitionState.bottomWindowMapped
        contentItem.visible: root.visualActive
        color: "transparent"
        Base.SurfaceScaleResync { surface: taskbarWindow }
        mask: Region {
            x: 0; y: taskbarWindow.height - root.triggerHeight
            width: root.autoHideActive && !root.menuOwned && !root.shown ? taskbarWindow.width : 0
            height: root.autoHideActive && !root.menuOwned && !root.shown ? root.triggerHeight : 0
            Region {
                x: 0
                y: taskbarWindow.height - root.targetHeight
                width: root.visualActive && (root.always || root.shown) ? taskbarWindow.width : 0
                height: root.visualActive && (root.always || root.shown) ? root.targetHeight : 0
            }
            Region {
                x: root.safeRect.x; y: root.safeRect.y
                width: root.visualActive && !root.menuOwned && (root.always || root.shown) ? root.safeRect.width : 0
                height: root.visualActive && !root.menuOwned && (root.always || root.shown) ? root.safeRect.height : 0
            }
        }
        Connections {
            target: taskbarWindow.contentItem.Window.window
            function onActiveChanged() {
                if (!taskbarWindow.contentItem.Window.active) lifetime.releaseKeyboardLease()
            }
        }
        HoverHandler {
            id: hover
            onHoveredChanged: {
                if (!hovered) lifetime.pointerExited()
                else {
                    if (root.autoHideActive) {
                        root.reveal()
                        lifetime.forcePointerMode()
                    }
                    lifetime.pointerEntered(point.position.x, point.position.y)
                }
            }
            onPointChanged: {
                if (hovered && root.autoHideActive && point.position.y >= taskbarWindow.height - root.triggerHeight) root.reveal()
                lifetime.pointerMoved(point.position.x, point.position.y)
            }
        }
        Item {
            width: parent.width
            height: parent.height
            y: root.slideOffsetY
            visible: root.visualActive && root.revealProgress > 0.001
            Rectangle {
                objectName: "taskbar-surface"
                y: taskbarWindow.height - root.targetHeight
                width: taskbarWindow.width
                height: root.targetHeight
                color: Theme.surface
                border.width: 0
            }
            Bar.StatusModules {
                chromeHostActive: root.active
                chromeHostShown: root.shown
                id: statusModules
                y: taskbarWindow.height - root.targetHeight
                ownerWindow: taskbarWindow
                screenName: root.modelData ? root.modelData.name : ""
                presentation: "fullBottom"
                opacity: BarTransitionState.hostActive ? BarTransitionState.modulesOpacity : 1
            }
            AppBar.AppBarContent {
                id: appContent
                anchors.fill: parent
                modelData: root.modelData
                hostWindow: taskbarWindow
                inputLifetime: lifetime
                activationSource: "taskbar"
                active: root.active
                shown: root.active && !root.menuOwned && (root.always || root.shown)
                suppressTooltips: root.menuOwned
                enabled: !root.menuOwned
                opacity: (root.menuOwned ? 0 : 1) * (BarTransitionState.hostActive ? BarTransitionState.modulesOpacity : 1)
                targetHeight: root.targetHeight
                safeRect: root.safeRect
                viewportLimit: statusModules.centerViewportWidth
                pointerX: hover.hovered ? hover.point.position.x : NaN
                pointerY: hover.hovered ? hover.point.position.y - root.slideOffsetY : NaN
            }
        }
    }
}
