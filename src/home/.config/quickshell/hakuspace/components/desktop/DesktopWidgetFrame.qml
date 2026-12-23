import QtQuick
import QtQuick.Effects
import "../../services"
import "../../config/UiCatalog.js" as UiCatalog
import "../ui" as UI

Item {
    id: root
    property bool previewMode: false
    property var controller: null
    property string widgetId: ""
    property string widgetType: ""
    property string screenName: ""
    property bool hiddenByFullscreen: false
    property bool elevated: false
    readonly property bool dragging: !previewMode && !!controller && controller.draggingWidgetId === widgetId
    readonly property bool lifted: dragging || elevated
    readonly property bool canDuplicate: !previewMode && DesktopWidgetService.canAddType(screenName, "sticky_note")
    default property alias content: contentSlot.data

    property bool closing: false
    property bool removalRequested: false
    property real enterProgress: 0
    property real exitProgress: 1
    readonly property bool motionEnabled: !previewMode && !hiddenByFullscreen
    opacity: enterProgress * exitProgress
    scale: (0.92 + 0.08 * enterProgress) * (0.92 + 0.08 * exitProgress)
    enabled: !closing

    function closeWidget() {
        if (closing || previewMode) return
        closing = true
        entrance.stop()
        if (motionEnabled) departure.start()
        else removeClosedWidget()
    }
    function removeClosedWidget() {
        if (removalRequested) return
        removalRequested = true
        DesktopWidgetService.removeWidget(screenName, widgetId)
    }
    Connections {
        target: DesktopWidgetService
        function onOperationFinished(result) {
            if (!root.removalRequested || result.op !== "remove_widget" || result.id !== root.widgetId
                    || result.monitor !== root.screenName || result.ok) return
            root.removalRequested = false
            root.closing = false
            root.enterProgress = 1
            root.exitProgress = 1
        }
    }
    onMotionEnabledChanged: {
        if (!motionEnabled) {
            entrance.stop()
            enterProgress = 1
            if (closing) { departure.stop(); exitProgress = 0; removeClosedWidget() }
        }
    }
    Component.onCompleted: {
        if (motionEnabled) entrance.start()
        else enterProgress = 1
    }
    NumberAnimation {
        id: entrance
        target: root; property: "enterProgress"; to: 1
        duration: HAnimation.spatial
        easing.type: Easing.BezierSpline; easing.bezierCurve: HAnimation.spatialCurve
    }
    NumberAnimation {
        id: departure
        target: root; property: "exitProgress"; to: 0
        duration: HAnimation.fast
        easing.type: Easing.BezierSpline; easing.bezierCurve: HAnimation.spatialCurve
        onFinished: root.removeClosedWidget()
    }
    RectangularShadow {
        anchors.fill: cardSurface
        scale: cardSurface.scale
        radius: cardSurface.radius
        blur: root.lifted ? 34 : 24
        spread: root.lifted ? 3 : 1
        offset: Qt.vector2d(0, root.lifted ? 10 : 6)
        color: Qt.rgba(0, 0, 0, root.lifted ? 0.46 : 0.34)
        opacity: root.hiddenByFullscreen ? 0 : 1
    }
    Rectangle {
        id: cardSurface
        anchors.fill: parent
        radius: Math.max(Theme.largeRadius, 24)
        color: Qt.tint(Theme.surface, Qt.alpha(Theme.accent, Theme.isLight ? 0.05 : 0.06))
        scale: root.dragging ? 1.02 : 1.0
        Behavior on scale { NumberAnimation { duration: HAnimation.fast } }
        border.width: 1
        border.color: Qt.alpha(Theme.accent, Theme.isLight ? 0.14 : 0.15)
    }
    HoverHandler { id: hover; enabled: !root.previewMode }
    Item {
        id: handle
        anchors { top: parent.top; topMargin: Math.max(4, Theme.spaceXs); left: parent.left; right: parent.right }
        height: Theme.spaceLg
        z: 5
        visible: !root.previewMode
        opacity: hover.hovered || root.dragging ? 1 : 0
        Behavior on opacity { enabled: !root.hiddenByFullscreen; NumberAnimation { duration: HAnimation.fast } }
        Rectangle {
            anchors.centerIn: parent
            width: Theme.spaceXl; height: 3; radius: 2
            color: Qt.alpha(Theme.fgMuted, 0.65)
        }
        MouseArea {
            anchors.fill: parent
            enabled: !root.previewMode && !!root.controller
            cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            preventStealing: true
            onPressed: mouse => {
                const point = mapToItem(root.controller.contentItem, mouse.x, mouse.y)
                root.controller.startDrag(root.widgetId, point.x, point.y)
            }
            onPositionChanged: mouse => {
                if (!pressed) return
                const point = mapToItem(root.controller.contentItem, mouse.x, mouse.y)
                root.controller.updateDrag(point.x, point.y)
            }
            onReleased: root.controller.finishDrag(true)
            onCanceled: root.controller.finishDrag(false)
        }
        Row {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter; rightMargin: Math.max(Theme.spaceLg, Math.round(cardSurface.radius * 0.7)) }
            UI.Button {
                visible: root.widgetType === "sticky_note" && root.canDuplicate
                width: Theme.spaceLg; height: Theme.spaceLg
                icon: UiCatalog.icons.add; iconSize: Theme.iconXs
                size: "sm"; variant: "ghost"; hoverScaleDelta: 0.05
                tooltip: "Duplicate note"
                enabled: root.canDuplicate
                onClicked: DesktopWidgetService.duplicateWidget(root.screenName, root.widgetId)
            }
            UI.Button {
                width: Theme.spaceLg; height: Theme.spaceLg
                icon: UiCatalog.icons.close; iconSize: Theme.iconXs
                size: "sm"; variant: "ghost"; hoverScaleDelta: 0.05
                tooltip: "Remove widget"
                onClicked: root.closeWidget()
            }
        }
    }
    Item {
        id: contentSlot
        anchors { fill: parent; margins: Theme.spaceLg; topMargin: Math.max(4, Theme.spaceXs) + Theme.spaceLg + Theme.spaceSm }
        clip: true
    }
}
