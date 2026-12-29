import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../base" as Base
import "../base/SafeZoneGeometry.js" as SafeZoneGeometry
import "../flare" as Flare
import "../taskmanager" as TaskManager
import "HakuMenuGeometry.js" as Geometry

Item {
    id: root
    // Retain the presentation until its closing morph settles.
    readonly property bool releaseReady: !panelOpen && visuallyClosed
    property bool visuallyClosed: true
    // Wait one event-loop turn after LifecycleLoader creation so window setup does not eat opening frames.
    property bool revealPrimed: reducedMotion
    property bool openSettled: false
    readonly property bool hasFullscreen: ToplevelManager.toplevels.values.some(w =>
        w.fullscreen && (w.activated || ToplevelManager.activeToplevel === w)
        && (!root.modelData || w.screens.length === 0 || w.screens.includes(root.modelData) || w.screens.some(s => s.name === root.modelData.name)))
    required property var modelData

    property bool bottomAttached: false
    readonly property bool available: bottomAttached ? ScreenGeometry.bottomHostAvailable : ChromeLayout.statusBarMode
    readonly property string presentation: bottomAttached ? "bottomFlare" : "topFlare"
    readonly property bool performancePinned: renderTab === "taskManager" && UiState.hakuMenuPerformancePinned
    readonly property real screenWidth: modelData ? modelData.width : 0
    readonly property real screenHeight: modelData ? modelData.height : 0
    readonly property bool panelOpen: !!modelData && available && UiState.activePanel === "hakumenu"
        && UiState.hakuMenuStyle === presentation
        && UiState.hakuMenuMode !== "closed"
        && UiState.hakuMenuScreenName === modelData.name
    // Retain the real App Menu rect while the closing morph finishes.
    property var capturedAnchor: null
    // Keep the outgoing profile until its visual close completes.
    property string renderTab: "hakumenu"
    readonly property bool embeddedPage: renderTab === "taskManager" || renderTab === "controlCenter"
    readonly property bool reducedMotion: Quickshell.env("HAKUSPACE_REDUCED_MOTION") === "1"
    readonly property real controlHeight: bottomAttached ? ScreenGeometry.bottomHostControlHeight : 0
    // Taskbar return input lives below the popup, inside the published center lane.
    readonly property var taskbarReturnRect: panelOpen && bottomAttached && ChromeLayout.taskbarMode
        ? ScreenGeometry.taskbarCenterRects[modelData.name] || SafeZoneGeometry.rect(0, 0, 0, 0)
        : SafeZoneGeometry.rect(0, 0, 0, 0)
    readonly property bool topBarRevealed: ChromeLayout.topBarMode
        && (!ChromeLayout.statusBarAutoHide || (!!modelData && ScreenGeometry.isStatusBarRevealed("top", modelData.name)))
    readonly property bool taskbarRevealed: ChromeLayout.taskbarMode
        && (!ChromeLayout.statusBarAutoHide || (!!modelData && ScreenGeometry.isStatusBarRevealed("bottom", modelData.name)))
    readonly property bool leftBarRevealed: ChromeLayout.leftBarMode
        && (!ChromeLayout.statusBarAutoHide || (!!modelData && ScreenGeometry.isStatusBarRevealed("left", modelData.name)))
    readonly property real effectiveTopChrome: topBarRevealed ? Theme.topBarHeight : ScreenGeometry.topChromeHeight
    readonly property real effectiveBottomHostReservation: taskbarRevealed
        ? ScreenGeometry.taskbarHeight : ScreenGeometry.bottomHostReservation()
    readonly property real effectiveLeftInset: leftBarRevealed ? ScreenGeometry.leftBarWidth : ScreenGeometry.leftInset
    readonly property real targetMenuWidth: Geometry.targetWidth(screenWidth, renderTab, UiState.hakuMenuMode,
        effectiveLeftInset, ScreenGeometry.rightInset, Theme)
    readonly property real maxMenuWidth: embeddedPage ? targetMenuWidth
        : Math.max(targetMenuWidth, root.screenWidth * Theme.hakuMenuMaxWidthRatio)
    // Grow General editing within the existing top/bottom output reservations.
    readonly property real availableMenuHeight: Math.max(1, screenHeight
        - (bottomAttached ? effectiveBottomHostReservation + controlHeight : effectiveTopChrome)
        - (bottomAttached ? effectiveTopChrome : ScreenGeometry.bottomInset))
    readonly property real menuHeight: embeddedPage
        ? Geometry.attachedPageHeight(screenHeight, renderTab, availableMenuHeight, Theme)
        : Math.min(Math.max(root.screenHeight * menu.heightRatio, Theme.hakuMenuMinHeight || 0, menu.editorHeight), availableMenuHeight)
    readonly property real surfaceHeight: menuHeight + controlHeight
    readonly property real menuTop: bottomAttached ? (screenHeight - effectiveBottomHostReservation) : effectiveTopChrome
    readonly property real bounceHeadroom: surfaceHeight * HAnimation.hakuMenuBounceHeadroom
    readonly property bool contentReady: isFinite(menu.width) && menu.width > 0
                                         && isFinite(menu.height) && menu.height > 0
    readonly property bool safeExpanded: available && (UiState.activePanel !== "hakumenu" || panelOpen) && (panelOpen || morph.mHeight > 0.01)
    // Use stable target bounds so contentLayer.mask does not re-commit Wayland input regions every animation frame.
    readonly property var safeZones: {
        if (!panelOpen || !capturedAnchor) return []
        var body = attachedRect(
            (screenWidth - maxMenuWidth) / 2,
            maxMenuWidth, surfaceHeight + bounceHeadroom)
        var zones = [SafeZoneGeometry.inflate(capturedAnchor, Interaction.safeZoneAnchorMargin)]
            .concat(SafeZoneGeometry.orthogonalBridge(capturedAnchor, body, bottomAttached ? Interaction.safeZoneCorridorWidth : capturedAnchor.width),
                [SafeZoneGeometry.inflate(body, Interaction.safeZoneMargin)])
        return zones.map(function(zone) { return SafeZoneGeometry.clampRect(zone, screenWidth, screenHeight) })
    }
    // Each owner retains its attachment edge while another presentation takes over.
    function attachedRect(x, width, height) {
        return {x: x, y: bottomAttached ? menuTop - height : menuTop, width: width, height: height}
    }
    // Closing paint keeps its geometry while pointer input returns to the host immediately.
    function safeZone(index) {
        var zone = (panelOpen ? safeZones[index] : null) || SafeZoneGeometry.rect(0, 0, 0, 0)
        // Only the explicit center-lane region may intercept the physical Taskbar.
        return bottomAttached && ChromeLayout.taskbarMode
            ? SafeZoneGeometry.rect(zone.x, zone.y, zone.width, Math.min(zone.height, Math.max(0, menuTop - zone.y))) : zone
    }
    // The top trigger keeps its own input so presentation transfers cannot synthesize re-entry.
    function trackTrigger(x, y) { lifetime.pointerMoved(x, y) }
    function leaveTrigger() { lifetime.pointerExited() }

    readonly property bool menuDraggingHere: !!root.modelData
        && TaskManagerOverlayState.isDraggingFromMenuOnScreen(root.modelData.name)
    onMenuDraggingHereChanged: lifetime.setDragActive(menuDraggingHere)

    function syncMenuRect() {
        if (!root.modelData) return
        if (root.panelOpen) {
            var rectX = (root.screenWidth - root.targetMenuWidth) / 2
            var rectY = root.bottomAttached ? root.menuTop - root.surfaceHeight : root.menuTop
            TaskManagerOverlayState.setMenuRect(root.modelData.name, true,
                rectX, rectY, root.targetMenuWidth, root.menuHeight)
        } else if (TaskManagerOverlayState.activeMenuRect.screenName === root.modelData.name) {
            TaskManagerOverlayState.setMenuRect(root.modelData.name, false, 0, 0, 0, 0)
        }
    }

    onTargetMenuWidthChanged: if (root.panelOpen) syncMenuRect()
    onMenuHeightChanged: if (root.panelOpen) syncMenuRect()
    onMenuTopChanged: if (root.panelOpen) syncMenuRect()

    Timer {
        id: primeTimer
        interval: 1
        repeat: false
        onTriggered: root.revealPrimed = true
    }

    Component.onCompleted: {
        syncMenuRect()
        if (!root.revealPrimed) primeTimer.start()
    }

    Component.onDestruction: {
        if (root.modelData && TaskManagerOverlayState.activeMenuRect.screenName === root.modelData.name) {
            TaskManagerOverlayState.setMenuRect(root.modelData.name, false, 0, 0, 0, 0)
        }
    }

    Connections {
        target: TaskManagerOverlayState
        function onDragPointerXChanged() {
            if (root.menuDraggingHere)
                lifetime.pointerMoved(TaskManagerOverlayState.dragPointerX, TaskManagerOverlayState.dragPointerY)
        }
        function onDragPointerYChanged() {
            if (root.menuDraggingHere)
                lifetime.pointerMoved(TaskManagerOverlayState.dragPointerX, TaskManagerOverlayState.dragPointerY)
        }
    }

    Base.SafeZoneController {
        id: lifetime
        active: root.panelOpen
        closeOnPointerExit: !root.performancePinned
        containsPoint: function(x, y) { return SafeZoneGeometry.containsAny(root.safeZones, x, y)
            || SafeZoneGeometry.contains(root.taskbarReturnRect, x, y) }
        onCloseRequested: UiState.closeHakuMenu()
    }

    width: screenWidth
    height: screenHeight

    onPanelOpenChanged: {
        syncMenuRect()
        if (panelOpen) {
            renderTab = UiState.hakuPanelTab
            if (visuallyClosed) {
                capturedAnchor = UiState.hakuMenuAnchorRect
                openSettled = false
            }
            visuallyClosed = false
            Qt.callLater(function() {
                if (!root) return
                if (root.panelOpen) menu.forcePrimaryFocus()
            })
        } else {
            openSettled = false
            menu.clearPrimaryFocus()
            if (morph.mHeight <= 0.01 && !morph.shown) visuallyClosed = true
        }
    }

    Connections {
        target: UiState
        function onHakuPanelTabChanged() {
            if (root.panelOpen && UiState.activePanel === "hakumenu" && UiState.hakuMenuMode !== "closed")
                root.renderTab = UiState.hakuPanelTab
        }
    }

    // Top-layer visual shell. This remains a pure visual surface: it owns the
    // Flare/body silhouette but no content, focus or pointer input.
    // Keep Top mapped so opening the panel does not raise it over fullscreen.
    Base.LayerWindow {
        id: topVisualLayer
        visible: true
        screen: root.modelData
        anchors { top: true; bottom: true; left: true; right: true }
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.namespace: "hakuspace-hakumenu-flare"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore
        exclusiveZone: 0
        implicitWidth: root.screenWidth
        color: "transparent"
        mask: Region {}

        Flare.FlareSurface {
            visible: !root.hasFullscreen && !!root.modelData && (root.panelOpen || root.safeExpanded)
            attach: root.bottomAttached ? Flare.FlareHost.Bottom : Flare.FlareHost.Top
            y: root.menuTop
            start: morph.mStart
            end: morph.mEnd
            currentHeight: morph.mHeight
            bounds: morph.bounds
            r: Theme.largeRadius + 8
            rf: Theme.hugRadius
            bottomRadius: Theme.hugRadius
            surfaceColor: Theme.surface
        }
    }

    // Overlay content shell. This is the only interactive HakuMenu window and
    // therefore continues to work over fullscreen clients. It deliberately
    // draws a rounded body without Flare ears; those belong to topVisualLayer.
    Base.LayerWindow {
        id: contentLayer
        visible: !!root.modelData && (root.panelOpen || root.safeExpanded)
        screen: root.modelData
        anchors { top: true; bottom: true; left: true; right: true }
        WlrLayershell.layer: ShellTransitionState.chromeOverlayLayer
        WlrLayershell.namespace: "hakuspace-hakumenu-content"
        WlrLayershell.keyboardFocus: !root.panelOpen || !UiState.ownsInteraction("hakumenu", root.modelData.name)
            ? WlrKeyboardFocus.None
            : root.performancePinned ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive
        exclusionMode: ExclusionMode.Ignore
        exclusiveZone: 0
        color: "transparent"

        mask: Region {
            Region {
                x: 0; y: 0
                width: root.menuDraggingHere ? root.screenWidth : 0
                height: root.menuDraggingHere ? root.screenHeight : 0
            }
            Region {
                x: root.safeZone(0).x; y: root.safeZone(0).y
                width: root.bottomAttached ? root.safeZone(0).width : 0
                height: root.bottomAttached ? root.safeZone(0).height : 0
            }
            Region {
                x: root.safeZone(1).x; y: root.safeZone(1).y
                width: root.safeZone(1).width; height: root.safeZone(1).height
            }
            Region {
                x: root.safeZone(2).x; y: root.safeZone(2).y
                width: root.safeZone(2).width; height: root.safeZone(2).height
            }
            Region {
                x: root.safeZone(3).x; y: root.safeZone(3).y
                width: root.safeZone(3).width; height: root.safeZone(3).height
            }
            Region {
                x: root.taskbarReturnRect.x; y: root.taskbarReturnRect.y
                width: root.taskbarReturnRect.width; height: root.taskbarReturnRect.height
            }
        }

        HoverHandler {
            id: safeZoneHover
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onHoveredChanged: {
                if (!hovered) lifetime.pointerExited()
                else {
                    lifetime.pointerEntered(point.position.x, point.position.y)
                    if (root.panelOpen) menu.forcePrimaryFocus()
                }
            }
            onPointChanged: lifetime.pointerMoved(point.position.x, point.position.y)
        }

        Base.SafeZoneDebugOverlay {
            anchors.fill: parent
            z: 999
            closePending: lifetime.closePending
            zones: visible ? root.safeZones.map(function(zone, index) {
                return { rect: zone, kind: index === 0 ? "anchor"
                    : index < root.safeZones.length - 1 ? "corridor"
                    : morph.mHeight > 0.01 && morph.mHeight < root.surfaceHeight
                        ? "animation" : "surface" }
            }) : []
        }

        // Relay the owning App Menu click through the Overlay anchor mask.
        MouseArea {
            x: root.capturedAnchor ? root.capturedAnchor.x : 0
            y: root.capturedAnchor ? root.capturedAnchor.y : 0
            width: root.capturedAnchor ? root.capturedAnchor.width : 0
            height: root.capturedAnchor ? root.capturedAnchor.height : 0
            enabled: root.panelOpen && root.bottomAttached
            onClicked: UiState.closeHakuMenu()
        }

        Item {
            id: fallbackKeyHandler
            anchors.fill: parent
            focus: root.panelOpen
            Keys.onEscapePressed: event => {
                UiState.closeHakuMenu()
                event.accepted = true
            }
        }

        Flare.FlareMorph {
            id: morph
            onSettled: isShown => {
                if (isShown && root.panelOpen) {
                    root.openSettled = true
                    root.syncMenuRect()
                } else if (!isShown && !root.panelOpen) {
                    root.visuallyClosed = true
                }
            }
            // Center the menu physically; the captured App Menu rect owns interaction only.
            readonly property real expandSeedWidth: Math.min(200, root.targetMenuWidth)
            anchorRect: ({x: root.screenWidth / 2 - expandSeedWidth / 2, y: root.menuTop, width: expandSeedWidth, height: 0})
            hostRect: ({x: 0, y: 0, width: root.screenWidth, height: root.screenHeight})
            shown: root.panelOpen && root.contentReady && root.revealPrimed
            contentW: root.targetMenuWidth
            contentH: root.surfaceHeight
            minW: 0
            maxW: root.maxMenuWidth
            padX: 0
            padY: 0
            snap: 0
            openStyle: ShellSettingsStore.hakuMenuAnimation
            bounds: ({ start: root.effectiveLeftInset, end: Math.max(root.effectiveLeftInset, root.screenWidth - ScreenGeometry.rightInset) })
            openDuration: root.reducedMotion ? 0 : (openStyle === "expand" ? HAnimation.hakuMenuExpandOpenDuration : openStyle === "reveal" ? HAnimation.slow : HAnimation.hakuMenuOpenDuration)
            closeDuration: root.reducedMotion ? 0 : (openStyle === "expand" ? HAnimation.hakuMenuExpandCloseDuration : openStyle === "reveal" ? HAnimation.slow : HAnimation.hakuMenuCloseDuration)
            retargetDuration: root.reducedMotion ? 0 : HAnimation.hakuMenuResizeDuration
            retargetHeightDuration: root.reducedMotion ? 0 : HAnimation.hakuMenuResizeDuration
            retargetHeightCurve: HAnimation.hakuMenuResizeCurve
            retargetWidthCurve: HAnimation.hakuMenuResizeCurve
            openWidthCurve: HAnimation.dockOpenCurve
            closeWidthCurve: HAnimation.dockCloseCurve
            openHeightCurve: openStyle === "reveal" ? HAnimation.shellCurve : HAnimation.hakuMenuOpenCurve
            closeHeightCurve: openStyle === "reveal" ? HAnimation.shellCurve : HAnimation.hakuMenuCloseCurve
        }

        Rectangle {
            id: contentSurface
            x: morph.mStart
            y: root.bottomAttached ? root.menuTop - morph.mHeight : root.menuTop
            width: Math.max(0, morph.mEnd - morph.mStart)
            height: root.controlHeight > 0 ? Math.max(0, Math.min(root.menuHeight, morph.mHeight - root.controlHeight)) : morph.mHeight
            radius: Math.min(Theme.hugRadius, width / 2, height / 2)
            color: Theme.surface
            border.width: 0
            clip: true
            visible: width > 0.01 && height > 0.01

            // Absorb clicks so clicking inside the menu body does not dismiss
            MouseArea {
                anchors.fill: parent
            }

            HoverHandler {
                id: surfaceHover
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onPointChanged: if (root.panelOpen)
                    lifetime.pointerMoved(contentSurface.x + point.position.x,
                        contentSurface.y + point.position.y)
            }

            HakuMenuRoot {
                id: menu
                screenName: root.modelData?.name ?? ""
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                width: root.targetMenuWidth
                height: root.menuHeight
                opacity: ShellSettingsStore.hakuMenuAnimation === "reveal" && root.surfaceHeight > 0
                    ? Math.max(0, Math.min(1, (morph.mHeight / root.surfaceHeight - 0.35) / 0.65))
                    : 1
                // Composite the subtree as one GPU texture only during fractional opacity fade; release at rest.
                layer.enabled: opacity > 0.001 && opacity < 0.999
                layer.smooth: true
                panelOpen: root.panelOpen
                bottomAttached: root.bottomAttached
                tab: root.renderTab
                interactionOwned: root.panelOpen && UiState.ownsInteraction("hakumenu", root.modelData.name)
                onKeyboardActivity: lifetime.beginKeyboardLease()
                onWallpaperRequested: UiState.openWallpaper(root.modelData.name)
                Behavior on width {
                    enabled: root.openSettled && !root.reducedMotion
                    NumberAnimation {
                        duration: root.reducedMotion ? 0 : HAnimation.hakuMenuResizeDuration
                        easing.bezierCurve: HAnimation.hakuMenuResizeCurve
                    }
                }
                Behavior on height {
                    enabled: root.openSettled && !root.reducedMotion
                    NumberAnimation {
                        duration: root.reducedMotion ? 0 : HAnimation.hakuMenuResizeDuration
                        easing.bezierCurve: HAnimation.hakuMenuResizeCurve
                    }
                }
            }
        }

        // Keep Taskbar return visuals and input in the same overlay window.
        Loader {
            active: root.taskbarReturnRect.width > 0 && root.taskbarReturnRect.height > 0
            x: root.taskbarReturnRect.x
            y: root.taskbarReturnRect.y
            width: root.taskbarReturnRect.width
            height: root.taskbarReturnRect.height
            sourceComponent: HakuMenuReturnControl {
                panelOpen: root.panelOpen
                reducedMotion: root.reducedMotion
                enabled: root.panelOpen && UiState.ownsInteraction("hakumenu", root.modelData.name)
            }
        }

        // Reveal the Dock return control inside the same clipped surface and input window.
        Loader {
            active: root.controlHeight > 0
            visible: root.panelOpen
            x: morph.mStart
            y: root.menuTop - morph.mHeight
            width: Math.max(0, morph.mEnd - morph.mStart)
            height: Math.max(0, morph.mHeight)
            clip: true
            sourceComponent: Item {
                HakuMenuReturnControl {
                    width: parent.width
                    height: root.controlHeight
                    y: parent.height - height
                    panelOpen: root.panelOpen
                    reducedMotion: root.reducedMotion
                    enabled: root.panelOpen && morph.mHeight >= root.controlHeight
                        && UiState.ownsInteraction("hakumenu", root.modelData.name)
                }
            }
        }

        TaskManager.TaskManagerMetricPill {
            id: menuDragGhost
            objectName: "hakuMenuMetricDragGhost"
            z: 1000
            visible: root.menuDraggingHere && !TaskManagerOverlayState.dragOutsideMenu
            metricId: TaskManagerOverlayState.dragMetricId || "cpu"
            snapshot: TaskManagerService.ready ? TaskManagerService.snapshot : TaskManagerOverlayState.snapshot
            inOverlay: false
            pressed: true
            reducedMotion: root.reducedMotion
            width: Math.max(80, TaskManagerOverlayState.dragPillWidth)
            height: Math.max(36, TaskManagerOverlayState.dragPillHeight)
            x: TaskManagerOverlayState.dragPointerX - TaskManagerOverlayState.dragGrabOffsetX
            y: TaskManagerOverlayState.dragPointerY - TaskManagerOverlayState.dragGrabOffsetY
        }
    }
}
