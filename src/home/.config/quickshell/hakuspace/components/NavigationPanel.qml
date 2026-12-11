import QtQuick
import Quickshell
import Quickshell.Wayland
import "../services"
import "base" as Base
import "base/SafeZoneGeometry.js" as SafeZoneGeometry
import "flare" as Flare
import "sidebar" as Sidebar
import "sidebar/NavigationGeometry.js" as NavigationGeometry
import "dashboard" as Dashboard

Item {
    id: root
    // Release only after the surface has finished its visual close.
    readonly property bool releaseReady: !panelOpen && !closing && !openMorph.running && !closeMorph.running && !dashboardMorphAnim.running
    // Empty Niri workspaces leave Top surfaces visible even if an off-workspace toplevel still reports activated/fullscreen.
    readonly property bool niriActiveWorkspaceEmpty: WM.backendName === "niri" && !!root.modelData
        && WM.workspaces.some(ws => ws.output === root.modelData.name && ws.active && ws.windows === 0)
    readonly property bool rawHasFullscreen: !niriActiveWorkspaceEmpty && ToplevelManager.toplevels.values.some(w =>
        w.fullscreen && (w.activated || ToplevelManager.activeToplevel === w)
        && (!root.modelData || w.screens.length === 0 || w.screens.includes(root.modelData) || w.screens.some(s => s.name === root.modelData.name)))
    readonly property bool anyToplevelActive: !!ToplevelManager.activeToplevel
        || ToplevelManager.toplevels.values.some(w => w.activated)
    readonly property bool hasFullscreenToplevelOnScreen: !niriActiveWorkspaceEmpty && ToplevelManager.toplevels.values.some(w =>
        w.fullscreen && (!root.modelData || w.screens.length === 0 || w.screens.includes(root.modelData) || w.screens.some(s => s.name === root.modelData.name)))
    // Preserve fullscreen state only while our OnDemand/Exclusive Overlay holds keyboard focus.
    property bool latchedFullscreen: false
    function syncFullscreenLatch() {
        if (rawHasFullscreen) latchedFullscreen = true
        else if (!hasFullscreenToplevelOnScreen || (!panelOpen && !closing) || anyToplevelActive) latchedFullscreen = false
    }
    onRawHasFullscreenChanged: syncFullscreenLatch()
    onAnyToplevelActiveChanged: syncFullscreenLatch()
    onHasFullscreenToplevelOnScreenChanged: syncFullscreenLatch()
    onClosingChanged: {
        syncFullscreenLatch()
        syncDashboardLeases()
    }
    Component.onCompleted: syncFullscreenLatch()
    readonly property bool hasFullscreen: rawHasFullscreen || (latchedFullscreen && hasFullscreenToplevelOnScreen)
    required property var modelData
    // The screen host can preserve widget selection without retaining Dashboard UI.
    property QtObject dashboardState: QtObject {
        property int widgetIndex: 0
        property int calendarMonthOffset: 0
        property real customWidth: 0
        property real customHeight: 0
    }

    readonly property bool panelOpen: UiState.activePanel === "navigation"
                                      && UiState.navigationMode !== "closed"
                                      && UiState.navigationScreenName === modelData.name
    readonly property bool dashboardExpanded: panelOpen && UiState.navigationMode === "handoff-dashboard"
    readonly property bool dashboardVisuallyActive: dashboardExpanded || dashboardMorphProgress > 0.001
    property real dashboardMorphProgress: 0.0
    property bool dashboardPinned: false
    readonly property bool dashboardInputActive: dashboardExpanded && !!dashboardLoader.item && dashboardLoader.item.inputActive
    readonly property bool dashboardResizing: dashboardExpanded && !!dashboardLoader.item && dashboardLoader.item.resizing

    function syncDashboardLeases() {
        var keepOpen = panelOpen && dashboardExpanded && !closing
        if (keepOpen && dashboardPinned) lifetime.acquireExternalLease("dashboard-pin")
        else lifetime.releaseExternalLease("dashboard-pin", false)

        if (keepOpen && dashboardInputActive) lifetime.acquireExternalLease("dashboard-input")
        else lifetime.releaseExternalLease("dashboard-input", false)

        if (keepOpen && dashboardResizing) lifetime.acquireExternalLease("dashboard-resize")
        else lifetime.releaseExternalLease("dashboard-resize", false)
    }

    onDashboardPinnedChanged: syncDashboardLeases()
    onDashboardInputActiveChanged: syncDashboardLeases()
    onDashboardResizingChanged: syncDashboardLeases()

    onDashboardExpandedChanged: {
        dashboardMorphAnim.stop()
        if (dashboardExpanded) {
            dashboardMorphAnim.from = dashboardMorphProgress
            dashboardMorphAnim.to = 1.0
            dashboardMorphAnim.duration = HAnimation.dashboardOpenDuration
            dashboardMorphAnim.easing.bezierCurve = HAnimation.dashboardOpenCurve
            dashboardMorphAnim.start()
        } else {
            dashboardPinned = false
            dashboardMorphAnim.from = dashboardMorphProgress
            dashboardMorphAnim.to = 0.0
            dashboardMorphAnim.duration = HAnimation.dashboardCloseDuration
            dashboardMorphAnim.easing.bezierCurve = HAnimation.dashboardCloseCurve
            dashboardMorphAnim.start()
            if (panelOpen) {
                selectedIndex = 0
                hoveredIndex = -1
                Qt.callLater(function() {
                    if (!root) return
                    if (root.panelOpen)
                        keyHandler.forceActiveFocus()
                })
            }
        }
        syncDashboardLeases()
    }

    NumberAnimation {
        id: dashboardMorphAnim
        target: root
        property: "dashboardMorphProgress"
        onFinished: {
            if (root.closingFromDashboard) {
                root.finishVisual()
                Qt.callLater(function() {
                    if (!root) return
                    root.closing = false
                    root.closingFromDashboard = false
                    root.closeCollapseProgress = 0.0
                    root.closeReturnProgress = 0.0
                    root.closeFlareProgress = 0.0
                    root.seedLogoGeometry()
                })
            }
        }
    }

    onDashboardVisuallyActiveChanged: {
        if (root.modelData && (UiState.navigationScreenName === root.modelData.name
                               || UiState.navigationVisualScreenName === root.modelData.name
                               || UiState.navigationScreenName === "")) {
            UiState.dashboardVisuallyActive = dashboardVisuallyActive
        }
    }
    property bool closing: false
    property bool closingFromDashboard: false
    property real dashboardCloseStart: 1
    // Normalize both close phases; an interrupted Dashboard close starts at its current size.
    readonly property real closeProgress: closingFromDashboard
        ? Math.max(0, Math.min(1, 1 - dashboardMorphProgress / dashboardCloseStart))
        : (closeCollapseProgress * HAnimation.navigationCollapseDuration + closeReturnProgress * HAnimation.navigationCloseDuration)
            / Math.max(1, HAnimation.navigationCollapseDuration + HAnimation.navigationCloseDuration)
    readonly property bool workspaceReturnReady: closing && !panelOpen && closeProgress >= 0.5
    onWorkspaceReturnReadyChanged: {
        if (workspaceReturnReady && leftAttached && UiState.navigationVisualScreenName === modelData.name)
            UiState.navigationWorkspaceReturnReady = true
    }
    property int selectedIndex: 0
    property int hoveredIndex: -1

    // Follow the active region angle for both selected and hovered wedges.
    readonly property int activeTargetIndex: hoveredIndex >= 0 ? hoveredIndex : selectedIndex
    property real morphAngle: 270.0

    function updateMorphTarget() {
        if (activeTargetIndex < 0 || activeTargetIndex >= regions.length) return
        var target = regions[activeTargetIndex].labelAngle
        var diff = (target - morphAngle) % 360.0
        if (diff > 180.0) diff -= 360.0
        else if (diff < -180.0) diff += 360.0
        morphAngle = morphAngle + diff
    }

    onActiveTargetIndexChanged: updateMorphTarget()

    Behavior on morphAngle {
        id: morphAngleBehavior
        enabled: root.panelOpen && !root.closing
        NumberAnimation {
            duration: HAnimation.buttonSelectDuration
            easing.bezierCurve: HAnimation.buttonSelectCurve
        }
    }

    // Close is two-phase: first fold the radial sectors into the Logo hub,
    // then return the Logo while the backing retracts into RoundedScreen.
    property real closeCollapseProgress: 0.0
    property real closeReturnProgress: 0.0
    property real closeFlareProgress: 0.0

    // Selection and hover are intentionally separate: selection owns accent;
    // hover uses a neutral gray and expands the sector/icon.
    readonly property color selectedColor: Theme.accent
    readonly property color logoBaseColor: ShellHealth.degraded ? Theme.dangerFill : Theme.accent
    readonly property color hoverColor: Theme.surfaceHighlight(1.35)
    readonly property color idleColor: Theme.surfaceSubtle(1.18)
    readonly property real hoverSliceScale: 1.20
    readonly property real hoverTextScale: 1.40
    readonly property real outerSectorRadius: circleRadius - 7
    readonly property real innerSectorRadius: Math.max(14, circleRadius * 0.18)
    readonly property real hubDiameter: Math.max(18, circleRadius * 0.28)
    readonly property real backingCurveRadius: circleRadius + shellPadding + 60

    // Navigation lives in one Overlay so exclusive zones cannot move it, while
    // the backing contour aligns to the shared RoundedScreen frame geometry.
    readonly property real sideInset: ScreenGeometry.leftInset
    readonly property bool leftAttached: ChromeLayout.leftBarMode
    readonly property bool topBarRevealed: ChromeLayout.topBarMode
        && (!ChromeLayout.statusBarAutoHide || (!!modelData && ScreenGeometry.isStatusBarRevealed("top", modelData.name)))
    readonly property bool taskbarRevealed: ChromeLayout.taskbarMode
        && (!ChromeLayout.statusBarAutoHide || (!!modelData && ScreenGeometry.isStatusBarRevealed("bottom", modelData.name)))
    readonly property bool leftBarRevealed: leftAttached
        && (!ChromeLayout.statusBarAutoHide || (!!modelData && ScreenGeometry.isStatusBarRevealed("left", modelData.name)))
    readonly property real leftSeam: leftAttached
        ? (leftBarRevealed ? ScreenGeometry.leftBarWidth : ScreenGeometry.leftInset) : 0
    readonly property real attachmentY: ScreenGeometry.bottomAttached
        ? (taskbarRevealed ? modelData.height - ScreenGeometry.taskbarHeight : modelData.height - ScreenGeometry.bottomInset)
        : (topBarRevealed ? Theme.topBarHeight : ScreenGeometry.topBorderThickness)
    // Map corner-relative Navigation coordinates around the active chrome seam.
    readonly property real logicalAttachmentY: ScreenGeometry.bottomAttached
        ? (taskbarRevealed ? ScreenGeometry.taskbarHeight : ScreenGeometry.bottomInset)
        : (topBarRevealed ? Theme.topBarHeight : ScreenGeometry.topBorderThickness)
    function mapY(logicalY, objectHeight) {
        var distance = logicalY - logicalAttachmentY
        return ScreenGeometry.bottomAttached ? attachmentY - distance - objectHeight : attachmentY + distance
    }
    function mappedRect(rect) {
        return {x: rect.x, y: mapY(rect.y, rect.height), width: rect.width, height: rect.height}
    }
    readonly property var horizontalBounds: ScreenGeometry.horizontalBounds(modelData.width)
    // Keep the steady-state backing tight around the radial controller.
    readonly property real shellPadding: 4
    readonly property real flareExtraBottom: 8
    readonly property real circleDiameter: Math.max(146, Theme.fontSize * 10.5)
    readonly property real circleRadius: circleDiameter / 2
    readonly property real circularShellDiameter: circleDiameter + shellPadding * 2
    readonly property real shellX: 0
    readonly property real shellY: 0
    readonly property real surfaceStart: leftAttached ? ScreenGeometry.topBorderThickness : sideInset
    readonly property real surfaceWidth: Math.max(0, surfaceEnd - surfaceStart)
    readonly property real surfaceHeight: circularShellDiameter + flareExtraBottom
    readonly property real surfaceEnd: leftAttached ? Math.min(modelData.height - ScreenGeometry.bottomReservation(modelData.name), surfaceHeight)
        : Math.min(horizontalBounds.end, circularShellDiameter + flareExtraBottom)
    readonly property real flareTargetHeight: leftAttached ? Math.max(0, surfaceHeight - leftSeam) : Math.max(1, surfaceHeight - logicalAttachmentY)
    onFlareTargetHeightChanged: {
        if (panelOpen && !closing && !openMorph.running) flareHeight = flareTargetHeight
    }
    readonly property real flareReach: ScreenGeometry.edgeHugRadius
    readonly property real hoverOverflow: Math.ceil(circleDiameter * 0.12)
    readonly property real controllerX: shellX + shellPadding
    readonly property real controllerY: shellY + shellPadding
    readonly property real dashboardMinWidth: Theme.dashboardWidth
    readonly property real dashboardMinHeight: Theme.dashboardHeight
    readonly property real dashboardMaxWidth: Math.max(dashboardMinWidth, Math.min(modelData.width - 48, Math.round(modelData.width * 0.80)))
    readonly property real dashboardMaxHeight: Math.max(dashboardMinHeight, Math.min(modelData.height - logicalAttachmentY - 36, Math.round(modelData.height * 0.82)))
    readonly property real dashboardVisualWidth: Math.max(dashboardMinWidth, Math.min(dashboardMaxWidth, (dashboardState && dashboardState.customWidth > 0) ? dashboardState.customWidth : dashboardMinWidth))
    readonly property real dashboardVisualHeight: Math.max(dashboardMinHeight, Math.min(dashboardMaxHeight, (dashboardState && dashboardState.customHeight > 0) ? dashboardState.customHeight : dashboardMinHeight))

    // Sidebar interaction geometry:
    readonly property bool sidebarExpanded: UiState.navigationMode === "handoff-sidebar"
    readonly property real sidebarControlDiameter: Math.max(50, Math.round(Theme.fontSize * 3.1))
    readonly property real sidebarBodyPadding: Math.max(10, Theme.pad)
    readonly property bool horizontalSidebar: ChromeLayout.leftBarMode
    readonly property var sidebarRail: NavigationGeometry.rail(horizontalSidebar, circularShellDiameter,
        Math.max(70, sidebarControlDiameter + sidebarBodyPadding * 2), sidebarSurface.preferredBodyHeight,
        modelData.width, ScreenGeometry.availableAttachedHeight(modelData.height))
    readonly property real sidebarBodyWidth: sidebarRail.width
    readonly property real sidebarBodyHeight: sidebarRail.height
    readonly property real railHoverOverflow: 6
    readonly property real sidebarBodyX: sidebarRail.x
    readonly property real sidebarBodyY: sidebarRail.y
    readonly property real sidebarRailThickness: horizontalSidebar ? sidebarBodyHeight : sidebarBodyWidth
    readonly property real sidebarRailLength: horizontalSidebar ? sidebarBodyWidth : sidebarBodyHeight
    readonly property real sidebarRailOrigin: horizontalSidebar ? sidebarBodyX : sidebarBodyY
    readonly property real sidebarFootInset: horizontalSidebar ? ScreenGeometry.topBorderThickness : sideInset
    // Cap sidebar corner and flare reach relative to rail thickness so flareFoot stays tangent inside the rail.
    readonly property real sidebarCornerRadius: Math.min(Theme.largeRadius + 8, Math.round(sidebarRailThickness * 0.40))
    readonly property real sidebarFlareReach: Math.min(flareReach,
        Math.max(0, sidebarRailThickness - sidebarFootInset - sidebarCornerRadius - 4))
    readonly property real sidebarJoinRadius: Math.max(0, Math.min(backingCurveRadius,
        (surfaceEnd - surfaceStart) / 2, flareTargetHeight / 2))
    readonly property real sidebarMaxEarWidth: Math.max(32,
        Math.floor(surfaceEnd - sidebarJoinRadius * 0.65 - sidebarRailThickness))
    readonly property real sidebarEarWidth: Math.max(32,
        Math.min(48, sidebarMaxEarWidth, Math.round(sidebarFlareReach * 1.5)))
    readonly property real sidebarEarRadius: Math.min(sidebarEarWidth + Math.min(Theme.giantRadius * 2, 96),
        Math.max(sidebarEarWidth, sidebarRailLength - sidebarTopFlareY - sidebarCornerRadius))

    // Keep the ear tip inside Navigation's rounded contour as its width grows.
    readonly property real sidebarJoinInset: Math.min(sidebarJoinRadius,
        Math.max(0, sidebarRailThickness + sidebarEarWidth - surfaceEnd + sidebarJoinRadius))
    readonly property real sidebarTopFlareY: Math.max(0, surfaceHeight - sidebarRailOrigin - sidebarJoinRadius
        + Math.sqrt(Math.max(0, sidebarJoinRadius * sidebarJoinRadius - sidebarJoinInset * sidebarJoinInset)))

    // Bridge connects the lower-left radial sector to the sidebar body:
    readonly property var sidebarBridge: NavigationGeometry.bridge(horizontalSidebar, circularShellDiameter, sidebarRail)
    readonly property real bridgeX: sidebarBridge.x
    readonly property real bridgeY: sidebarBridge.y
    readonly property real bridgeWidth: sidebarBridge.width
    readonly property real bridgeHeight: sidebarBridge.height

    // One tool key owns the attached shell; rail selection remains independent.
    property string activeSidebarTool: ""
    property string renderedSidebarTool: ""
    property int sidebarSelectedIndex: 0
    property bool sidebarKeyboardMode: false
    property alias keyboardLease: lifetime.keyboardLease
    readonly property bool sidebarToolOpen: activeSidebarTool.length > 0
    readonly property bool sidebarToolVisible: sidebarToolOpen || (sidebarToolLayer && sidebarToolLayer.activeProgress > 0.001)
    readonly property bool sidebarInteractionVisible: sidebarExpanded || sidebarToolVisible
    readonly property real sidebarToolX: horizontalSidebar ? sidebarBodyX : sidebarBodyWidth + 30
    readonly property real sidebarToolY: Math.max(0, Math.min(horizontalSidebar ? sidebarBodyHeight + 30 : sidebarBodyY + 40,
        modelData.height - sidebarToolPreferredHeight - 12))
    readonly property real sidebarToolPreferredWidth: renderedSidebarTool === "controlCenter" ? 540 : 460
    readonly property real sidebarToolPreferredHeight: renderedSidebarTool === "controlCenter" ? 540 : 360
    readonly property real sidebarToolWidth: Math.max(1, Math.min(sidebarToolPreferredWidth,
        modelData.width - sidebarToolX - 12))
    readonly property real sidebarToolHeight: Math.max(1, Math.min(sidebarToolPreferredHeight,
        modelData.height - sidebarToolY - 12))
    readonly property var liveSafeZones: {
        var margin = Interaction.safeZoneMargin
        var empty = SafeZoneGeometry.rect(0, 0, 0, 0)
        var radial = SafeZoneGeometry.clampRect(SafeZoneGeometry.inflate(
            SafeZoneGeometry.rect(0, 0, circularShellDiameter, circularShellDiameter), margin),
            modelData.width, modelData.height)
        var anchor = SafeZoneGeometry.clampRect(SafeZoneGeometry.inflate(
            SafeZoneGeometry.rect(capturedAnchorRect.x, capturedAnchorRect.y,
                                  capturedAnchorRect.width, capturedAnchorRect.height),
            Interaction.safeZoneAnchorMargin), modelData.width, modelData.height)
        var bridge = sidebarInteractionVisible ? SafeZoneGeometry.clampRect(SafeZoneGeometry.inflate(
            SafeZoneGeometry.rect(bridgeX, bridgeY, bridgeWidth, bridgeHeight), margin / 2),
            modelData.width, modelData.height) : empty
        var railVisual = SafeZoneGeometry.rect(sidebarBodyX, sidebarBodyY,
            sidebarBodyWidth + railHoverOverflow, sidebarBodyHeight + sidebarFlareReach)
        var rail = sidebarInteractionVisible ? SafeZoneGeometry.clampRect(SafeZoneGeometry.inflate(
            railVisual, margin),
            modelData.width, modelData.height) : empty
        var ear = sidebarInteractionVisible ? SafeZoneGeometry.clampRect(SafeZoneGeometry.inflate(
            horizontalSidebar
                ? SafeZoneGeometry.rect(sidebarBodyX + sidebarTopFlareY, sidebarBodyHeight, sidebarEarRadius, sidebarEarWidth)
                : SafeZoneGeometry.rect(sidebarBodyWidth, sidebarBodyY + sidebarTopFlareY, sidebarEarWidth, sidebarEarRadius),
            margin / 2),
            modelData.width, modelData.height) : empty
        var toolVisual = sidebarToolVisible ? SafeZoneGeometry.rect(sidebarToolX, sidebarToolY,
            sidebarToolLayer.interactionWidth, sidebarToolLayer.interactionHeight) : empty
        var tool = sidebarToolVisible ? SafeZoneGeometry.clampRect(
            SafeZoneGeometry.inflate(toolVisual, margin),
            modelData.width, modelData.height) : empty
        var toolBridge = tool.width ? SafeZoneGeometry.clampRect(
            (horizontalSidebar ? SafeZoneGeometry.verticalBridge : SafeZoneGeometry.horizontalBridge)(railVisual, toolVisual, Interaction.safeZoneCorridorWidth),
            modelData.width, modelData.height) : empty
        var dashboard = dashboardVisuallyActive ? SafeZoneGeometry.clampRect(
            SafeZoneGeometry.inflate(SafeZoneGeometry.rect(0,
                ScreenGeometry.bottomAttached && dashboardLoader.item ? dashboardLoader.item.contentOriginY : 0, dashboardVisualWidth,
                ScreenGeometry.bottomAttached && dashboardLoader.item ? dashboardLoader.item.currentBodyHeight : dashboardVisualHeight), margin), modelData.width, modelData.height) : empty
        return [radial, anchor, bridge, rail, ear, toolBridge, tool, dashboard].map(function(rect, index) {
            return index === 1 || index === 7 ? rect : root.mappedRect(rect)
        })
    }
    property var frozenSafeZones: []
    onLiveSafeZonesChanged: if (panelOpen && !closing) frozenSafeZones = liveSafeZones
    readonly property var safeZones: closing && !panelOpen ? frozenSafeZones : liveSafeZones
    function safeZone(index) { return safeZones[index] || SafeZoneGeometry.rect(0, 0, 0, 0) }
    function safeContains(x, y) { return SafeZoneGeometry.containsAny(safeZones, x, y) }

    Base.SafeZoneController {
        id: lifetime
        active: root.panelOpen
        closing: root.closing
        containsPoint: function(x, y) { return root.safeContains(x, y) }
        onCloseRequested: root.requestClose()
    }

    onSidebarExpandedChanged: {
        if (!sidebarExpanded) {
            if (sidebarToolOpen) closeSidebarTool()
            sidebarKeyboardMode = false
        }
    }

    // Return focus to the rail after a tool or radial handoff.
    function focusSidebarRail(fromKeyboard) {
        if (!panelOpen) return
        UiState.claimInteraction("navigation", modelData.name)
        sidebarKeyboardMode = !!fromKeyboard
        keyboardLease = !!fromKeyboard
        if (panelOpen) keyHandler.forceActiveFocus()
        Qt.callLater(function() {
            if (!root) return
            if (root.panelOpen && root.sidebarKeyboardMode === !!fromKeyboard
                    && (!root.sidebarToolOpen || fromKeyboard))
                keyHandler.forceActiveFocus()
        })
    }

    // Give newly loaded content keyboard ownership.
    function focusActiveSidebarTool() {
        if (!panelOpen || !sidebarToolOpen || sidebarKeyboardMode || !UiState.ownsInteraction("navigation", modelData.name)) return
        sidebarToolLayer.forceFocus()
        Qt.callLater(function() {
            if (!root) return
            if (root.panelOpen && root.sidebarToolOpen && !root.sidebarKeyboardMode)
                sidebarToolLayer.forceFocus()
        })
    }

    // Replace content in the existing attached shell.
    function openSidebarTool(key, fromKeyboard) {
        var index = sidebarSurface.tools.findIndex(function(tool) { return tool.key === key })
        if (index < 0) return
        sidebarSelectedIndex = index
        if (!sidebarExpanded) UiState.beginNavigationHandoff("sidebar")
        UiState.claimInteraction("navigation", modelData.name)
        renderedSidebarTool = key
        activeSidebarTool = key
        sidebarKeyboardMode = false
        keyboardLease = !!fromKeyboard
        lifetime.cancelClose()
        focusActiveSidebarTool()
    }

    // Close the attached utility before returning to rail navigation.
    function closeSidebarTool(fromKeyboard) {
        if (!sidebarToolOpen) return
        activeSidebarTool = ""
        focusSidebarRail(fromKeyboard)
    }

    // Launch floating utilities or toggle the attached Sidebar tool.
    function toggleSidebarTool(key, fromKeyboard) {
        if (key === "tempNote" || key === "taskManager") {
            activeSidebarTool = ""
            sidebarKeyboardMode = false
            lifetime.reset()
            if (key === "taskManager") UiState.openTaskManager(modelData.name)
            else UiState.openTempNote(modelData.name)
            return
        }
        if (activeSidebarTool === key) closeSidebarTool(fromKeyboard)
        else openSidebarTool(key, fromKeyboard)
    }

    // Keep the rail cursor within the available utilities.
    function moveSidebarSelection(delta) {
        sidebarSelectedIndex = Math.max(0, Math.min(sidebarSurface.tools.length - 1, sidebarSelectedIndex + delta))
    }

    function returnFromSidebarToNavigation(index) {
        if (sidebarToolOpen) activeSidebarTool = ""
        sidebarKeyboardMode = false
        hoveredIndex = -1
        if (index !== undefined && index >= 0 && index < regions.length)
            selectedIndex = index
        if (sidebarExpanded) UiState.cancelNavigationHandoff()
        keyHandler.forceActiveFocus()
    }

    // Activate the rail cursor without changing hover state.
    function activateSidebarSelection() {
        toggleSidebarTool(sidebarSurface.tools[sidebarSelectedIndex].key, true)
    }

    // Keep dispatch in the parent so closing the tool cannot cancel its command.
    function runControlCenterAction(key) {
        if (key === "settings") {
            if (sidebarToolOpen) closeSidebarTool()
            if (sidebarExpanded) UiState.cancelNavigationHandoff()
            UiState.openSettings(modelData.name)
            return
        }
        if (key === "wallpaper") {
            if (sidebarToolOpen) closeSidebarTool()
            if (sidebarExpanded) UiState.cancelNavigationHandoff()
            UiState.openWallpaperWorkspace(modelData.name)
        }
    }

    function runPowerAction(id) {
        if (id === "logout") {
            if (sidebarToolOpen) closeSidebarTool()
            if (sidebarExpanded) UiState.cancelNavigationHandoff()
            UiState.openActionMenu(modelData.name, "exit")
            return
        }
        if (["suspend", "reboot", "poweroff", "hibernate", "lock"].indexOf(id) < 0) return
        UiState.closeNavigation()
        Qt.callLater(function() { Quickshell.execDetached([Env.binDir + "/power_ctl.sh", id]) })
    }

    function requestClose() {
        if (!panelOpen) return
        dashboardPinned = false
        syncDashboardLeases()
        if (sidebarToolOpen) closeSidebarTool()
        if (sidebarExpanded || dashboardExpanded) UiState.cancelNavigationHandoff()
        UiState.closeNavigation()
    }

    function insideSidebarSector(x, y) {
        var lx = x - controllerX
        var ly = y - mapY(controllerY, circleDiameter)
        var idx = indexAt(lx, ly, true)
        return idx >= 0 && regions[idx].key === "sidebar"
    }

    function evaluatePointer(x, y) {
        if (!panelOpen || closing) return
        lifetime.pointerMoved(x, y)
        if (dashboardExpanded) return

        if (insideSidebarSector(x, y) || (sidebarExpanded &&
                (SafeZoneGeometry.contains(safeZone(2), x, y)
                 || SafeZoneGeometry.contains(safeZone(3), x, y)
                 || SafeZoneGeometry.contains(safeZone(4), x, y)
                 || SafeZoneGeometry.contains(safeZone(5), x, y)
                 || SafeZoneGeometry.contains(safeZone(6), x, y)))) {
            root.selectedIndex = 1
            root.hoveredIndex = 1
            if (UiState.navigationMode !== "handoff-sidebar" && insideSidebarSector(x, y))
                UiState.beginNavigationHandoff("sidebar")
            return
        }

        if (SafeZoneGeometry.contains(safeZone(0), x, y)) {
            // Check if pointer deliberately hovered another sector (Dashboard or Settings)
            var lx = x - root.controllerX
            var ly = y - root.mapY(root.controllerY, root.circleDiameter)
            var idx = root.indexAt(lx, ly, true)
            if (idx >= 0 && root.regions[idx].key !== "sidebar") {
                root.selectedIndex = idx
                root.hoveredIndex = idx
                if (UiState.navigationMode === "handoff-sidebar") {
                    if (sidebarToolOpen) root.closeSidebarTool()
                    UiState.cancelNavigationHandoff()
                }
            }
            return
        }
    }

    // Logo geometry is captured when Navigation opens. Keeping this copy local
    // lets the Flare close back toward the Logo after UiState has already reset.
    property var capturedAnchorRect: ScreenGeometry.barAnchor(modelData.height, Theme.pad, Theme.fontSize * 1.8)

    readonly property real anchorStart: Math.max(0,
                                                   Math.min(modelData.width - 1, capturedAnchorRect.x))
    readonly property real anchorY: Math.max(0,
                                              Math.min(modelData.height - 1, capturedAnchorRect.y))
    readonly property real anchorEnd: Math.max(anchorStart + 1,
                                               Math.min(modelData.width,
                                                        anchorStart + capturedAnchorRect.width))
    // The Logo is clicked while hovered, so capturedAnchorRect.width can be wider
    // than the normal circular button. Opening keeps that exact footprint, but
    // closing must return to the stable circle size (the Logo height), never
    // to the hover-expanded pill width.
    readonly property real returnAnchorSize: Math.max(1, capturedAnchorRect.height)
    readonly property real anchorBodyHeight: leftAttached ? 0 : Math.max(1, Math.min(surfaceHeight, capturedAnchorRect.height))

    property real flareStart: anchorStart
    property real flareEnd: anchorEnd
    property real flareHeight: anchorBodyHeight
    readonly property real morphProgress: {
        var span = Math.max(1, flareTargetHeight - anchorBodyHeight)
        return Math.max(0, Math.min(1, (flareHeight - anchorBodyHeight) / span))
    }
    readonly property real contentProgress: Math.max(0, Math.min(1,
        (morphProgress - 0.12) / 0.88))
    // The Logo proxy grows from the TopBar footprint into the radial hub;
    // sectors reveal after most of that travel has completed.
    readonly property real openLogoMorphProgress: {
        var t = Math.max(0, Math.min(1, contentProgress / 0.82))
        return t * t * (3 - 2 * t)
    }
    readonly property real openNavigationRevealProgress: Math.max(0, Math.min(1,
        (contentProgress - 0.18) / 0.82))
    readonly property real logoMorphProgress: closing
        ? Math.max(0, 1.0 - closeReturnProgress)
        : openLogoMorphProgress
    readonly property real navigationRevealProgress: closing
        ? Math.max(0, 1.0 - closeCollapseProgress)
        : openNavigationRevealProgress
    // The TopBar Logo becomes the Navigation hub and returns to its stable
    // circular footprint on close.
    readonly property real logoTargetSize: hubDiameter
    readonly property real logoTargetX: controllerX + circleRadius - logoTargetSize / 2
    readonly property real logoTargetY: controllerY + circleRadius - logoTargetSize / 2
    readonly property real logoProxyX: anchorStart + (logoTargetX - anchorStart) * logoMorphProgress
    readonly property real logoProxyY: anchorY + (mapY(logoTargetY, logoTargetSize) - anchorY) * logoMorphProgress
    readonly property real logoBaseWidth: (panelOpen && !closing) ? capturedAnchorRect.width : returnAnchorSize
    readonly property real logoBaseHeight: (panelOpen && !closing) ? capturedAnchorRect.height : returnAnchorSize
    readonly property real logoProxyWidth: logoBaseWidth
                                            + (logoTargetSize - logoBaseWidth) * logoMorphProgress
    readonly property real logoProxyHeight: logoBaseHeight
                                             + (logoTargetSize - logoBaseHeight) * logoMorphProgress

    function blendColor(c1, c2, t) {
        var a1 = Qt.color(c1)
        var a2 = Qt.color(c2)
        var clamped = Math.max(0.0, Math.min(1.0, t))
        return Qt.rgba(
            a1.r + (a2.r - a1.r) * clamped,
            a1.g + (a2.g - a1.g) * clamped,
            a1.b + (a2.b - a1.b) * clamped,
            a1.a + (a2.a - a1.a) * clamped
        )
    }
    // Sector angles use canvas coordinates: 0° right, 90° down.
    // Top layout uses three equal 120° sectors, reflected below for Full bar:
    // Rendering, pointer hit tests, labels and keyboard morph targets share one angle table.
    readonly property var regions: NavigationGeometry.regions(ChromeLayout.statusEdge)
    onRegionsChanged: updateMorphTarget()

    function normalizeAngle(deg) {
        var a = deg % 360
        return a < 0 ? a + 360 : a
    }

    function angleInSector(angle, startDeg, endDeg) {
        var a = normalizeAngle(angle)
        var s = normalizeAngle(startDeg)
        var e = normalizeAngle(endDeg)
        if (s <= e) {
            return a >= s && a < e
        } else {
            return a >= s || a < e
        }
    }

    // Tight bounds keep hover expansion centered on the active sector.
    function sectorBounds(startDeg, endDeg) {
        var r = outerSectorRadius
        var cx = circleRadius
        var cy = circleRadius
        var angles = [startDeg, endDeg]
        var cardinals = [0, 90, 180, 270, 360, 450]
        for (var i = 0; i < cardinals.length; ++i) {
            if (cardinals[i] >= startDeg && cardinals[i] <= endDeg)
                angles.push(cardinals[i])
        }

        var minX = cx
        var maxX = cx
        var minY = cy
        var maxY = cy
        for (var j = 0; j < angles.length; ++j) {
            var a = angles[j] * Math.PI / 180
            var px = cx + Math.cos(a) * r
            var py = cy + Math.sin(a) * r
            minX = Math.min(minX, px)
            maxX = Math.max(maxX, px)
            minY = Math.min(minY, py)
            maxY = Math.max(maxY, py)
        }

        var pad = 3
        return {
            x: minX - pad,
            y: minY - pad,
            width: Math.max(1, maxX - minX + pad * 2),
            height: Math.max(1, maxY - minY + pad * 2)
        }
    }

    function indexAt(localX, localY, allowHoverOverflow) {
        var dx = localX - circleRadius
        var dy = localY - circleRadius
        var hitRadius = circleRadius * (allowHoverOverflow ? 1.10 : 1.0)
        if (Math.sqrt(dx * dx + dy * dy) > hitRadius) return -1

        var angle = normalizeAngle(Math.atan2(dy, dx) * 180 / Math.PI)
        for (var i = 0; i < regions.length; ++i) {
            if (angleInSector(angle, regions[i].startDeg, regions[i].endDeg))
                return i
        }
        return -1
    }

    function selectIndex(index, updateHandoff) {
        if (index < 0 || index >= regions.length) return
        if (selectedIndex === index && regions[index].key === "sidebar" && sidebarExpanded) {
            UiState.cancelNavigationHandoff()
            return
        }
        selectedIndex = index
        if (regions[index].key === "sidebar") {
            if (updateHandoff) UiState.beginNavigationHandoff("sidebar")
        } else if (UiState.navigationMode === "handoff-sidebar") {
            UiState.cancelNavigationHandoff()
        }
    }

    function moveSelection(delta) {
        var count = regions.length
        selectIndex((selectedIndex + delta + count) % count, false)
    }

    function activateIndex(index, fromKeyboard) {
        if (index < 0 || index >= regions.length) return
        selectedIndex = index
        if (regions[index].key === "sidebar") {
            if (!sidebarExpanded) UiState.beginNavigationHandoff("sidebar")
            focusSidebarRail(fromKeyboard)
            return
        }
        if (regions[index].key === "dashboard") {
            if (sidebarExpanded) UiState.cancelNavigationHandoff()
            UiState.beginNavigationHandoff("dashboard")
            return
        }
        if (regions[index].key === "settings") {
            if (sidebarExpanded) UiState.cancelNavigationHandoff()
            UiState.openSettings(modelData.name)
            return
        }
        selectIndex(index, true)
    }

    function activateSelected() {
        activateIndex(selectedIndex, true)
    }

    function iconCenterX(index) {
        var angle = regions[index].labelAngle * Math.PI / 180
        return circleRadius + circleRadius * regions[index].labelRadius * Math.cos(angle)
    }

    function iconCenterY(index) {
        var angle = regions[index].labelAngle * Math.PI / 180
        return circleRadius + circleRadius * regions[index].labelRadius * Math.sin(angle)
    }

    function captureAnchor() {
        capturedAnchorRect = ScreenGeometry.localizeRect(UiState.navigationAnchorRect
            || ScreenGeometry.barAnchor(modelData.height, Theme.pad, Theme.fontSize * 1.8),
            {x: 0, y: 0, width: modelData.width, height: modelData.height})
    }

    function seedLogoGeometry() {
        // Left opens from a zero-depth seam with a stable vertical span.
        flareStart = leftAttached ? surfaceStart : anchorStart
        flareEnd = leftAttached ? surfaceEnd : anchorEnd
        flareHeight = Math.min(anchorBodyHeight, flareTargetHeight)
    }

    Connections {
        target: UiState
        function onInteractionReleasing(owner, screenName) {
            if (owner !== "navigation" || screenName !== root.modelData.name) return
            root.sidebarKeyboardMode = false
            lifetime.reset()
            if (UiState.nativeDialogOwner === "navigation") lifetime.acquireExternalLease("nativeDialog")
        }
        function onNativeDialogFinished(owner, screenName) {
            if (owner !== "navigation" || screenName !== root.modelData.name) return
            lifetime.releaseExternalLease("nativeDialog", root.panelOpen && UiState.ownsInteraction(owner, screenName))
            root.syncDashboardLeases()
        }
    }

    Connections {
        target: ChromeLayout
        // Drop an in-flight envelope instead of replaying it at the opposite edge.
        function onStatusEdgeChanged() {
            Qt.callLater(function() {
                if (!root) return
                if (root.panelOpen) return
                openMorph.stop()
                closeMorph.stop()
                dashboardMorphAnim.stop()
                root.closing = false
                root.closingFromDashboard = false
                root.dashboardMorphProgress = 0
                root.flareHeight = 0
                root.closeCollapseProgress = 0
                root.closeReturnProgress = 0
                root.closeFlareProgress = 0
                root.capturedAnchorRect = ScreenGeometry.barAnchor(root.modelData.height, Theme.pad, Theme.fontSize * 1.8)
                root.finishVisual()
            })
        }
    }

    Component.onDestruction: {
        UiState.closeNavigationIfScreen(modelData.name)
        root.finishVisual()
    }

    // Suppress synthetic logo entry only when the proxy still owns that pointer.
    function prepareLogoReturn() {
        if (!leftAttached) return
        var point = safeZoneHover.point.position
        var anchor = capturedAnchorRect
        var inset = Math.max(0, ScreenGeometry.leftModuleTouchSize - anchor.width) / 2
        UiState.navigationLogoReturning(modelData.name, safeZoneHover.hovered
            && point.x >= anchor.x - inset && point.x <= anchor.x + anchor.width + inset
            && point.y >= anchor.y - inset && point.y <= anchor.y + anchor.height + inset)
    }

    // Release the visual owner after publishing its final pointer handoff.
    function finishVisual() {
        if (UiState.navigationVisualScreenName === modelData.name && !panelOpen) prepareLogoReturn()
        UiState.finishNavigationVisual(modelData.name)
    }

    onPanelOpenChanged: {
        syncFullscreenLatch()
        openMorph.stop()
        closeMorph.stop()

        if (panelOpen) {
            sidebarKeyboardMode = false
            closing = false
            closingFromDashboard = false
            closeCollapseProgress = 0.0
            closeReturnProgress = 0.0
            closeFlareProgress = 0.0
            dashboardMorphAnim.stop()
            dashboardMorphProgress = 0.0
            captureAnchor()
            selectedIndex = UiState.navigationMode === "handoff-sidebar" ? 1
                            : UiState.navigationMode === "handoff-settings" ? 2 : 0
            hoveredIndex = -1
            morphAngle = regions[selectedIndex].labelAngle

            if (flareHeight <= anchorBodyHeight + 0.5)
                seedLogoGeometry()
            openMorph.start()
            Qt.callLater(function() {
                if (!root) return
                if (root.panelOpen) keyHandler.forceActiveFocus()
            })
            return
        }

        lifetime.cancelClose()
        dashboardPinned = false
        syncDashboardLeases()
        if (root.sidebarToolOpen) root.closeSidebarTool()

        // Ownership moving to another monitor does not animate the stale output.
        if (UiState.activePanel === "navigation") {
            prepareLogoReturn()
            closing = false
            closingFromDashboard = false
            closeCollapseProgress = 0.0
            closeReturnProgress = 0.0
            closeFlareProgress = 0.0
            dashboardMorphAnim.stop()
            dashboardMorphProgress = 0.0
            seedLogoGeometry()
            return
        }

        var wasInDashboard = root.dashboardVisuallyActive || root.dashboardMorphProgress > 0.05
        if (wasInDashboard) {
            root.dashboardCloseStart = Math.max(0.001, root.dashboardMorphProgress)
            root.closingFromDashboard = true
            root.closing = true
            root.hoveredIndex = -1
            return
        }

        if (flareHeight > anchorBodyHeight + 0.5) {
            closingFromDashboard = false
            closeCollapseProgress = 0.0
            closeReturnProgress = 0.0
            closeFlareProgress = 0.0
            hoveredIndex = -1
            closing = true
            closeMorph.start()
        } else {
            closing = false
            closingFromDashboard = false
            closeCollapseProgress = 0.0
            closeReturnProgress = 0.0
            closeFlareProgress = 0.0
            dashboardMorphAnim.stop()
            dashboardMorphProgress = 0.0
            seedLogoGeometry()
            root.finishVisual()
        }
    }

    ParallelAnimation {
        id: openMorph
        NumberAnimation {
            target: root; property: "flareStart"; to: root.surfaceStart
            duration: HAnimation.navigationOpenDuration; easing.bezierCurve: HAnimation.navigationOpenCurve
        }
        NumberAnimation {
            target: root; property: "flareEnd"; to: root.surfaceEnd
            duration: HAnimation.navigationOpenDuration; easing.bezierCurve: HAnimation.navigationOpenCurve
        }
        NumberAnimation {
            target: root; property: "flareHeight"; to: root.flareTargetHeight
            duration: HAnimation.navigationOpenDuration; easing.bezierCurve: HAnimation.navigationOpenCurve
        }
    }

    SequentialAnimation {
        id: closeMorph

        // Fold the navigation slices and outer ring into the hub first while keeping flare geometry stable.
        NumberAnimation {
            target: root
            property: "closeCollapseProgress"
            from: 0.0
            to: 1.0
            duration: HAnimation.navigationCollapseDuration
            easing.bezierCurve: HAnimation.navigationCloseCurve
        }

        // Once only the Logo hub remains, return it to the TopBar while the
        // flare retracts into the RoundedScreen seam without horizontal deformation.
        ParallelAnimation {
            NumberAnimation {
                target: root
                property: "closeReturnProgress"
                from: 0.0
                to: 1.0
                duration: HAnimation.navigationCloseDuration
                easing.bezierCurve: HAnimation.navigationCloseCurve
            }
            NumberAnimation {
                target: root
                property: "closeFlareProgress"
                from: 0.0
                to: 1.0
                duration: HAnimation.navigationCloseDuration
                easing.bezierCurve: HAnimation.navigationCloseCurve
            }
            NumberAnimation {
                target: root
                property: "flareHeight"
                to: 0.0
                duration: HAnimation.navigationCloseDuration
                easing.bezierCurve: HAnimation.navigationCloseCurve
            }
        }

        onFinished: {
            root.finishVisual()
            Qt.callLater(function() {
                if (!root) return
                root.closing = false
                root.closeCollapseProgress = 0.0
                root.closeReturnProgress = 0.0
                root.closeFlareProgress = 0.0
                if (typeof dashboardMorphAnim !== "undefined" && dashboardMorphAnim) {
                    dashboardMorphAnim.stop()
                }
                root.dashboardMorphProgress = 0.0
                root.seedLogoGeometry()
            })
        }
    }

    PanelWindow {
        id: navigationVisualLayer
        screen: root.modelData
        anchors { top: true; left: true; right: true; bottom: true }
        WlrLayershell.layer: UiState.nativeDialogOwner === "navigation" || UiState.nativeDialogOwner === "avatarPicker" ? WlrLayer.Bottom : WlrLayer.Top
        WlrLayershell.namespace: "hakuspace-navigation-flare"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore
        exclusiveZone: 0
        color: "transparent"
        // Keep Top mapped so opening the panel does not raise it over fullscreen.
        visible: true
        mask: Region {}

        Flare.FlareSurface {
            id: navigationFlare
            objectName: "navigation-main-flare"
            attach: root.leftAttached ? Flare.FlareHost.Left : ScreenGeometry.bottomAttached ? Flare.FlareHost.Bottom : Flare.FlareHost.Top
            x: root.leftAttached ? root.leftSeam : 0
            // Align the top-right attachment to RoundedScreen content.
            y: root.leftAttached ? 0 : root.attachmentY
            width: root.leftAttached ? root.modelData.height : navigationVisualLayer.width
            height: root.flareTargetHeight + root.flareReach
            start: root.flareStart
            end: root.flareEnd
            currentHeight: root.flareHeight
            bounds: root.leftAttached ? ({start: ScreenGeometry.topBorderThickness,
                end: root.modelData.height - ScreenGeometry.bottomReservation(root.modelData.name)}) : root.horizontalBounds
            // Transpose only the backing silhouette; controller, text and input stay upright.
            transform: Matrix4x4 {
                matrix: root.leftAttached ? Qt.matrix4x4(0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1)
                    : Qt.matrix4x4(1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1)
            }
            // Match the shared RoundedScreen corner language.
            r: Math.max(Theme.largeRadius + 8, ScreenGeometry.roundedRadius + 8)
            rf: root.flareReach
            bottomRadius: root.closing
                          ? root.backingCurveRadius * (1.0 - root.closeFlareProgress)
                          : root.backingCurveRadius
            surfaceColor: Theme.surface
            opacity: root.closingFromDashboard ? 0.0 : (root.closing
                     ? Math.max(0.0, 1.0 - Math.max(0.0, root.closeFlareProgress - 0.72) / 0.28)
                     : Math.max(0.0, 1.0 - root.dashboardMorphProgress / 0.35))
            visible: !root.hasFullscreen && (root.panelOpen || root.closing) && opacity > 0.001
        }
        Sidebar.SidebarFlareSurface {
            x: root.sidebarBodyX
            y: root.horizontalSidebar ? root.sidebarBodyY : root.mapY(root.sidebarBodyY, 0)
            transform: Scale { yScale: (!root.horizontalSidebar && ScreenGeometry.bottomAttached) ? -1 : 1 }
            visible: !root.hasFullscreen && sidebarSurface.visible && (root.panelOpen || root.closing)
            horizontal: root.horizontalSidebar
            bodyWidth: sidebarSurface.bodyWidth
            bodyHeight: sidebarSurface.bodyHeight
            currentHeight: sidebarSurface.currentHeight
            morphProgress: sidebarSurface.morphProgress
            rf: sidebarSurface.rf
            sideInset: root.leftAttached ? ScreenGeometry.topBorderThickness : sidebarSurface.sideInset
            topFlareY: sidebarSurface.topFlareY
            earWidth: sidebarSurface.earWidth
            earRadius: sidebarSurface.earRadius
            cornerRadius: sidebarSurface.cornerRadius
            surfaceColor: sidebarSurface.surfaceColor
        }
        Dashboard.DashboardFlareSurface {
            id: dashboardFlare
            readonly property var surface: dashboardLoader.item
            y: surface && surface.bottomAttached ? surface.attachmentSeam : 0
            visible: !root.hasFullscreen && !!surface && surface.visible && opacity > 0.001
            opacity: surface ? surface.opacity : 0.0
            leftAttached: surface ? surface.leftAttached : root.leftAttached
            leftSeam: surface ? surface.leftSeam : root.leftSeam
            screenName: root.modelData.name
            bottomAttached: surface ? surface.bottomAttached : ScreenGeometry.bottomAttached
            bodyWidth: surface ? surface.currentEnvelopeWidth : 0
            bodyHeight: surface ? surface.currentEnvelopeHeight : 0
            sideInset: surface ? surface.sideInset : root.sideInset
            attachmentY: surface ? surface.attachmentY : root.logicalAttachmentY
            bottomFlareReach: surface ? surface.bottomFlareReach : Theme.hugRadius
            flareRadius: surface ? surface.flareRadius : Theme.giantRadius
            screenWidth: navigationVisualLayer.width
            screenHeight: navigationVisualLayer.height
            surfaceColor: Theme.surface
            cornerRadius: surface ? surface.cornerRadius + 8 : Theme.largeRadius + 8
            morphProgress: surface ? surface.morphProgress : 0.0
        }
    }

    PanelWindow {
        id: navigationLayer
        screen: root.modelData
        anchors { top: true; left: true; right: true; bottom: true }
        WlrLayershell.layer: UiState.nativeDialogOwner === "navigation" || UiState.nativeDialogOwner === "avatarPicker" ? WlrLayer.Bottom : ShellTransitionState.chromeOverlayLayer
        WlrLayershell.namespace: "hakuspace-navigation"
        WlrLayershell.keyboardFocus: !root.panelOpen || !UiState.ownsInteraction("navigation", root.modelData.name) ? WlrKeyboardFocus.None
            : root.keyboardLease ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand
        exclusionMode: ExclusionMode.Ignore
        exclusiveZone: 0
        color: "transparent"
        visible: root.panelOpen || root.closing
        mask: Region {
            Region {
                x: root.safeZone(0).x; y: root.safeZone(0).y
                width: root.panelOpen || root.closing ? root.safeZone(0).width : 0
                height: root.panelOpen || root.closing ? root.safeZone(0).height : 0
            }
            Region {
                x: root.safeZone(1).x; y: root.safeZone(1).y
                width: root.panelOpen || root.closing ? root.safeZone(1).width : 0
                height: root.panelOpen || root.closing ? root.safeZone(1).height : 0
            }
            Region {
                x: root.safeZone(2).x; y: root.safeZone(2).y
                width: root.panelOpen || root.closing ? root.safeZone(2).width : 0
                height: root.panelOpen || root.closing ? root.safeZone(2).height : 0
            }
            Region {
                x: root.safeZone(3).x; y: root.safeZone(3).y
                width: root.panelOpen || root.closing ? root.safeZone(3).width : 0
                height: root.panelOpen || root.closing ? root.safeZone(3).height : 0
            }
            Region {
                x: root.safeZone(4).x; y: root.safeZone(4).y
                width: root.panelOpen || root.closing ? root.safeZone(4).width : 0
                height: root.panelOpen || root.closing ? root.safeZone(4).height : 0
            }
            Region {
                x: root.safeZone(5).x; y: root.safeZone(5).y
                width: root.panelOpen || root.closing ? root.safeZone(5).width : 0
                height: root.panelOpen || root.closing ? root.safeZone(5).height : 0
            }
            Region {
                x: root.safeZone(6).x; y: root.safeZone(6).y
                width: root.panelOpen || root.closing ? root.safeZone(6).width : 0
                height: root.panelOpen || root.closing ? root.safeZone(6).height : 0
            }
            Region {
                x: root.safeZone(7).x; y: root.safeZone(7).y
                width: root.panelOpen || root.closing ? root.safeZone(7).width : 0
                height: root.panelOpen || root.closing ? root.safeZone(7).height : 0
            }
            Region {
                x: 0; y: 0
                width: root.dashboardResizing ? navigationLayer.width : 0
                height: root.dashboardResizing ? navigationLayer.height : 0
            }
        }

        HoverHandler {
            id: safeZoneHover
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onHoveredChanged: {
                if (!hovered) lifetime.pointerExited()
                else {
                    lifetime.pointerEntered(point.position.x, point.position.y)
                    if (root.panelOpen && !root.dashboardInputActive) keyHandler.forceActiveFocus()
                }
            }
            onPointChanged: {
                if (!root.panelOpen || root.closing) return
                root.evaluatePointer(point.position.x, point.position.y)
            }
        }

        Base.SafeZoneDebugOverlay {
            anchors.fill: parent
            screenWidth: root.modelData.width
            screenHeight: root.modelData.height
            anchorRect: root.capturedAnchorRect
            localizedAnchorRect: root.capturedAnchorRect
            flareStart: root.flareStart
            flareEnd: root.flareEnd
            z: 999
            closePending: lifetime.closePending
            zones: root.safeZones.map(function(zone, index) {
                return { rect: zone, kind: index === 1 ? "anchor"
                    : index === 2 || index === 5 ? "corridor"
                    : index === 6 && sidebarToolLayer.activeProgress > 0.001
                        && sidebarToolLayer.activeProgress < 0.999 ? "animation" : "surface" }
            })
        }

        // Invisible interaction bridge connecting Sidebar sector to Sidebar body.
        MouseArea {
            id: bridgeHit
            x: root.bridgeX
            y: root.mapY(root.bridgeY, root.bridgeHeight)
            width: root.bridgeWidth
            height: root.bridgeHeight
            enabled: root.panelOpen && root.sidebarExpanded && !root.dashboardVisuallyActive
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton
            z: 24
            onEntered: {
                root.hoveredIndex = 1
                root.selectedIndex = 1
            }
            onPositionChanged: mouse => {
                root.hoveredIndex = 1
                root.selectedIndex = 1
                root.evaluatePointer(x + mouse.x, y + mouse.y)
            }
        }

        // Sidebar visual surface: attached flush to left edge with flare curve,
        // morph opening/closing animation, and circular option controls.
        Sidebar.SidebarSurface {
            id: sidebarSurface
            horizontal: root.horizontalSidebar
            bottomAttached: ScreenGeometry.bottomAttached
            hasFullscreen: root.hasFullscreen
            x: root.sidebarBodyX
            y: root.mapY(root.sidebarBodyY, root.sidebarBodyHeight)
            width: root.sidebarBodyWidth + (root.horizontalSidebar ? root.sidebarFlareReach : root.sidebarEarWidth + 4)
            height: root.sidebarBodyHeight + (root.horizontalSidebar ? root.sidebarEarWidth + 4 : root.sidebarFlareReach)
            bodyWidth: root.sidebarBodyWidth
            bodyHeight: root.sidebarBodyHeight
            controlDiameter: root.sidebarControlDiameter
            tooltipHost: sidebarTooltipLayer
            expanded: root.panelOpen && root.sidebarExpanded && !root.closing && !root.dashboardVisuallyActive
            activeToolKey: root.activeSidebarTool
            selectedToolIndex: root.sidebarSelectedIndex
            keyboardSelected: root.sidebarKeyboardMode
            rf: root.sidebarFlareReach
            sideInset: root.sideInset
            topFlareY: root.sidebarTopFlareY
            earWidth: root.sidebarEarWidth
            earRadius: root.sidebarEarRadius
            cornerRadius: root.sidebarCornerRadius
            surfaceColor: Theme.surface
            z: 5
            onToolRequested: key => {
                root.keyboardLease = false
                root.toggleSidebarTool(key, false)
            }
            onPointerMoved: (px, py) => {
                root.hoveredIndex = 1
                root.selectedIndex = 1
                root.evaluatePointer(sidebarSurface.x + px, sidebarSurface.y + py)
            }
        }

        // One attached shell hosts the active utility.
        Sidebar.SidebarToolLayer {
            id: sidebarToolLayer
            x: root.sidebarToolX
            y: root.mapY(root.sidebarToolY, sidebarToolLayer.height)
            targetWidth: root.sidebarToolWidth
            targetHeight: root.sidebarToolHeight
            title: root.renderedSidebarTool === "controlCenter" ? "Control Center"
                : root.renderedSidebarTool === "clipboard" ? "Clipboard" : ""
            showHeader: root.renderedSidebarTool === "clipboard"
            icon: root.renderedSidebarTool === "controlCenter" ? "󰀻"
                : root.renderedSidebarTool === "clipboard" ? "󰅌" : ""
            toolContent: root.renderedSidebarTool === "controlCenter" ? controlCenterContent
                : root.renderedSidebarTool === "clipboard" ? clipboardContent : null
            focusContent: !root.sidebarKeyboardMode && UiState.ownsInteraction("navigation", root.modelData.name)
            open: root.panelOpen && root.sidebarExpanded && root.sidebarToolOpen && !root.closing && !root.dashboardVisuallyActive
            z: 28
            onCloseRequested: {
                root.keyboardLease = false
                root.closeSidebarTool()
            }
            onClosed: {
                if (!root.sidebarToolOpen) root.renderedSidebarTool = ""
                if (root.panelOpen && root.sidebarExpanded && !root.sidebarToolOpen)
                    root.focusSidebarRail(root.sidebarKeyboardMode)
            }
            onPointerMoved: (px, py) => {
                root.hoveredIndex = 1
                root.selectedIndex = 1
                root.evaluatePointer(sidebarToolLayer.x + px, sidebarToolLayer.y + py)
            }
        }

        Item {
            id: sidebarTooltipLayer
            anchors.fill: parent
            z: 100
        }

        Component {
            id: controlCenterContent
            Sidebar.SidebarControlCenter {
                horizontal: root.horizontalSidebar
                keyboardCursor: root.keyboardLease
                onRailFocusRequested: root.closeSidebarTool(true)
                onCloseRequested: keyboard => root.requestClose()
                onActionRequested: key => root.runControlCenterAction(key)
                onPowerActionRequested: id => root.runPowerAction(id)
            }
        }
        Component {
            id: clipboardContent
            Sidebar.SidebarClipboard {
                horizontal: root.horizontalSidebar
                onRailFocusRequested: root.closeSidebarTool(true)
                onOpenFullRequested: {
                    UiState.closeNavigation()
                    UiState.openActionMenu(root.modelData.name, "clipboard")
                }
                onCloseRequested: keyboard => root.closeSidebarTool(keyboard)
            }
        }
        // Dashboard visual surface: fluid silhouette with avatar, profile rail,
        // and card layout inside the navigation overlay.
        Loader {
            id: dashboardLoader
            active: root.dashboardExpanded || root.dashboardMorphProgress > 0 || dashboardMorphAnim.running
            z: 25
            sourceComponent: Dashboard.DashboardSurface {
                id: dashboardSurface
                viewState: root.dashboardState
                screenWidth: navigationLayer.width
                screenHeight: navigationLayer.height
                targetWidth: root.dashboardVisualWidth
                targetHeight: root.dashboardVisualHeight
                controllerX: root.controllerX
                controllerY: root.controllerY
                circleRadius: root.circleRadius
                circleDiameter: root.circleDiameter
                sideInset: root.sideInset
                leftAttached: root.leftAttached
                leftSeam: root.leftSeam
                screenName: root.modelData.name
                attachmentY: root.logicalAttachmentY
                bottomAttached: ScreenGeometry.bottomAttached
                attachmentSeam: root.attachmentY
                expanded: root.panelOpen && root.dashboardExpanded && !root.closing
                morphProgress: root.dashboardMorphProgress
                hasFullscreen: root.hasFullscreen
                pinned: root.dashboardPinned
                // A full Dashboard -> closed transition reuses the Dashboard ->
                // Navigation morph path, whose zero-progress geometry is the
                // Navigation start envelope rather than 0x0. Fade only the tail
                // of the full-close path so that envelope never appears as a
                // detached black afterimage. Dashboard -> Navigation is unchanged.
                opacity: root.closingFromDashboard
                         ? Math.max(0.0, Math.min(1.0, root.dashboardMorphProgress / 0.20))
                         : 1.0
                z: 25
                onRequestReturnToNavigation: {
                    UiState.cancelNavigationHandoff()
                }
                onFocusRequested: {
                    if (root.panelOpen) {
                        keyHandler.forceActiveFocus()
                    }
                }
                onPinToggled: {
                    root.dashboardPinned = !root.dashboardPinned
                }
                onResizeRequested: (newWidth, newHeight) => {
                    if (!root.dashboardState) return
                    root.dashboardState.customWidth = Math.max(root.dashboardMinWidth, Math.min(root.dashboardMaxWidth, Math.round(newWidth)))
                    root.dashboardState.customHeight = Math.max(root.dashboardMinHeight, Math.min(root.dashboardMaxHeight, Math.round(newHeight)))
                }
                onResizeResetRequested: {
                    if (!root.dashboardState) return
                    root.dashboardState.customWidth = 0
                    root.dashboardState.customHeight = 0
                }
            }
        }

        // Surrogate screen-flush backing for radial Navigation over fullscreen
        // where Top-layer FlareSurface is occluded.
        Rectangle {
            id: navigationOverlayBacking
            objectName: "navigation-overlay-backing"
            readonly property real revealFactor: root.closing
                ? Math.max(0.0, 1.0 - root.closeFlareProgress)
                : root.logoMorphProgress
            readonly property real targetW: root.leftAttached ? root.surfaceHeight : root.surfaceEnd
            readonly property real targetH: root.leftAttached ? root.surfaceEnd : root.surfaceHeight
            x: 0
            y: (!root.leftAttached && ScreenGeometry.bottomAttached) ? navigationLayer.height - height : 0
            width: targetW * revealFactor
            height: targetH * revealFactor
            color: Theme.surface
            readonly property real curveRadius: Math.min(width, height, root.circularShellDiameter / 2 + root.flareExtraBottom)
            topLeftRadius: 0
            topRightRadius: (!root.leftAttached && ScreenGeometry.bottomAttached) ? curveRadius : 0
            bottomLeftRadius: 0
            bottomRightRadius: (!root.leftAttached && ScreenGeometry.bottomAttached) ? 0 : curveRadius
            opacity: navigationFlare.opacity
            visible: root.hasFullscreen && (root.panelOpen || root.closing) && width > 0.01 && height > 0.01 && opacity > 0.001
            z: 3
        }

        // One background follows the Logo morph into the circular controller.
        Rectangle {
            id: circularShell
            x: root.anchorStart + (root.shellX - root.anchorStart) * root.logoMorphProgress
            y: root.anchorY + (root.mapY(root.shellY, root.circularShellDiameter) - root.anchorY) * root.logoMorphProgress
            width: root.logoBaseWidth
                   + (root.circularShellDiameter - root.logoBaseWidth) * root.logoMorphProgress
            height: root.logoBaseHeight
                    + (root.circularShellDiameter - root.logoBaseHeight) * root.logoMorphProgress
            radius: Math.min(width, height) / 2
            color: root.blendColor(root.logoBaseColor, Theme.surface, root.logoMorphProgress)
            opacity: root.closingFromDashboard ? 0.0
                     : Math.max(0.0, 1.0 - root.dashboardMorphProgress / 0.35)
            visible: (root.panelOpen || root.closing) && opacity > 0.001
            z: 10
        }

        // Visual surrogate for the TopBar Logo while the radial surface owns it.
        Rectangle {
            id: logoMorphProxy
            x: root.logoProxyX
            y: root.logoProxyY
            width: root.logoProxyWidth
            height: root.logoProxyHeight
            radius: Math.min(width, height) / 2
            color: root.blendColor(root.logoBaseColor, Theme.surface, root.logoMorphProgress)
            border.width: root.logoMorphProgress > 0.05 ? 2 : 0
            readonly property color baseBorderColor: Theme.surfaceHighlight(1.55)
            border.color: Qt.rgba(baseBorderColor.r, baseBorderColor.g, baseBorderColor.b,
                                  baseBorderColor.a * Math.max(0.0, Math.min(1.0, (root.logoMorphProgress - 0.1) / 0.9)))
            z: 120
            opacity: root.closingFromDashboard ? 0.0 : Math.max(0.0, 1.0 - root.dashboardMorphProgress / 0.30)
            visible: (root.panelOpen || root.closing) && opacity > 0.001

            Text {
                anchors.centerIn: parent
                text: "󰮯"
                color: root.blendColor(Theme.onAccentColor, root.logoBaseColor, root.logoMorphProgress)
                font.family: Theme.fontFamily
                font.weight: Font.Bold
                font.pixelSize: Math.max(Theme.fontSize,
                                         Theme.fontSize + root.logoMorphProgress * Theme.fontSize * 0.20)
            }

            MouseArea {
                anchors.fill: parent
                enabled: root.panelOpen && root.navigationRevealProgress > 0.82 && root.dashboardMorphProgress <= 0.01
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: {
                    if (root.sidebarExpanded) UiState.cancelNavigationHandoff()
                    UiState.closeNavigation()
                }
            }
        }

        // Intercept Esc at the window level so focused text editors release focus first before closing.
        Shortcut {
            sequence: StandardKey.Cancel
            context: Qt.WindowShortcut
            enabled: root.panelOpen && root.dashboardExpanded
                && !(dashboardLoader.item && dashboardLoader.item.inputComposing)
            onActivated: {
                if (root.dashboardInputActive) keyHandler.forceActiveFocus()
                else root.requestClose()
            }
        }

        Item {
            id: keyHandler
            anchors.fill: parent
            focus: root.panelOpen

            Keys.onLeftPressed: event => {
                if (root.dashboardVisuallyActive || (root.sidebarToolOpen && !root.sidebarKeyboardMode)) return
                root.keyboardLease = true
                if (root.sidebarKeyboardMode) {
                    if (root.horizontalSidebar) {
                        if (root.sidebarSelectedIndex === 0) root.returnFromSidebarToNavigation(0)
                        else root.moveSidebarSelection(-1)
                    }
                    else if (root.sidebarToolOpen) root.closeSidebarTool(true)
                    else root.requestClose()
                }
                else root.moveSelection(-1)
                event.accepted = true
            }
            Keys.onUpPressed: event => {
                if (root.dashboardVisuallyActive || (root.sidebarToolOpen && !root.sidebarKeyboardMode)) return
                root.keyboardLease = true
                if (root.sidebarKeyboardMode) {
                    if (root.horizontalSidebar) {
                        if (root.sidebarToolOpen) root.closeSidebarTool(true)
                        else root.requestClose()
                    }
                    else if (ScreenGeometry.bottomAttached) root.moveSidebarSelection(1)
                    else if (root.sidebarSelectedIndex === 0) root.returnFromSidebarToNavigation(0)
                    else root.moveSidebarSelection(-1)
                }
                else root.moveSelection(ScreenGeometry.bottomAttached ? 1 : -1)
                event.accepted = true
            }
            Keys.onRightPressed: event => {
                if (root.dashboardVisuallyActive || (root.sidebarToolOpen && !root.sidebarKeyboardMode)) return
                root.keyboardLease = true
                if (root.sidebarKeyboardMode) {
                    if (root.horizontalSidebar) root.moveSidebarSelection(1)
                    else root.activateSidebarSelection()
                }
                else root.moveSelection(1)
                event.accepted = true
            }
            Keys.onDownPressed: event => {
                if (root.dashboardVisuallyActive || (root.sidebarToolOpen && !root.sidebarKeyboardMode)) return
                root.keyboardLease = true
                if (root.sidebarKeyboardMode) {
                    if (root.horizontalSidebar) root.activateSidebarSelection()
                    else if (ScreenGeometry.bottomAttached) {
                        if (root.sidebarSelectedIndex === 0) root.returnFromSidebarToNavigation(0)
                        else root.moveSidebarSelection(-1)
                    }
                    else root.moveSidebarSelection(1)
                }
                else root.moveSelection(ScreenGeometry.bottomAttached ? -1 : 1)
                event.accepted = true
            }
            Keys.onPressed: event => {
                if (!root.sidebarKeyboardMode) return
                if (event.key === Qt.Key_Home) root.sidebarSelectedIndex = 0
                else if (event.key === Qt.Key_End) root.sidebarSelectedIndex = sidebarSurface.tools.length - 1
                else return
                root.keyboardLease = true
                event.accepted = true
            }
            Keys.onReturnPressed: event => {
                if (root.dashboardVisuallyActive || (root.sidebarToolOpen && !root.sidebarKeyboardMode)) return
                root.keyboardLease = true
                if (root.sidebarKeyboardMode) root.activateSidebarSelection()
                else root.activateSelected()
                event.accepted = true
            }
            Keys.onEnterPressed: event => {
                if (root.dashboardVisuallyActive || (root.sidebarToolOpen && !root.sidebarKeyboardMode)) return
                root.keyboardLease = true
                if (root.sidebarKeyboardMode) root.activateSidebarSelection()
                else root.activateSelected()
                event.accepted = true
            }
            Keys.onSpacePressed: event => {
                if (root.sidebarKeyboardMode) {
                    root.activateSidebarSelection()
                    event.accepted = true
                }
            }
            Keys.onEscapePressed: event => {
                if (root.dashboardExpanded && root.dashboardInputActive) keyHandler.forceActiveFocus()
                else if (root.sidebarToolOpen && root.activeSidebarTool !== "controlCenter") root.closeSidebarTool(true)
                else root.requestClose()
                event.accepted = true
            }
        }
        Item {
            id: controller
            x: root.controllerX
            y: root.mapY(root.controllerY, root.circleDiameter)
            width: root.circleDiameter
            height: root.circleDiameter
            readonly property real radialFadeProgress: Math.max(0.0, 1.0 - root.dashboardMorphProgress / 0.30)
            opacity: root.closingFromDashboard ? 0.0 : (root.navigationRevealProgress * radialFadeProgress)
            scale: (0.72 + root.navigationRevealProgress * 0.28) * (0.90 + 0.10 * radialFadeProgress)
            transformOrigin: Item.Center
            visible: opacity > 0.001
            z: 30

                // Static dark ring beneath the three independently animated slices.
                Rectangle {
                    anchors.fill: parent
                    radius: width / 2
                    color: Theme.surface
                }

                Rectangle {
                    anchors.centerIn: parent
                    width: parent.width - 4
                    height: width
                    radius: width / 2
                    color: "transparent"
                    border.width: 2
                    border.color: Theme.surfaceHighlight(1.75)
                }

                Repeater {
                    id: sectorRepeater
                    model: root.regions

                    delegate: Item {
                        id: sector
                        required property int index
                        required property var modelData
                        readonly property bool hovered: root.hoveredIndex === index
                        readonly property bool selected: root.selectedIndex === index
                        readonly property var sectorBox: root.sectorBounds(modelData.startDeg, modelData.endDeg)
                        readonly property color fillColor: root.idleColor

                        x: sectorBox.x
                        y: sectorBox.y
                        width: sectorBox.width
                        height: sectorBox.height
                        scale: root.closing
                               ? Math.max(0.18, root.navigationRevealProgress)
                               : 1.0
                        transformOrigin: Item.Center
                        z: 10

                        Behavior on scale {
                            NumberAnimation {
                                duration: HAnimation.buttonHoverDuration
                                easing.bezierCurve: HAnimation.buttonHoverCurve
                            }
                        }

                        Canvas {
                            id: sectorCanvas
                            anchors.fill: parent
                            property color currentFill: sector.fillColor
                            property color separatorColor: Theme.surface

                            onCurrentFillChanged: requestPaint()
                            onSeparatorColorChanged: requestPaint()
                            onWidthChanged: requestPaint()
                            onHeightChanged: requestPaint()

                            function rad(deg) { return deg * Math.PI / 180 }

                            onPaint: {
                                var ctx = getContext("2d")
                                ctx.clearRect(0, 0, width, height)
                                var cx = root.circleRadius - sector.sectorBox.x
                                var cy = root.circleRadius - sector.sectorBox.y
                                var outerR = root.outerSectorRadius
                                var innerR = root.innerSectorRadius
                                var start = rad(sector.modelData.startDeg)
                                var end = rad(sector.modelData.endDeg)

                                ctx.beginPath()
                                ctx.arc(cx, cy, outerR, start, end, false)
                                ctx.arc(cx, cy, innerR, end, start, true)
                                ctx.closePath()
                                ctx.fillStyle = currentFill
                                ctx.fill()

                                // Dark separators keep the three sectors visually
                                // segmented while rounded joins soften the wedge ends.
                                ctx.strokeStyle = separatorColor
                                ctx.lineWidth = 4
                                ctx.lineJoin = "round"
                                ctx.lineCap = "round"
                                ctx.stroke()
                            }
                        }
                    }
                }

                Canvas {
                    id: activeWedgeCanvas
                    anchors.fill: parent
                    z: 35
                    visible: root.panelOpen && opacity > 0.001

                    property real morphAngle: root.morphAngle
                    property color activeColor: root.hoveredIndex >= 0 ? Qt.lighter(Theme.accent, 1.15) : Theme.accent
                    property color separatorColor: Theme.surface

                    onMorphAngleChanged: requestPaint()
                    onActiveColorChanged: requestPaint()
                    onSeparatorColorChanged: requestPaint()
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()

                    scale: root.closing
                           ? Math.max(0.18, root.navigationRevealProgress)
                           : (root.hoveredIndex >= 0 ? 1.03 : 1.0)
                    transformOrigin: Item.Center

                    Behavior on scale {
                        NumberAnimation {
                            duration: HAnimation.buttonHoverDuration
                            easing.bezierCurve: HAnimation.buttonHoverCurve
                        }
                    }
                    Behavior on activeColor {
                        ColorAnimation {
                            duration: HAnimation.buttonHoverDuration
                        }
                    }

                    function rad(deg) { return deg * Math.PI / 180 }

                    onPaint: {
                        var ctx = getContext("2d")
                        ctx.clearRect(0, 0, width, height)
                        if (!root.panelOpen && !root.closing) return

                        var cx = width / 2
                        var cy = height / 2
                        var outerR = root.outerSectorRadius
                        var innerR = root.innerSectorRadius
                        var start = rad(morphAngle - 60.0)
                        var end = rad(morphAngle + 60.0)

                        ctx.beginPath()
                        ctx.arc(cx, cy, outerR, start, end, false)
                        ctx.arc(cx, cy, innerR, end, start, true)
                        ctx.closePath()
                        ctx.fillStyle = activeColor
                        ctx.fill()

                        ctx.strokeStyle = separatorColor
                        ctx.lineWidth = 4
                        ctx.lineJoin = "round"
                        ctx.lineCap = "round"
                        ctx.stroke()
                    }
                }

                Repeater {
                    model: root.regions

                    delegate: Text {
                        required property int index
                        required property var modelData
                        readonly property bool hovered: root.hoveredIndex === index
                        readonly property bool active: root.activeTargetIndex === index
                        readonly property real baseSize: Math.max(19, Theme.fontSize * 1.35)
                        readonly property real hoverShift: hovered ? root.circleRadius * 0.035 : 0
                        readonly property real angleRad: modelData.labelAngle * Math.PI / 180
                        readonly property real iconOffsetX: Number.isFinite(modelData.offsetX) ? modelData.offsetX : 0
                        readonly property real iconOffsetY: Number.isFinite(modelData.offsetY) ? modelData.offsetY : 0

                        width: Math.max(40, Theme.fontSize * 3.0)
                        height: width
                        x: root.iconCenterX(index) + Math.cos(angleRad) * hoverShift - width / 2 + iconOffsetX
                        y: root.iconCenterY(index) + Math.sin(angleRad) * hoverShift - height / 2 + iconOffsetY
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: modelData.icon
                        color: active ? Theme.onAccentColor : Theme.fg
                        scale: active ? 1.08 : 1.0
                        font.family: Theme.fontFamily
                        font.pixelSize: baseSize * (hovered ? root.hoverTextScale : 1.0)
                        font.weight: active ? Font.DemiBold : Font.Medium
                        z: 60

                        Behavior on x { NumberAnimation { duration: HAnimation.buttonHoverDuration; easing.bezierCurve: HAnimation.buttonHoverCurve } }
                        Behavior on y { NumberAnimation { duration: HAnimation.buttonHoverDuration; easing.bezierCurve: HAnimation.buttonHoverCurve } }
                        Behavior on color { ColorAnimation { duration: HAnimation.buttonSelectDuration } }
                        Behavior on scale { NumberAnimation { duration: HAnimation.buttonSelectDuration; easing.bezierCurve: HAnimation.buttonSelectCurve } }
                        Behavior on font.pixelSize {
                            NumberAnimation { duration: HAnimation.buttonHoverDuration; easing.bezierCurve: HAnimation.buttonHoverCurve }
                        }
                    }
                }

                MouseArea {
                    id: radialHit
                    // Include sector overflow so expanded hover stays stable.
                    x: -root.shellPadding
                    y: -root.shellPadding
                    width: parent.width + root.shellPadding * 2
                    height: parent.height + root.shellPadding * 2
                    hoverEnabled: true
                    enabled: root.panelOpen && root.navigationRevealProgress > 0.82 && root.dashboardMorphProgress <= 0.01
                    acceptedButtons: Qt.LeftButton
                    cursorShape: root.hoveredIndex >= 0 ? Qt.PointingHandCursor : Qt.ArrowCursor
                    z: 80

                    function localCircleX(px) { return px + radialHit.x }
                    function localCircleY(py) { return py + radialHit.y }

                    function updateHover(px, py) {
                        var index = root.indexAt(localCircleX(px), localCircleY(py), true)
                        root.hoveredIndex = index
                        if (index >= 0) {
                            root.selectedIndex = index
                            if (root.regions[index].key === "sidebar") {
                                UiState.beginNavigationHandoff("sidebar")
                            } else if (UiState.navigationMode === "handoff-sidebar") {
                                UiState.cancelNavigationHandoff()
                            }
                        }
                    }

                    onEntered: updateHover(mouseX, mouseY)
                    onPositionChanged: mouse => updateHover(mouse.x, mouse.y)
                    onExited: {
                        if (UiState.navigationMode !== "handoff-sidebar") {
                            root.hoveredIndex = -1
                        }
                    }
                    onClicked: mouse => {
                        var index = root.indexAt(localCircleX(mouse.x), localCircleY(mouse.y), true)
                        if (index >= 0) {
                            root.keyboardLease = false
                            root.activateIndex(index, false)
                        }
                    }
                }
            }
    }
}
