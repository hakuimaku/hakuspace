import QtQuick
import Quickshell
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"
import "../ui" as UI

Item {
    id: root
    signal keyboardInteraction()
    property real maxHeight: 500
    property real maxWidth: 450
    readonly property real topPadding: ChromeLayout.leftBarMode ? Theme.spaceSm : 0
    readonly property var entries: NotificationStore.records.filter(function(record) {
        return !record.transient && !record.dismissed
    }).reverse()
    implicitWidth: Math.min(450, maxWidth)
    implicitHeight: Math.min(maxHeight, Math.max(180,
        topPadding + header.height + Theme.spaceMd + Math.min(entries.length, 3) * Theme.fontSize * 10))

    Row {
        id: header
        y: root.topPadding
        width: root.width
        height: Math.max(Theme.fontSize * 2.2, dndButton.height)
        spacing: Theme.spaceSm

        Text {
            width: Math.max(0, parent.width - dndButton.width - clearButton.width
                            - closeButton.width - parent.spacing * 3)
            anchors.verticalCenter: parent.verticalCenter
            text: "Notifications (" + NotificationStore.count + ")"
            textFormat: Text.PlainText
            color: Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
            font.bold: true
            elide: Text.ElideRight
        }
        UI.Button {
            hoverColor: Theme.accent
            hoverForegroundColor: Theme.onAccentColor
            id: dndButton
            variant: "tonal"
            height: Theme.comfortableControlHeight
            width: Theme.fontSize * 5.3
            hoverScaleDelta: 0
            expandedVisual: true
            hoverXScaleDelta: 0.18
            pressXScaleDelta: 0.06
            text: NotificationStore.dnd ? "DND On" : "DND Off"
            selected: NotificationStore.dnd
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: "Toggle Do Not Disturb"
            Keys.onReturnPressed: root.keyboardInteraction()
            Keys.onSpacePressed: root.keyboardInteraction()
            onClicked: NotificationStore.toggleDnd()
        }
        UI.Button {
            hoverColor: Theme.accent
            hoverForegroundColor: Theme.onAccentColor
            id: clearButton
            variant: "tonal"
            height: Theme.comfortableControlHeight
            width: Theme.fontSize * 4
            hoverScaleDelta: 0
            expandedVisual: true
            hoverXScaleDelta: 0.24
            pressXScaleDelta: 0.08
            text: "Clear"
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: "Clear all notifications"
            enabled: NotificationStore.count > 0
            Keys.onReturnPressed: root.keyboardInteraction()
            Keys.onSpacePressed: root.keyboardInteraction()
            onClicked: NotificationStore.clearAll()
        }
        UI.Button {
            hoverColor: Theme.accent
            hoverForegroundColor: Theme.onAccentColor
            id: closeButton
            variant: "tonal"
            height: Theme.comfortableControlHeight
            width: Theme.controlHeight
            hoverScaleDelta: 0
            expandedVisual: true
            hoverXScaleDelta: 0.30
            pressXScaleDelta: 0.10
            icon: UiCatalog.icons.close
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: "Close Notification Center"
            Keys.onReturnPressed: root.keyboardInteraction()
            Keys.onSpacePressed: root.keyboardInteraction()
            onClicked: UiState.closeNotifications()
        }
    }

    ScriptModel {
        id: historyModel
        values: root.entries
        objectProp: "key"
        comparisonMode: ObjectComparison.Structure
    }

    ListView {
        id: list
        y: header.y + header.height + Theme.spaceMd
        width: root.width
        height: Math.max(0, root.height - y)
        clip: true
        spacing: Theme.spaceSm
        model: historyModel
        delegate: NotificationCard {
            required property var modelData
            record: modelData
            width: list.width
            cardBackground: Theme.surfaceCard
            accentedBorder: false
            onKeyboardInteraction: root.keyboardInteraction()
        }

        Text {
            anchors.centerIn: parent
            visible: NotificationStore.count === 0
            text: "No notifications"
            color: Theme.fgDim
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
        }
    }
}
