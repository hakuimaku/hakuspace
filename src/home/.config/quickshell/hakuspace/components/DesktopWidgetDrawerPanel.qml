pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "base" as Base
import "../services"
import "../services/DesktopGridMath.js" as DesktopGridMath
import "desktop" as Desktop

Item {
    id: root
    required property var modelData
    readonly property bool hiddenByFullscreen: ToplevelManager.toplevels.values.some(w => w.fullscreen && w.activated && w.screens.includes(root.modelData))
    readonly property bool panelOpen: !!modelData && UiState.desktopWidgetDrawerOpen && UiState.desktopWidgetDrawerScreenName === modelData.name
    readonly property bool panelClosing: panelOpen && UiState.desktopWidgetDrawerCloseRequested
    readonly property bool releaseReady: !panelOpen && reveal <= 0.001 && !revealAnim.running
    property bool drawerSuppressed: false
    property real reveal: 0
    readonly property real screenWidth: modelData ? modelData.width : 0
    readonly property real screenHeight: modelData ? modelData.height : 0
    readonly property real margin: Theme.spaceMd
    readonly property real topY: ScreenGeometry.topChromeHeight + margin
    readonly property real bottomReserve: Math.max(ScreenGeometry.bottomReservation(modelData ? modelData.name : ""), ScreenGeometry.bottomHostReservation())
    readonly property real cardHeight: Math.max(240, screenHeight - topY - bottomReserve - margin)
    readonly property real cardWidth: Math.round(Math.min(372, Math.max(280, (screenWidth - ScreenGeometry.reservedLeft - ScreenGeometry.rightInset) * 0.24)))
    readonly property real openX: screenWidth - ScreenGeometry.rightInset - margin - cardWidth
    readonly property real hiddenX: screenWidth + margin
    readonly property real cardX: hiddenX + (openX - hiddenX) * reveal
    readonly property real workareaX: ScreenGeometry.reservedLeft
    readonly property real workareaY: ScreenGeometry.topChromeHeight
    readonly property var monitor: modelData ? DesktopWidgetService.monitors[modelData.name] : null
    readonly property var metrics: monitor ? Object.assign({}, monitor, monitor.insets) : DesktopGridMath.computeGridMetrics(
        Math.max(1, screenWidth - workareaX - ScreenGeometry.rightInset),
        Math.max(1, screenHeight - workareaY - bottomReserve), {})
    readonly property string metricsSignature: metrics
        ? [metrics.cols, metrics.rows, metrics.cellW, metrics.cellH, metrics.left, metrics.right, metrics.top, metrics.bottom].join(":")
        : ""
    readonly property var contentItem: overlayWindow.contentItem
    property bool draggingFromDrawer: false
    property string dragType: ""
    readonly property var dragSpan: DesktopWidgetService.catalog[dragType] || {colSpan: 1, rowSpan: 1}
    property real pointerX: 0
    property real pointerY: 0
    property int snapCol: 0
    property int snapRow: 0
    property bool dragInCancelZone: false
    readonly property var snapRect: DesktopGridMath.cellRect(metrics, snapCol, snapRow, dragSpan.colSpan, dragSpan.rowSpan)

    function syncAnimation() {
        revealAnim.stop()
        const target = panelOpen && !panelClosing && !drawerSuppressed ? 1 : 0
        revealAnim.to = target
        revealAnim.duration = Math.max(1, Math.round(HAnimation.slow * Math.abs(target - reveal)))
        revealAnim.start()
    }
    onPanelOpenChanged: {
        if (!panelOpen) finishDrawerDrag(false)
        syncAnimation()
    }
    onPanelClosingChanged: {
        if (panelClosing) finishDrawerDrag(false)
        syncAnimation()
    }
    onDrawerSuppressedChanged: syncAnimation()
    onMetricsSignatureChanged: if (draggingFromDrawer) finishDrawerDrag(false)
    Component.onCompleted: syncAnimation()
    Component.onDestruction: if (modelData) UiState.forceCloseDesktopWidgetDrawerIfScreen(modelData.name)

    function beginDrawerDrag(type, px, py) {
        if (!panelOpen || panelClosing || !DesktopWidgetService.canAddType(modelData.name, type)) return false
        const spec = DesktopWidgetService.catalog[type]
        if (metrics.cols < spec.colSpan || metrics.rows < spec.rowSpan) return false
        dragType = type
        draggingFromDrawer = true
        drawerSuppressed = true
        updateDrawerDrag(px, py)
        return true
    }
    function updateDrawerDrag(px, py) {
        if (!draggingFromDrawer) return
        pointerX = px
        pointerY = py
        dragInCancelZone = px >= openX + cardWidth * 0.5
            || px < workareaX || py < workareaY
            || px >= screenWidth - ScreenGeometry.rightInset || py >= screenHeight - bottomReserve
        const rect = DesktopGridMath.cellRect(metrics, 0, 0, dragSpan.colSpan, dragSpan.rowSpan)
        const snap = DesktopGridMath.clampWidgetOrigin(metrics,
            Math.round((px - workareaX - rect.width / 2 - metrics.left - metrics.gapX) / (metrics.cellW + metrics.gapX)),
            Math.round((py - workareaY - rect.height / 2 - metrics.top - metrics.gapY) / (metrics.cellH + metrics.gapY)),
            dragSpan.colSpan, dragSpan.rowSpan)
        snapCol = snap.col
        snapRow = snap.row
    }
    function finishDrawerDrag(commit) {
        if (commit && draggingFromDrawer && panelOpen && !panelClosing && !dragInCancelZone
                && DesktopWidgetService.canAddType(modelData.name, dragType))
            DesktopWidgetService.addWidgetAt(modelData.name, dragType, snapCol, snapRow)
        draggingFromDrawer = false
        dragType = ""
        drawerSuppressed = false
    }

    NumberAnimation {
        id: revealAnim
        target: root
        property: "reveal"
        easing.type: Easing.BezierSpline
        easing.bezierCurve: HAnimation.shellCurve
        onFinished: {
            if (root.panelClosing && !root.drawerSuppressed && root.reveal <= 0.001 && root.modelData)
                UiState.finishCloseDesktopWidgetDrawer(root.modelData.name)
        }
    }
    Base.LayerWindow {
        id: overlayWindow
        screen: root.modelData
        anchors { top: true; bottom: true; left: true; right: true }
        WlrLayershell.layer: ShellTransitionState.chromeOverlayLayer
        WlrLayershell.namespace: "hakuspace-widget-drawer"
        WlrLayershell.keyboardFocus: root.panelOpen && !root.panelClosing ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore
        exclusiveZone: 0
        color: Qt.alpha(Theme.surface, 0)
        visible: !!root.modelData && (root.panelOpen || root.reveal > 0.001 || root.draggingFromDrawer)
        mask: Region {
            width: (root.panelOpen && !root.panelClosing || root.draggingFromDrawer) ? overlayWindow.width : 0
            height: (root.panelOpen && !root.panelClosing || root.draggingFromDrawer) ? overlayWindow.height : 0
        }
        contentItem {
            focus: true
            Keys.onEscapePressed: event => {
                if (root.draggingFromDrawer) root.finishDrawerDrag(false)
                else UiState.closeDesktopWidgetDrawer()
                event.accepted = true
            }
        }
        MouseArea {
            objectName: "widget-drawer-backdrop"
            anchors.fill: parent
            enabled: root.panelOpen && !root.panelClosing && !root.draggingFromDrawer
            onPressed: UiState.closeDesktopWidgetDrawer()
        }
        Item {
            id: drawerCard
            x: root.cardX
            y: root.topY
            width: root.cardWidth
            height: root.cardHeight
            RectangularShadow {
                anchors.fill: drawerSurface
                radius: drawerSurface.radius
                blur: 24
                spread: 1
                offset: Qt.vector2d(0, 6)
                color: Qt.rgba(0, 0, 0, 0.34)
                opacity: root.hiddenByFullscreen ? 0 : 1
            }
            Rectangle {
                id: drawerSurface
                anchors.fill: parent
                radius: Math.max(Theme.largeRadius, 24)
                color: Qt.tint(Theme.surface, Qt.alpha(Theme.accent, Theme.isLight ? 0.05 : 0.06))
                border.width: 1
                border.color: Qt.alpha(Theme.accent, Theme.isLight ? 0.14 : 0.15)
            }
            MouseArea { anchors.fill: parent; onPressed: mouse => { mouse.accepted = true } }
            Desktop.DesktopWidgetDrawerContent {
                anchors.fill: parent
                controller: root
                screenName: root.modelData ? root.modelData.name : ""
                onCloseRequested: UiState.closeDesktopWidgetDrawer()
            }
        }
        Rectangle {
            visible: root.draggingFromDrawer && !root.dragInCancelZone
            x: root.workareaX + root.snapRect.x
            y: root.workareaY + root.snapRect.y
            width: root.snapRect.width
            height: root.snapRect.height
            radius: Math.max(Theme.largeRadius, 24)
            color: Qt.alpha(Theme.accent, 0.08)
            border { width: 1; color: Qt.alpha(Theme.accent, 0.42) }
        }
        Loader {
            active: root.draggingFromDrawer
            x: root.pointerX - width / 2
            y: root.pointerY - height / 2
            width: root.snapRect.width
            height: root.snapRect.height
            sourceComponent: Desktop.DesktopWidgetPreview {
                type: root.dragType
                scale: 0.94
                elevated: true
                // Leave the original MouseArea as the pointer-grab owner.
                enabled: false
            }
        }
    }
}
