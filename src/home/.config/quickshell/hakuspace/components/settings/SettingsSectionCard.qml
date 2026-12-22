import QtQuick
import QtQuick.Layouts
import "../../services"
import "../ui" as UI

Column {
    id: root
    // Keep section content padded inside one shared tonal surface.
    property string title: ""
    readonly property string settingsNavSection: title
    // Allow the owning page to highlight the active card.
    property bool highlighted: false
    default property alias content: body.data
    spacing: Theme.spaceMd

    data: [Row {
        width: parent.width
        spacing: 10
        Text {
            id: heading
            text: root.title
            width: Math.min(implicitWidth, parent.width)
            wrapMode: Text.Wrap
            color: Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize + 3
            font.weight: Font.DemiBold
        }
    }, UI.Card {
        width: parent.width
        highlighted: root.highlighted
        padding: Theme.cardPadding
        Column {
            id: body
            Layout.fillWidth: true
            Layout.preferredHeight: implicitHeight
            spacing: Theme.spaceLg
        }
    }
    ]
}
