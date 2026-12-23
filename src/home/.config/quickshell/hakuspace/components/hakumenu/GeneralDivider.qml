import QtQuick
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"
import "../ui" as UI

Item {
    id: root
    // Keep structural actions outside the selectable menu model.
    property bool showAdd: true
    property bool showReload: true
    property bool showLine: true
    signal addRequested()
    signal reloadRequested()
    implicitHeight: Math.max(32, Theme.controlHeight)

    Rectangle {
        anchors { left: parent.left; right: actions.left; verticalCenter: parent.verticalCenter; rightMargin: Theme.gap }
        height: 1
        color: Qt.darker(Theme.fgMuted, 1.75)
        opacity: 0.55
        visible: root.showLine
    }
    Row {
        id: actions
        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
        spacing: Theme.spaceXs
        UI.Button {
            id: reload
            objectName: "general-reload"
            width: visible ? height : 0
            height: root.height
            visible: root.showReload
            variant: "ghost"
            icon: UiCatalog.icons.refresh
            iconSize: Theme.iconMd
            hoverScaleDelta: Theme.hakuMenuHoverScaleDelta
            Accessible.name: "Reload Quickshell"
            tooltip: "Reload Quickshell"
            onClicked: root.reloadRequested()
        }
        UI.Button {
            id: add
            objectName: "general-add"
            width: visible ? height : 0
            height: root.height
            visible: root.showAdd
            variant: "ghost"
            icon: UiCatalog.icons.add
            iconSize: Theme.iconMd
            hoverScaleDelta: Theme.hakuMenuHoverScaleDelta
            Accessible.name: "Add custom action"
            tooltip: "Add custom action"
            onClicked: root.addRequested()
        }
    }
}
