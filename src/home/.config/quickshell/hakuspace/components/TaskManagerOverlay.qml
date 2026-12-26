import QtQuick
import QtQuick.Window
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import "base" as Base
import "../config/UiCatalog.js" as UiCatalog
import "../services"
import "sidebar" as Sidebar
import "motion/PanelRevealGeometry.js" as Reveal
import "taskmanager" as TaskManager
import "taskmanager/glassgrid/TaskManagerMotion.js" as Motion

Base.LayerWindow {
    id: root
    // Route this floating utility to exactly one output.
    required property var modelData
    // Deferred deletion must not let an old window acknowledge or close a newer owner.
    property bool presentationOwned: true
    readonly property bool panelOpen: presentationOwned && UiState.taskManagerOpen && UiState.taskManagerScreenName === modelData.name
    readonly property bool reducedMotion: Quickshell.env("HAKUSPACE_REDUCED_MOTION") === "1"
    // Grow the chassis in place while the shared Settings neck follows its entry edge.
    property real morphProgress: 0
    readonly property alias motionProgress: root.morphProgress
    readonly property alias reveal: root.morphProgress
    readonly property real revealProgress: Math.max(0, Math.min(1, morphProgress))
    property int revealPosition: 8
    readonly property bool releaseReady: !panelOpen && !morphAnim.running && morphProgress === 0
    readonly property bool interactionReady: panelOpen && morphProgress === 1 && !morphAnim.running
    // Clamp geometry against real outputs, including screens smaller than the minimum.
    property size cardSize: Qt.size(1100, 660)
    // Align fresh windows with their entry edge; dragging replaces this binding.
    property point position: {
        var anchor = Reveal.anchor(revealPosition, Qt.rect(
            placementBounds.x + Math.min(Theme.panelPadding, (placementBounds.width - cardWidth) / 2),
            placementBounds.y + Math.min(Theme.panelPadding, (placementBounds.height - cardHeight) / 2),
            Math.max(0, placementBounds.width - cardWidth - Theme.panelPadding * 2),
            Math.max(0, placementBounds.height - cardHeight - Theme.panelPadding * 2)))
        return Qt.point(anchor.x, anchor.y)
    }
    readonly property real cardWidth: Math.max(1, Math.min(cardSize.width, width - (ChromeLayout.leftBarMode ? ScreenGeometry.reservedLeft + ScreenGeometry.rightInset : 0)))
    readonly property real cardHeight: Math.max(1, Math.min(cardSize.height, height))
    readonly property real targetX: Math.max(ScreenGeometry.leftChromeWidth, Math.min(width - cardWidth, position.x))
    readonly property real targetY: Math.max(0, Math.min(height - cardHeight, position.y))
    // Place the chassis inside the active status bar and screen rails.
    readonly property rect placementBounds: Qt.rect(ScreenGeometry.contentLeftEdge,
        ScreenGeometry.bottomAttached ? ScreenGeometry.topBorderThickness : ScreenGeometry.chromeAttachmentY(height),
        Math.max(0, width - ScreenGeometry.contentLeftEdge - ScreenGeometry.rightInset),
        Math.max(0, ScreenGeometry.bottomAttached ? ScreenGeometry.chromeAttachmentY(height) - ScreenGeometry.topBorderThickness
            : height - ScreenGeometry.bottomInset - ScreenGeometry.chromeAttachmentY(height)))
    // Extend the transition foot to the physical screen edge.
    readonly property rect revealBounds: Qt.rect(0, 0, width, height)
    readonly property var revealGeometry: Reveal.neck(revealPosition, revealBounds,
        Qt.rect(card.x, card.y, card.width, card.height), revealProgress, Theme.fontSize * 12)
    readonly property bool ownsKeyboard: UiState.ownsInteraction("taskManager", modelData.name)
    readonly property int shellMargin: (cardWidth < 760 || cardHeight < 500) ? 20 : ((cardWidth < 880 || cardHeight < 580) ? 23 : 26)
    readonly property int headerGap: (cardWidth < 760 || cardHeight < 500) ? 8 : ((cardWidth < 880 || cardHeight < 580) ? 12 : 15)
    // Expose the inner content for focused lifecycle probes.
    readonly property alias content: content
    // Acknowledge a transfer only after this presentation owns its subscription.
    property bool serviceLeaseHeld: false
    property string outputName: ""

    screen: modelData
    anchors { top: true; bottom: true; left: true; right: true }
    WlrLayershell.layer: ShellTransitionState.chromeOverlayLayer
    WlrLayershell.namespace: "hakuspace-task-manager"
    WlrLayershell.keyboardFocus: interactionReady ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    color: "transparent"
    visible: panelOpen || morphProgress > 0
    mask: Region { item: root.panelOpen ? card : null; radius: card.radius }

    // Keep the input-free attachment below the interactive utility surface.
    Base.LayerWindow {
        objectName: "taskManagerFlareLayer"
        screen: root.modelData
        anchors { top: true; bottom: true; left: true; right: true }
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.namespace: "hakuspace-task-manager-flare"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore
        exclusiveZone: 0
        color: "transparent"
        visible: root.visible && root.revealGeometry.path.length > 0
        mask: Region {}

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                fillColor: Theme.surface
                strokeColor: "transparent"
                PathSvg { path: root.revealGeometry.path }
            }
        }
    }

    // Publish only geometry data; other surfaces never retain this window.
    function publishRect() {
        if (panelOpen) UiState.taskManagerRect = Qt.rect(card.x, card.y, card.width, card.height)
    }
    // Claim the shared input lease without closing any other floating surface.
    function takeFocus() {
        if (!panelOpen) return
        if (serviceLeaseHeld) TaskManagerService.finishHandoff(modelData.name)
        UiState.claimInteraction("taskManager", modelData.name)
        content.forceFocus()
    }
    // Deterministically set morphProgress for testing or mid-motion inspection.
    function setMorphProgress(value) {
        morphAnim.stop()
        root.morphProgress = Motion.clamp01(value)
    }
    function setMotionProgress(value) {
        setMorphProgress(value)
    }
    // Retain the captured entry through closure and interrupted close/reopen transitions.
    function syncOpen() {
        morphAnim.stop()
        if (panelOpen && revealProgress === 0) revealPosition = UiState.taskManagerRevealPosition
        var target = panelOpen ? 1 : 0
        var baseMs = panelOpen ? HAnimation.sidebarToolOpenDuration : HAnimation.sidebarToolCloseDuration
        var dur = Motion.reversibleDuration(baseMs, revealProgress, target, root.reducedMotion)
        if (dur <= 0) {
            morphProgress = target
        } else {
            morphAnim.to = target
            morphAnim.duration = dur
            morphAnim.easing.type = Easing.BezierSpline
            morphAnim.easing.bezierCurve = panelOpen ? HAnimation.sidebarToolOpenCurve : HAnimation.sidebarToolCloseCurve
            morphAnim.start()
        }
        publishRect()
        if (panelOpen) {
            content.resetVisualState()
            takeFocus()
        }
    }
    onPanelOpenChanged: syncOpen()
    Component.onCompleted: {
        outputName = modelData.name
        TaskManagerService.acquire()
        serviceLeaseHeld = true
        if (panelOpen) TaskManagerService.finishHandoff(modelData.name)
        syncOpen()
    }
    Component.onDestruction: {
        if (serviceLeaseHeld) TaskManagerService.release()
        if (presentationOwned) UiState.closeTaskManagerIfScreen(outputName)
    }

    Connections {
        target: UiState
        function onTaskManagerFocusRequested(screenName) {
            if (screenName === root.modelData.name) root.takeFocus()
        }
        function onTaskManagerScreenNameChanged() {
            if (UiState.taskManagerScreenName && UiState.taskManagerScreenName !== root.modelData.name) {
                morphAnim.stop(); root.morphProgress = 0
            }
        }
        function onInteractionReleasing(owner, screenName) {
            if (owner === "taskManager" && screenName === root.modelData.name) content.focus = false
        }
    }
    // Pointer focus on a passive utility restores its lease; application focus releases it.
    Connections {
        target: root.contentItem.Window.window
        function onActiveChanged() {
            if (!root.contentItem.Window.active) UiState.releaseInteraction("taskManager", root.modelData.name)
            else if (root.panelOpen && !root.ownsKeyboard) root.takeFocus()
        }
    }
    NumberAnimation {
        id: morphAnim
        target: root
        property: "morphProgress"
        easing.type: Easing.BezierSpline
        easing.bezierCurve: HAnimation.sidebarToolOpenCurve
        onFinished: if (root.panelOpen && root.ownsKeyboard) content.forceFocus()
    }

    Rectangle {
        id: card
        objectName: "taskManagerCard"
        width: root.cardWidth * root.revealProgress
        height: root.cardHeight * root.revealProgress
        x: root.targetX + (root.cardWidth - width) / 2
        y: root.targetY + (root.cardHeight - height) / 2
        radius: Math.min(width / 2, height / 2, Theme.largeRadius)
        color: Theme.surface
        border.width: 0
        opacity: 1
        enabled: root.interactionReady
        clip: true
        // Ancestor lookup target for dropdown popups so they stay inside the Wayland input mask.
        readonly property Item popupHost: popupOverlay
        onXChanged: root.publishRect()
        onYChanged: root.publishRect()
        onWidthChanged: root.publishRect()
        onHeightChanged: root.publishRect()
        // Observe presses before controls consume them, then pass the event through.
        MouseArea {
            anchors.fill: parent
            z: 10000
            acceptedButtons: Qt.AllButtons
            onPressed: mouse => { if (root.interactionReady) { root.takeFocus(); mouse.accepted = false } }
        }

        // Keep internal layouts fixed while the outer chassis grows.
        Item {
            id: cardSurface
            objectName: "taskManagerShellSurface"
            x: 0
            y: 0
            width: root.cardWidth
            height: root.cardHeight

            Item {
                id: header
                objectName: "taskManagerHeader"
                anchors {
                    top: parent.top
                    left: parent.left
                    right: parent.right
                    topMargin: root.shellMargin
                    leftMargin: root.shellMargin
                    rightMargin: root.shellMargin
                }
                height: 26

                Row {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 7

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Task Manager"
                        color: Qt.alpha(Theme.overlayInk, Theme.isLight ? 0.88 : 0.90)
                        font.family: Theme.fontFamily
                        font.bold: true
                        font.pixelSize: Math.max(13, Theme.fontSize - (root.cardWidth < 760 ? 1 : 0))
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 4
                        height: 4
                        radius: 2
                        border.width: 0
                        color: TaskManagerService.error
                            ? Theme.danger
                            : (root.ownsKeyboard ? Theme.accent : Qt.alpha(Theme.fgMuted, 0.5))
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: TaskManagerService.error ? "Error" : (TaskManagerService.warmingUp ? "Warming up…" : "Live")
                        color: TaskManagerService.error ? Theme.danger : Theme.fgMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                }

                Item {
                    anchors.centerIn: parent
                    width: 120
                    height: parent.height
                    Accessible.role: Accessible.Grip
                    Accessible.name: "Move Task Manager"
                    Rectangle {
                        anchors.centerIn: parent
                        width: 32
                        height: 3
                        radius: 1.5
                        border.width: 0
                        color: Qt.alpha(Theme.fgMuted, 0.45)
                    }
                    HoverHandler { cursorShape: mover.active ? Qt.ClosedHandCursor : Qt.OpenHandCursor }
                    DragHandler {
                        id: mover
                        target: null
                        // Freeze the drag origin for the whole gesture.
                        property point startPosition: Qt.point(0, 0)
                        onActiveChanged: if (active) startPosition = Qt.point(root.targetX, root.targetY)
                        onActiveTranslationChanged: if (active) root.position = Qt.point(
                            Math.max(0, Math.min(root.width - root.cardWidth, startPosition.x + activeTranslation.x)),
                            Math.max(0, Math.min(root.height - root.cardHeight, startPosition.y + activeTranslation.y)))
                    }
                }

                Sidebar.SidebarMorphButton {
                    fontFamily: Theme.iconFontFamily
                    objectName: "taskManagerCloseButton"
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 28
                    height: 28
                    radius: height / 2
                    border.width: 0
                    hoverScaleDelta: 0
                    pressScaleDelta: 0
                    fontSize: Theme.fontSize - 1
                    idleColor: Theme.surfaceSubtle(1.4)
                    foregroundColor: Theme.fgMuted
                    focusColor: Theme.hoverMuted
                    focusForegroundColor: Theme.accent
                    text: UiCatalog.icons.close
                    activeFocusOnTab: true
                    focused: activeFocus
                    Accessible.role: Accessible.Button
                    Accessible.name: "Close Task Manager"
                    onClicked: UiState.closeTaskManagerIfScreen(root.modelData.name)
                    Keys.onReturnPressed: clicked()
                    Keys.onSpacePressed: clicked()
                    Keys.onEscapePressed: if (root.ownsKeyboard) UiState.closeTaskManagerIfScreen(root.modelData.name)
                }
            }

            TaskManager.TaskManagerContent {
                id: content
                interactionOwned: root.ownsKeyboard
                reducedMotion: root.reducedMotion
                anchors {
                    top: header.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                    topMargin: root.headerGap
                    leftMargin: root.shellMargin
                    rightMargin: root.shellMargin
                    bottomMargin: Math.max(22, root.shellMargin + 4)
                }
                onCloseRequested: UiState.closeTaskManagerIfScreen(root.modelData.name)
            }

            Item {
                anchors { right: parent.right; bottom: parent.bottom; margins: 2 }
                width: 24; height: 24
                Accessible.role: Accessible.Grip
                Accessible.name: "Resize Task Manager"
                HoverHandler { cursorShape: Qt.SizeFDiagCursor }
                Text {
                    anchors.centerIn: parent
                    text: UiCatalog.icons.resize
                    font.family: Theme.iconFontFamily
                    color: Qt.alpha(Theme.fgMuted, 0.55)
                    font.pixelSize: 10
                }
                DragHandler {
                    target: null
                    // Preserve the upper-left corner while resizing to the remaining output area.
                    property size startSize: Qt.size(0, 0)
                    property point startPosition: Qt.point(0, 0)
                    onActiveChanged: if (active) {
                        startSize = Qt.size(root.cardWidth, root.cardHeight)
                        startPosition = Qt.point(root.targetX, root.targetY)
                    }
                    onActiveTranslationChanged: if (active) {
                        root.cardSize = Qt.size(
                            Math.min(root.width - startPosition.x, Math.max(720, startSize.width + activeTranslation.x)),
                            Math.min(root.height - startPosition.y, Math.max(480, startSize.height + activeTranslation.y)))
                        root.position = startPosition
                    }
                }
            }
        }
    }

    Item {
        id: popupOverlay
        anchors.fill: card
        z: 1000
    }
}
