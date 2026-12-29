pragma ComponentBehavior: Bound
import QtQuick
import QtQml.Models
import Quickshell
import Quickshell.Wayland
import "../base" as Base
import "../../services"
import "../../services/DesktopGridMath.js" as GridMath
import "./widgets" as Widgets

Base.LayerWindow {
    id: root
    required property var modelData
    screen: modelData
    visible: DesktopWidgetService.widgetsVisible
    anchors { top: true; bottom: true; left: true; right: true }
    WlrLayershell.layer: draggingWidgetId !== "" && !hiddenByFullscreen ? WlrLayer.Top : WlrLayer.Bottom
    WlrLayershell.namespace: "hakuspace-desktop-widgets"
    WlrLayershell.keyboardFocus: editingWidgetId !== "" ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Normal
    exclusiveZone: 0
    color: Qt.alpha(Theme.surface, 0)
    readonly property bool hiddenByFullscreen: ToplevelManager.toplevels.values.some(w => w.fullscreen && w.activated && w.screens.includes(root.modelData))
    readonly property bool widgetsSuspended: hiddenByFullscreen || !DesktopWidgetService.widgetsVisible
    readonly property var monitorState: DesktopWidgetService.monitors[modelData.name] || null
    readonly property var metrics: monitorState ? Object.assign({}, monitorState, monitorState.insets) : null
    readonly property string metricsSignature: metrics
        ? [metrics.cols, metrics.rows, metrics.cellW, metrics.cellH, metrics.left, metrics.right, metrics.top, metrics.bottom].join(":")
        : ""
    readonly property var widgets: monitorState ? monitorState.effectiveWidgets || {} : ({})
    // Reconcile ids in place so adding/removing a sibling preserves active editors.
    readonly property var widgetIds: Object.keys(widgets)
    ListModel { id: widgetModel }
    function syncWidgetIds() {
        for (let i = widgetModel.count - 1; i >= 0; i--) {
            if (!widgets[widgetModel.get(i).widgetKey]) widgetModel.remove(i)
        }
        const retained = []
        for (let i = 0; i < widgetModel.count; i++) retained.push(widgetModel.get(i).widgetKey)
        for (const id of widgetIds) {
            if (retained.indexOf(id) < 0) widgetModel.append({widgetKey: id})
        }
    }
    onWidgetsChanged: {
        reconcilePendingMove()
        Qt.callLater(root.syncWidgetIds)
        if (draggingWidgetId && !widgets[draggingWidgetId]) finishDrag(false)
        if (editingWidgetId && !widgets[editingWidgetId]) endEditing()
    }
    function reportWorkareaSize() {
        if (width > 0 && height > 0)
            DesktopWidgetService.setWorkareaSize(modelData.name, width, height)
    }
    onWidthChanged: reportWorkareaSize()
    onHeightChanged: reportWorkareaSize()
    Component.onCompleted: { syncWidgetIds(); reportWorkareaSize() }
    Component.onDestruction: DesktopWidgetService.setWorkareaSize(modelData.name, 0, 0)
    property var pendingMove: null
    Timer {
        id: pendingMoveTimer
        interval: 1500
        onTriggered: root.pendingMove = null
    }
    function clearPendingMove() {
        pendingMove = null
        pendingMoveTimer.stop()
    }
    function reconcilePendingMove() {
        if (!pendingMove) return
        const record = widgets[pendingMove.id]
        if (!record || (record.col === pendingMove.col && record.row === pendingMove.row)) clearPendingMove()
    }
    Connections {
        target: DesktopWidgetService
        function onWidgetsVisibleChanged() {
            if (!DesktopWidgetService.widgetsVisible) {
                root.finishDrag(false)
                root.endEditing()
            }
        }
        function onOperationFinished(completion) {
            if (!root.pendingMove || completion.revision !== root.pendingMove.revision) return
            if (!completion.ok) {
                root.clearPendingMove()
                return
            }
            root.reconcilePendingMove()
        }
    }
    property string draggingWidgetId: ""
    property string editingWidgetId: ""
    property var dragWidget: null
    property point dragPointer: Qt.point(0, 0)
    property point floatingOrigin: Qt.point(0, 0)
    property point originalOrigin: Qt.point(0, 0)
    property int snapCol: 0
    property int snapRow: 0
    property var inputRegions: []

    function endEditing() {
        contentItem.forceActiveFocus()
        editingWidgetId = ""
    }
    function startDrag(id, px, py) {
        if (!DesktopWidgetService.widgetsVisible || !metrics || !widgets[id]) return
        if (pendingMove && pendingMove.id === id) clearPendingMove()
        endEditing()
        dragWidget = Object.assign({}, widgets[id])
        const rect = GridMath.cellRect(metrics, dragWidget.col, dragWidget.row, dragWidget.colSpan, dragWidget.rowSpan)
        originalOrigin = Qt.point(rect.x, rect.y)
        floatingOrigin = originalOrigin
        dragPointer = Qt.point(px, py)
        snapCol = dragWidget.col; snapRow = dragWidget.row
        draggingWidgetId = id
    }
    function updateDrag(px, py) {
        if (!draggingWidgetId || !metrics) return
        const x = originalOrigin.x + px - dragPointer.x
        const y = originalOrigin.y + py - dragPointer.y
        floatingOrigin = Qt.point(x, y)
        const snap = GridMath.clampWidgetOrigin(metrics,
            Math.round((x - metrics.left - metrics.gapX) / (metrics.cellW + metrics.gapX)),
            Math.round((y - metrics.top - metrics.gapY) / (metrics.cellH + metrics.gapY)), dragWidget.colSpan, dragWidget.rowSpan)
        snapCol = snap.col; snapRow = snap.row
    }
    function finishDrag(commit) {
        if (commit && draggingWidgetId && (snapCol !== dragWidget.col || snapRow !== dragWidget.row)) {
            const rev = DesktopWidgetService.moveWidget(modelData.name, draggingWidgetId, snapCol, snapRow)
            pendingMove = {id: draggingWidgetId, col: snapCol, row: snapRow, revision: rev}
            pendingMoveTimer.restart()
        } else if (pendingMove && pendingMove.id === draggingWidgetId) {
            clearPendingMove()
        }
        draggingWidgetId = ""
        dragWidget = null
    }
    onHiddenByFullscreenChanged: if (hiddenByFullscreen) { finishDrag(false); endEditing() }
    onMetricsSignatureChanged: if (draggingWidgetId) finishDrag(false)
    Connections {
        target: root.contentItem.Window.window
        function onActiveChanged() { if (!root.contentItem.Window.active) root.endEditing() }
    }
    mask: Region {
        width: DesktopWidgetService.widgetsVisible && root.draggingWidgetId && !root.hiddenByFullscreen ? root.width : 0
        height: DesktopWidgetService.widgetsVisible && root.draggingWidgetId && !root.hiddenByFullscreen ? root.height : 0
        regions: !DesktopWidgetService.widgetsVisible || root.draggingWidgetId ? [] : root.inputRegions
    }
    Instantiator {
        model: frames.model
        delegate: Region {
            required property int index
            readonly property var frame: frames.count > index ? frames.itemAt(index) : null
            x: !root.draggingWidgetId && frame ? Math.floor(frame.x) : 0
            y: !root.draggingWidgetId && frame ? Math.floor(frame.y) : 0
            width: !root.draggingWidgetId && frame && DesktopWidgetService.widgetsVisible && !root.hiddenByFullscreen ? Math.ceil(frame.x + frame.width) - x : 0
            height: !root.draggingWidgetId && frame && DesktopWidgetService.widgetsVisible && !root.hiddenByFullscreen ? Math.ceil(frame.y + frame.height) - y : 0
        }
        onObjectAdded: (index, object) => { root.inputRegions = root.inputRegions.concat([object]) }
        onObjectRemoved: (index, object) => { root.inputRegions = root.inputRegions.filter(region => region !== object) }
    }
    Rectangle {
        readonly property var rect: root.dragWidget && root.metrics ? GridMath.cellRect(root.metrics, root.snapCol, root.snapRow, root.dragWidget.colSpan, root.dragWidget.rowSpan) : ({x: 0, y: 0, width: 0, height: 0})
        visible: DesktopWidgetService.widgetsVisible && root.draggingWidgetId !== "" && !root.hiddenByFullscreen
        x: rect.x; y: rect.y; width: rect.width; height: rect.height
        radius: Theme.largeRadius
        color: Qt.alpha(Theme.accent, 0.08)
        border { width: 1; color: Qt.alpha(Theme.accent, 0.42) }
    }
    Repeater {
        id: frames
        model: widgetModel
        delegate: DesktopWidgetFrame {
            id: frame
            required property string widgetKey
            readonly property var record: root.widgets[widgetKey] || ({})
            readonly property int effectiveCol: root.pendingMove && root.pendingMove.id === widgetKey ? root.pendingMove.col : record.col || 0
            readonly property int effectiveRow: root.pendingMove && root.pendingMove.id === widgetKey ? root.pendingMove.row : record.row || 0
            readonly property var rect: root.metrics ? GridMath.cellRect(root.metrics, effectiveCol, effectiveRow, record.colSpan || 1, record.rowSpan || 1) : ({x: 0, y: 0, width: 0, height: 0})
            controller: root
            hiddenByFullscreen: root.widgetsSuspended
            widgetId: widgetKey
            widgetType: record.type || ""
            frameless: widgetType === "logo" || widgetType === "clock_frameless" || widgetType === "clock_only" || widgetType === "cava_frameless"
            compact: !!DesktopWidgetService.catalog[widgetType] && DesktopWidgetService.catalog[widgetType].colSpan === 1 && DesktopWidgetService.catalog[widgetType].rowSpan === 1
            screenName: root.modelData.name
            x: dragging ? root.floatingOrigin.x : rect.x
            y: dragging ? root.floatingOrigin.y : rect.y
            width: rect.width; height: rect.height
            z: dragging ? 2 : 1
            visible: DesktopWidgetService.widgetsVisible && !root.hiddenByFullscreen
            // The shared spatial curve overshoots; grid coordinates must settle monotonically.
            Behavior on x { enabled: !frame.dragging && !root.widgetsSuspended; NumberAnimation { duration: HAnimation.spatial; easing.type: Easing.OutCubic } }
            Behavior on y { enabled: !frame.dragging && !root.widgetsSuspended; NumberAnimation { duration: HAnimation.spatial; easing.type: Easing.OutCubic } }
            Loader {
                anchors.fill: parent
                sourceComponent: frame.widgetType === "audio" ? audioComponent : frame.widgetType === "wifi" ? wifiComponent
                    : frame.widgetType === "bluetooth" ? bluetoothComponent : frame.widgetType === "dnd" ? dndComponent
                    : frame.widgetType === "power_profile" ? powerProfileComponent : frame.widgetType === "logo" ? logoComponent
                    : frame.widgetType === "clock_frameless" ? clockFramelessComponent : frame.widgetType === "clock_only" ? clockOnlyComponent
                    : frame.widgetType === "clock" ? clockComponent : frame.widgetType === "calendar" ? calendarComponent
                    : frame.widgetType === "sticky_note" ? noteComponent : frame.widgetType === "media" ? mediaComponent
                    : frame.widgetType === "cava" ? cavaComponent : frame.widgetType === "cava_frameless" ? cavaFramelessComponent
                    : frame.widgetType === "performance" ? performanceComponent : frame.widgetType === "storage" ? storageComponent : null
            }
            Component { id: audioComponent; Widgets.DesktopAudioWidget { hiddenByFullscreen: root.widgetsSuspended } }
            Component { id: wifiComponent; Widgets.DesktopWifiWidget { hiddenByFullscreen: root.widgetsSuspended } }
            Component { id: bluetoothComponent; Widgets.DesktopBluetoothWidget { hiddenByFullscreen: root.widgetsSuspended } }
            Component {
                id: dndComponent
                Widgets.DesktopDndWidget {
                    hiddenByFullscreen: root.widgetsSuspended
                    chromeVisible: frame.chromeDrawn
                }
            }
            Component { id: powerProfileComponent; Widgets.DesktopPowerProfileWidget { hiddenByFullscreen: root.widgetsSuspended } }
            Component { id: logoComponent; Widgets.DesktopLogoWidget { hiddenByFullscreen: root.widgetsSuspended } }
            Component { id: clockFramelessComponent; Widgets.DesktopClockFramelessWidget { hiddenByFullscreen: root.widgetsSuspended } }
            Component { id: clockOnlyComponent; Widgets.DesktopClockOnlyWidget { hiddenByFullscreen: root.widgetsSuspended } }
            Component { id: mediaComponent; Widgets.DesktopMediaWidget { hiddenByFullscreen: root.widgetsSuspended } }
            Component { id: cavaComponent; Widgets.DesktopCavaWidget { hiddenByFullscreen: root.widgetsSuspended } }
            Component { id: cavaFramelessComponent; Widgets.DesktopCavaFramelessWidget { hiddenByFullscreen: root.widgetsSuspended } }
            Component { id: storageComponent; Widgets.DesktopStorageWidget { hiddenByFullscreen: root.widgetsSuspended } }
            Component { id: performanceComponent; Widgets.DesktopPerformanceWidget { hiddenByFullscreen: root.widgetsSuspended } }
            Component { id: clockComponent; Widgets.DesktopClockWidget { hiddenByFullscreen: root.widgetsSuspended } }
            Component { id: calendarComponent; Widgets.DesktopCalendarWidget { hiddenByFullscreen: root.widgetsSuspended; widgetConfig: frame.record.config || {} } }
            Component { id: noteComponent; Widgets.DesktopStickyNoteWidget { hiddenByFullscreen: root.widgetsSuspended; controller: root; widgetId: frame.widgetId; screenName: frame.screenName; widgetConfig: frame.record.config || {} } }
        }
    }
}
