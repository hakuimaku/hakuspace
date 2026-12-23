pragma ComponentBehavior: Bound
import QtQuick
import QtQml.Models
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../../services/DesktopGridMath.js" as GridMath
import "./widgets" as Widgets

PanelWindow {
    id: root
    required property var modelData
    screen: modelData
    anchors { top: true; bottom: true; left: true; right: true }
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "hakuspace-desktop-widgets"
    WlrLayershell.keyboardFocus: editingWidgetId !== "" ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Normal
    exclusiveZone: 0
    color: "transparent"
    readonly property bool hiddenByFullscreen: ToplevelManager.toplevels.values.some(w => w.fullscreen && w.activated && w.screens.includes(root.modelData))
    readonly property var monitorState: DesktopWidgetService.monitors[modelData.name] || null
    readonly property var metrics: monitorState ? Object.assign({}, monitorState, monitorState.insets) : null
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
        if (!metrics || !widgets[id]) return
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
        if (commit && draggingWidgetId && (snapCol !== dragWidget.col || snapRow !== dragWidget.row))
            DesktopWidgetService.moveWidget(modelData.name, draggingWidgetId, snapCol, snapRow)
        draggingWidgetId = ""
        dragWidget = null
    }
    onHiddenByFullscreenChanged: if (hiddenByFullscreen) { finishDrag(false); endEditing() }
    onMetricsChanged: if (draggingWidgetId) finishDrag(false)
    Connections {
        target: root.contentItem.Window.window
        function onActiveChanged() { if (!root.contentItem.Window.active) root.endEditing() }
    }
    mask: Region {
        width: root.draggingWidgetId && !root.hiddenByFullscreen ? root.width : 0
        height: root.draggingWidgetId && !root.hiddenByFullscreen ? root.height : 0
        regions: root.inputRegions
    }
    Instantiator {
        model: frames.model
        delegate: Region {
            required property int index
            readonly property var frame: frames.count > index ? frames.itemAt(index) : null
            x: frame ? Math.floor(frame.x) : 0
            y: frame ? Math.floor(frame.y) : 0
            width: frame && !root.hiddenByFullscreen ? Math.ceil(frame.x + frame.width) - x : 0
            height: frame && !root.hiddenByFullscreen ? Math.ceil(frame.y + frame.height) - y : 0
        }
        onObjectAdded: (index, object) => { root.inputRegions = root.inputRegions.concat([object]) }
        onObjectRemoved: (index, object) => { root.inputRegions = root.inputRegions.filter(region => region !== object) }
    }
    Rectangle {
        readonly property var rect: root.dragWidget && root.metrics ? GridMath.cellRect(root.metrics, root.snapCol, root.snapRow, root.dragWidget.colSpan, root.dragWidget.rowSpan) : ({x: 0, y: 0, width: 0, height: 0})
        visible: root.draggingWidgetId !== "" && !root.hiddenByFullscreen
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
            readonly property var rect: root.metrics ? GridMath.cellRect(root.metrics, record.col || 0, record.row || 0, record.colSpan || 1, record.rowSpan || 1) : ({x: 0, y: 0, width: 0, height: 0})
            controller: root
            widgetId: widgetKey
            widgetType: record.type || ""
            screenName: root.modelData.name
            x: dragging ? root.floatingOrigin.x : rect.x
            y: dragging ? root.floatingOrigin.y : rect.y
            width: rect.width; height: rect.height
            z: dragging ? 2 : 1
            visible: !root.hiddenByFullscreen
            Behavior on x { enabled: !frame.dragging && !root.hiddenByFullscreen; NumberAnimation { duration: HAnimation.spatial; easing.type: Easing.BezierSpline; easing.bezierCurve: HAnimation.spatialCurve } }
            Behavior on y { enabled: !frame.dragging && !root.hiddenByFullscreen; NumberAnimation { duration: HAnimation.spatial; easing.type: Easing.BezierSpline; easing.bezierCurve: HAnimation.spatialCurve } }
            Loader {
                anchors.fill: parent
                sourceComponent: frame.widgetType === "clock" ? clockComponent : frame.widgetType === "calendar" ? calendarComponent : noteComponent
            }
            Component { id: clockComponent; Widgets.DesktopClockWidget { hiddenByFullscreen: root.hiddenByFullscreen } }
            Component { id: calendarComponent; Widgets.DesktopCalendarWidget { hiddenByFullscreen: root.hiddenByFullscreen; widgetConfig: frame.record.config || {} } }
            Component { id: noteComponent; Widgets.DesktopStickyNoteWidget { controller: root; widgetId: frame.widgetId; screenName: frame.screenName; widgetConfig: frame.record.config || {} } }
        }
    }
}
