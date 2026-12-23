import QtQuick
import "../../services"
import "../../config/UiCatalog.js" as UiCatalog
import "../ui" as UI

Rectangle {
    id: root
    required property var controller
    required property string widgetId
    required property string widgetType
    required property string screenName
    readonly property bool dragging: controller.draggingWidgetId === widgetId
    readonly property bool canDuplicate: DesktopWidgetService.canAddType(screenName, "sticky_note")
    default property alias content: contentSlot.data
    radius: Theme.largeRadius
    color: Qt.alpha(Theme.surface, ShellSettingsStore.surfaceTone === "ink" ? 0.92 : 0.86)
    border.width: 1
    border.color: ShellSettingsStore.surfaceTone === "ink" ? Qt.alpha(Theme.overlayInk, 0.14) : Theme.borderSubtle

    HoverHandler { id: hover }
    Item {
        id: handle
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: Theme.spaceLg
        opacity: hover.hovered || root.dragging ? 1 : 0
        Behavior on opacity { enabled: !root.controller.hiddenByFullscreen; NumberAnimation { duration: HAnimation.fast } }
        Rectangle {
            anchors.centerIn: parent
            width: Theme.spaceXl; height: 3; radius: 2
            color: Theme.fgMuted
        }
        MouseArea {
            anchors.fill: parent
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
            anchors { right: parent.right; verticalCenter: parent.verticalCenter; rightMargin: Theme.spaceXs }
            UI.Button {
                visible: root.widgetType === "sticky_note"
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
                onClicked: DesktopWidgetService.removeWidget(root.screenName, root.widgetId)
            }
        }
    }
    Item {
        id: contentSlot
        anchors { fill: parent; margins: Theme.spaceMd; topMargin: handle.height + Theme.spaceXs }
        clip: true
    }
}
