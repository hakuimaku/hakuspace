import QtQuick
import QtQuick.Effects
import "../../services"
import "../../config/UiCatalog.js" as UiCatalog
import "../ui" as UI

Item {
    id: root
    property bool previewMode: false
    property bool frameless: false
    property bool compact: false
    property var controller: null
    property string widgetId: ""
    property string widgetType: ""
    property string screenName: ""
    property bool hiddenByFullscreen: false
    property bool elevated: false
    readonly property bool dragging: !previewMode && !!controller && controller.draggingWidgetId === widgetId
    readonly property bool lifted: dragging || elevated
    readonly property bool chromeVisible: !previewMode && !hiddenByFullscreen && (hover.hovered || dragging)
    readonly property bool chromeDrawn: chromeVisible || handle.opacity > 0
    property real hoverScale: compact && chromeVisible ? 1.05 : 1
    Behavior on hoverScale { enabled: root.motionEnabled; NumberAnimation { duration: HAnimation.buttonHoverDuration; easing.type: Easing.BezierSpline; easing.bezierCurve: HAnimation.buttonHoverCurve } }
    readonly property bool canDuplicate: !previewMode && DesktopWidgetService.canAddType(screenName, "sticky_note")
    default property alias content: contentSlot.data

    property bool closing: false
    property bool removalRequested: false
    property real enterProgress: 0
    property real exitProgress: 1
    readonly property bool motionEnabled: !previewMode && !hiddenByFullscreen
    opacity: enterProgress * exitProgress
    scale: (0.92 + 0.08 * enterProgress) * (0.92 + 0.08 * exitProgress) * hoverScale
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
        objectName: "widget-shadow"
        visible: !root.frameless && !root.hiddenByFullscreen
        anchors.fill: cardSurface
        scale: cardSurface.scale
        radius: cardSurface.radius
        blur: root.lifted ? 34 : 24
        spread: root.lifted ? 3 : 1
        offset: Qt.vector2d(0, root.lifted ? Theme.spaceSm : Theme.spaceXs)
        color: Qt.alpha(Theme.shellTransitionBlack, root.lifted ? 0.46 : 0.34)
        opacity: root.hiddenByFullscreen ? 0 : 1
    }
    Rectangle {
        id: cardSurface
        objectName: "widget-surface"
        anchors.fill: parent
        radius: Math.max(Theme.largeRadius, 24)
        visible: !root.frameless || opacity > 0
        opacity: root.frameless ? (root.chromeVisible ? 1 : 0) : 1
        Behavior on opacity { enabled: root.motionEnabled; NumberAnimation { duration: HAnimation.fast } }
        color: root.frameless ? Qt.alpha(Theme.surface, 0.35)
            : Qt.tint(Theme.surface, Qt.alpha(Theme.accent, Theme.isLight ? 0.05 : 0.06))
        scale: root.dragging ? 1.02 : 1.0
        Behavior on scale { NumberAnimation { duration: HAnimation.fast } }
        border.width: 1
        border.color: Qt.alpha(Theme.accent, Theme.isLight ? 0.14 : 0.15)
    }
    HoverHandler { id: hover; enabled: !root.previewMode && !root.hiddenByFullscreen }
    Item {
        id: handle
        anchors { top: parent.top; topMargin: Theme.spaceXs; left: parent.left; right: parent.right }
        height: Theme.spaceLg
        z: 5
        visible: !root.previewMode
        opacity: root.chromeVisible ? 1 : 0
        enabled: root.chromeVisible
        Behavior on opacity { enabled: !root.hiddenByFullscreen; NumberAnimation { duration: HAnimation.fast } }
        Rectangle {
            anchors.centerIn: dragArea
            width: Theme.spaceXl; height: Theme.borderWidthHairline * 3; radius: height / 2
            color: Theme.fgMuted
        }
        MouseArea {
            id: dragArea
            objectName: "widget-drag-handle"
            anchors { left: parent.left; right: actions.left; top: parent.top; bottom: parent.bottom; leftMargin: root.compact ? Theme.spaceSm : Theme.spaceLg; rightMargin: Theme.spaceXs }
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
            id: actions
            anchors { right: parent.right; verticalCenter: parent.verticalCenter; rightMargin: root.compact ? Theme.spaceSm : Math.max(Theme.spaceLg, Math.round(cardSurface.radius * 0.7)) }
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
                objectName: "widget-close"
                width: Theme.spaceLg; height: Theme.spaceLg
                icon: UiCatalog.icons.close; iconSize: Theme.iconXs
                size: "sm"; variant: "ghost"; hoverScaleDelta: 0.05
                foregroundColor: Theme.fg
                tooltip: "Remove widget"
                onClicked: root.closeWidget()
            }
        }
    }
    Item {
        id: contentSlot
        objectName: "widget-content"
        anchors {
            fill: parent
            margins: root.compact ? 0 : Theme.spaceLg
            topMargin: root.compact ? 0 : root.frameless ? Theme.spaceLg
                : Math.max(4, Theme.spaceXs) + Theme.spaceLg + Theme.spaceSm
        }
        clip: !root.compact && !root.frameless
    }
}
