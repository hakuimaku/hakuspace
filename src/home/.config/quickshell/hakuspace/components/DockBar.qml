import QtQuick
import Quickshell
import Quickshell.Wayland
import "../services"
import "base" as Base
import "appbar" as AppBar
import "base/SafeZoneGeometry.js" as Safe
import "dock" as Dock
import "dock/DockGeometry.js" as Geometry

Item {
    id: root
    required property var modelData
    // Release input and reservations immediately while preserving closing frames.
    readonly property bool enabledDock: !!modelData && ChromeLayout.dockbarActive
    readonly property bool keepMounted: enabledDock || (ChromeLayout.statusBarMode && morph.height > 0)
    readonly property bool always: ShellSettingsStore.dockVisibilityMode === "always"
    readonly property string activeWorkspaceName: {
        if (!modelData || !WM.workspaces) return ""
        var ws = WM.workspaces.find(function(item) { return !item.special && item.active && item.output === modelData.name })
        return ws ? String(ws.name) : ""
    }
    readonly property bool hasMaximized: !!modelData && (
        ToplevelManager.toplevels.values.some(w =>
            w.maximized && !w.fullscreen && (w.activated || ToplevelManager.activeToplevel === w)
            && (w.screens.length === 0 || w.screens.includes(root.modelData) || w.screens.some(s => s.name === root.modelData.name)))
        || (HyprlandWindowActions.shared && HyprlandWindowActions.windows.some(row =>
            row.maximized && !row.fullscreen && !row.minimized && !row.special
            && row.monitor === root.modelData.name
            && (!root.activeWorkspaceName || String(row.workspace) === root.activeWorkspaceName)))
    )
    readonly property bool maximizedExpanded: enabledDock && always && hasMaximized
    readonly property int iconSize: ShellSettingsStore.dockIconSize
    // Four pixels above the item; indicators keep two pixels below them.
    readonly property real targetHeight: ScreenGeometry.dockbarHeight
    // Follow frame reservations explicitly without consuming the Dock's own zone.
    readonly property real bottomInset: ScreenGeometry.bottomInset
    readonly property real sideInset: ScreenGeometry.leftInset
    readonly property real dockLeftMargin: maximizedExpanded && ChromeLayout.leftBarMode ? ScreenGeometry.contentLeftEdge : sideInset
    readonly property real dockRightMargin: sideInset
    readonly property real horizontalPadding: 24
    // A removed output becomes null before its Variants delegate is destroyed.
    readonly property real targetWidth: modelData
        ? (maximizedExpanded ? Math.max(0, modelData.width - dockLeftMargin - dockRightMargin)
            : Math.min(Math.max(0, ScreenGeometry.dockWidthLimit(modelData.width)),
                appContent.contentWidth + horizontalPadding * 2)) : 0
    // Only the owning output hides its Dock while the bottom menu or Agent layer is open.
    readonly property bool menuOwned: enabledDock && UiState.activePanel === "hakumenu"
        && UiState.hakuMenuSource === "dockbar" && UiState.hakuMenuScreenName === modelData.name
    readonly property bool agentOwned: enabledDock && UiState.agentOpen
        && UiState.agentScreenName === modelData.name
    readonly property bool overlayOwned: menuOwned || agentOwned
    readonly property bool reducedMotion: Quickshell.env("HAKUSPACE_REDUCED_MOTION") === "1"
    // Install restored geometry before revealing the stable Dock window's content.
    property bool menuGeometrySuspended: false
    readonly property bool appMenuDockLease: !!modelData && UiState.activePanel === "appMenu"
        && UiState.appMenu && UiState.appMenu.screenName === modelData.name
    readonly property bool appPreviewDockLease: !!modelData && AppBarPreviewService.open
        && AppBarPreviewService.screenName === modelData.name
    readonly property bool agentTriggerHold: enabledDock && !overlayOwned && !suppressRevealAfterAgent && !!modelData
        && UiState.agentTriggerScreenName === modelData.name
    readonly property bool shown: enabledDock && !overlayOwned && (always || revealed || appMenuDockLease || appPreviewDockLease || agentTriggerHold)
    property bool revealed: false
    property string registeredOutput: ""
    readonly property var triggerRect: Geometry.trigger(dockWindow.width, dockWindow.height)
    readonly property var safeRect: Geometry.envelope(dockWindow.width, dockWindow.height,
        targetWidth + (maximizedExpanded ? 0 : Theme.hugRadius * 2), targetHeight + bottomInset,
        morph.width + (maximizedExpanded ? 0 : Theme.hugRadius * 2), morph.height + bottomInset, appContent.headroom)
    readonly property var safeZones: shown ? [triggerRect, safeRect] : []
    // Release compact input immediately while its closing frames finish.
    onEnabledDockChanged: {
        if (!enabledDock) { revealed = false; appContent.cancelTermination(); appContent.cancelReorder(); appContent.clearPinFeedback(); UiState.closeAppMenuIfScreen(modelData ? modelData.name : "") }
    }
    Component.onCompleted: syncGeometry()
    Component.onDestruction: {
        ScreenGeometry.setDockbarShown(registeredOutput, false)
    }
    onShownChanged: {
        syncGeometry()
        if (!shown) { appContent.cancelTermination(); appContent.cancelReorder(); appContent.clearPinFeedback(); UiState.closeAppMenuIfScreen(modelData ? modelData.name : "") }
        else Qt.callLater(function() {
            if (!root || !root.modelData || !root.shown || !lifetime || !hover) return
            if (root.agentTriggerHold) lifetime.acquireExternalLease("agentTrigger")
            lifetime.forcePointerMode()
            if (hover.hovered) lifetime.pointerEntered(hover.point.position.x, hover.point.position.y)
        })
    }
    onAlwaysChanged: {
        appContent.cancelTermination()
        revealed = !always && hover.hovered
    }

    // Revealing persistent chrome does not change UiState's transient panel ownership.
    function reveal() { if (enabledDock && !always && !overlayOwned && !suppressRevealAfterAgent) revealed = true }
    function close() { appContent.cancelTermination(); revealed = false }
    // Snap hidden Dock geometry and cancel transient input during HakuMenu ownership.
    onMenuOwnedChanged: {
        if (!menuOwned) {
            Qt.callLater(function() {
                if (root && root.modelData && !root.menuOwned) root.menuGeometrySuspended = false
            })
            return
        }
        menuGeometrySuspended = true
        revealed = false
        TooltipManager.dismiss()
        appContent.cancelTermination()
        appContent.cancelReorder()
        appContent.clearPinFeedback()
        appContent.pendingPin = null
    }
    property bool suppressRevealAfterAgent: false
    Timer {
        id: agentCloseGuardTimer
        interval: 350
        repeat: false
        onTriggered: root.suppressRevealAfterAgent = false
    }
    // Close DockBar smoothly like autohide when Agent opens, and do not auto-reopen on close.
    onAgentOwnedChanged: {
        if (agentOwned) {
            suppressRevealAfterAgent = false
            agentCloseGuardTimer.stop()
            revealed = false
            lifetime.releaseExternalLease("agentTrigger", false)
            TooltipManager.dismiss()
            appContent.cancelTermination()
            appContent.cancelReorder()
            appContent.clearPinFeedback()
            appContent.pendingPin = null
        } else if (!always) {
            revealed = false
            suppressRevealAfterAgent = true
            agentCloseGuardTimer.restart()
        }
    }
    Connections {
        target: UiState
        function onHakuMenuReturnRequested(screenName) {
            if (root.menuOwned && root.modelData && root.modelData.name === screenName) root.revealed = true
        }
        function onDockRevealRequested(screenName) {
            if (root.enabledDock && !root.overlayOwned && !root.always && !root.suppressRevealAfterAgent
                    && root.modelData && root.modelData.name === screenName)
                root.reveal()
        }
    }
    // Remove stale output entries before publishing the current visible state.
    function syncGeometry() {
        var name = modelData ? modelData.name : ""
        if (registeredOutput && registeredOutput !== name) ScreenGeometry.setDockbarShown(registeredOutput, false)
        registeredOutput = name
        ScreenGeometry.setDockbarShown(name, shown)
    }
    onAgentTriggerHoldChanged: {
        if (agentTriggerHold) {
            if (!always) revealed = true
            if (lifetime.active) lifetime.acquireExternalLease("agentTrigger")
        } else {
            lifetime.releaseExternalLease("agentTrigger", false)
        }
    }
    Base.SafeZoneController {
        id: lifetime
        active: root.shown
        closeOnPointerExit: true
        containsPoint: function(x, y) { return Safe.containsAny(root.safeZones, x, y) }
        onCloseRequested: {
            if (root.always) appContent.cancelTermination()
            else root.close()
        }
    }
    Dock.DockMorph {
        id: morph
        shown: root.shown
        targetWidth: root.targetWidth
        targetHeight: root.targetHeight
        reducedMotion: root.reducedMotion || root.menuOwned || root.menuGeometrySuspended
        onMovingChanged: {
            if (moving) lifetime.beginAnimationLease()
            else lifetime.endAnimationLease()
        }
    }

    // Reserve once per reveal; visual animation never changes the zone's height.
    PanelWindow {
        screen: root.modelData
        anchors { bottom: true; left: true; right: true }
        WlrLayershell.layer: WlrLayer.Bottom
        WlrLayershell.namespace: "hakuspace-dock-reservation"
        visible: root.shown && ShellSettingsStore.dockExclusiveSpace
        color: "transparent"
        implicitHeight: root.targetHeight + root.bottomInset
        exclusiveZone: root.targetHeight + root.bottomInset
        mask: Region {}
    }
    PanelWindow {
        id: dockWindow
        // ScreenGeometry captures anchors relative to this bounded bottom window.
        readonly property bool bottomChromeHost: true
        readonly property string tooltipEdge: "bottom"
        readonly property real tooltipAttachOffset: root.targetHeight
        screen: root.modelData
        anchors { bottom: true; left: true; right: true }
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.namespace: "hakuspace-dock"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore
        margins.left: root.dockLeftMargin
        margins.right: root.dockRightMargin
        visible: ChromeLayout.statusBarMode && (root.enabledDock || morph.height > 0)
        color: "transparent"
        implicitHeight: Math.ceil(root.targetHeight + appContent.headroom + 64)
        Base.SurfaceScaleResync { surface: dockWindow }
        // Keyboard navigation ends when an application or another panel takes focus.
        Connections {
            target: dockWindow.contentItem.Window.window
            function onActiveChanged() {
                if (!dockWindow.contentItem.Window.active) lifetime.releaseKeyboardLease()
            }
        }
        mask: Region {
            x: root.triggerRect.x; y: root.triggerRect.y
            width: root.enabledDock && !root.overlayOwned ? root.triggerRect.width : 0
            height: root.enabledDock && !root.overlayOwned ? root.triggerRect.height : 0
            Region {
                x: root.shown ? root.safeRect.x : (dockWindow.width - morph.width) / 2
                y: root.shown ? root.safeRect.y : dockWindow.height - root.bottomInset - morph.height
                width: !root.enabledDock || root.overlayOwned ? 0 : root.shown ? root.safeRect.width : morph.width
                height: !root.enabledDock || root.overlayOwned ? 0 : root.shown ? root.safeRect.height : morph.height
            }

        }
        HoverHandler {
            id: hover
            onHoveredChanged: {
                if (!hovered) lifetime.pointerExited()
                else {
                    root.reveal()
                    lifetime.pointerEntered(point.position.x, point.position.y)
                }
            }
            onPointChanged: {
                if (hovered && Safe.contains(root.triggerRect, point.position.x, point.position.y)) root.reveal()
                lifetime.pointerMoved(point.position.x, point.position.y)
            }
        }
        Dock.DockFlareSurface {
            id: surface
            flatEdge: root.maximizedExpanded
            x: (dockWindow.width - width) / 2
            y: dockWindow.height - root.bottomInset - height
            width: morph.width
            height: morph.height
            visible: !root.menuOwned && height > 0.1
        }
        AppBar.AppBarContent {
            id: appContent
            anchors.fill: parent
            modelData: root.modelData
            hostWindow: dockWindow
            inputLifetime: lifetime
            activationSource: "dockbar"
            active: root.enabledDock
            shown: root.shown
            suppressTooltips: root.overlayOwned || root.appMenuDockLease || root.appPreviewDockLease
            enabled: !root.overlayOwned
            opacity: root.menuOwned ? 0 : 1
            bottomInset: root.bottomInset
            sideInset: root.dockLeftMargin
            targetHeight: root.targetHeight
            safeRect: root.safeRect
            visualHeight: morph.height
            viewportLimit: Math.max(0, (root.maximizedExpanded ? Math.min(morph.width, ScreenGeometry.dockWidthLimit(root.modelData ? root.modelData.width : 0)) : morph.width) - root.horizontalPadding * 2) + hoverPadding * 2
            pointerX: hover.hovered ? hover.point.position.x : NaN
            pointerY: hover.hovered ? hover.point.position.y : NaN
        }
    }
}
