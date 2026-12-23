import QtQuick
import Quickshell.Services.Notifications
import Quickshell.Widgets
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"
import "../ui" as UI

// Card chassis container for notification popups and history entries.
Rectangle {
    id: root
    signal keyboardInteraction()
    required property var record
    property bool compact: false
    // Presentation knobs let popup cards diverge from Notification Center cards
    // without duplicating the notification body component.
    property real cardRadius: Theme.radius
    property real cardPadding: Theme.cardPadding
    property color cardBackground: "transparent"
    property color cardBorderColor: Theme.borderSubtle
    property bool showBorder: record.urgency === NotificationUrgency.Critical
    property bool accentedBorder: false
    implicitWidth: 450
    implicitHeight: content.implicitHeight + cardPadding * 2
    radius: cardRadius
    color: cardBackground
    border.width: showBorder ? Theme.controlBorderWidth + (accentedBorder ? 1 : 0) : 0
    border.color: accentedBorder ? Theme.accent
                                : record.urgency === NotificationUrgency.Critical ? Theme.danger : cardBorderColor

    // Resolves raw notification icon paths to valid Quickshell image URIs.
    function iconSource(icon) {
        if (!icon) return ""
        if (icon.startsWith("image://") || icon.startsWith("file://")) return icon
        return icon.startsWith("/") ? "file://" + icon : "image://icon/" + icon
    }
    readonly property string resolvedIconSource: root.iconSource(root.record.appIcon)

    Column {
        id: content
        x: root.cardPadding
        y: root.cardPadding
        width: root.width - root.cardPadding * 2
        spacing: Theme.spaceSm

        Row {
            width: parent.width
            height: Math.max(Theme.fontSize * 2, dismissButton.height)
            spacing: Theme.spaceSm

            IconImage {
                id: appIcon
                width: Theme.iconLg
                height: width
                anchors.verticalCenter: parent.verticalCenter
                source: root.resolvedIconSource
                visible: root.resolvedIconSource.length > 0
            }
            Text {
                visible: !appIcon.visible
                text: UiCatalog.icons.bell
                color: Theme.accent
                font.family: Theme.iconFontFamily
                font.pixelSize: Theme.iconLg
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                width: Math.max(0, parent.width - Theme.iconLg - dismissButton.width - parent.spacing * 2)
                anchors.verticalCenter: parent.verticalCenter
                text: root.record.appName || "Notification"
                textFormat: Text.PlainText
                color: Theme.fgDim
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize * 0.9
                elide: Text.ElideRight
            }
            UI.Button {
                hoverColor: Theme.accent
                hoverForegroundColor: Theme.onAccentColor
                id: dismissButton
                variant: "tonal"
                width: Theme.controlHeight
                height: Theme.controlHeight
                icon: UiCatalog.icons.close
                activeFocusOnTab: true
                Accessible.role: Accessible.Button
                Accessible.name: "Dismiss notification"
                Keys.onReturnPressed: root.keyboardInteraction()
                Keys.onSpacePressed: root.keyboardInteraction()
                onClicked: NotificationStore.dismiss(root.record.key)
            }
        }

        Text {
            width: parent.width
            text: root.record.summary || "Notification"
            textFormat: Text.PlainText
            color: Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
            font.bold: true
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
        }
        Text {
            width: parent.width
            visible: text !== ""
            text: root.record.body || ""
            textFormat: Text.PlainText
            color: Theme.fgDim
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
            wrapMode: Text.Wrap
            maximumLineCount: root.compact ? 4 : 6
            elide: Text.ElideRight
        }
        UI.Button {
            hoverColor: Theme.accent
            hoverForegroundColor: Theme.onAccentColor
            visible: root.record.kind === "screenshot" && !!root.record.imagePath
            variant: "accent"
            text: "Edit"
            width: parent.width; height: Math.max(40, Theme.controlHeight)
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: "Edit screenshot"
            function edit() {
                if (ImageEditor.openScreenshot(root.record.imagePath, root.record.popupScreenName))
                    NotificationStore.hidePopups(root.record.key)
            }
            onClicked: edit()
            Keys.onReturnPressed: root.keyboardInteraction()
            Keys.onSpacePressed: root.keyboardInteraction()
        }
    }
}
