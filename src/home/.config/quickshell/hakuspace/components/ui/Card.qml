import QtQuick
import QtQuick.Layouts
import "../../services"

Rectangle {
    id: root

    property string title: ""
    property string subtitle: ""
    property bool highlighted: false
    property bool bordered: false
    property int borderWidth: Theme.controlBorderWidth
    property color borderColor: highlighted ? Theme.borderFocus : Theme.borderSubtle
    property int padding: Theme.cardPadding
    property int contentSpacing: Theme.spaceMd

    default property alias content: bodyCol.data

    radius: Theme.radiusMd
    color: highlighted ? Theme.surfaceCardHighlight : Theme.surfaceCard
    border.width: bordered ? borderWidth : 0
    border.color: borderColor
    implicitHeight: outerCol.implicitHeight + padding * 2

    Behavior on color {
        ColorAnimation {
            duration: HAnimation.buttonHoverDuration
        }
    }

    ColumnLayout {
        id: outerCol
        anchors.fill: parent
        anchors.margins: root.padding
        spacing: (root.title.length > 0 || root.subtitle.length > 0) ? Theme.spaceMd : 0

        ColumnLayout {
            Layout.fillWidth: true
            visible: root.title.length > 0 || root.subtitle.length > 0
            spacing: Theme.spaceXs

            Text {
                visible: root.title.length > 0
                Layout.fillWidth: true
                text: root.title
                color: Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontLg
                font.weight: Font.DemiBold
                wrapMode: Text.Wrap
            }

            Text {
                visible: root.subtitle.length > 0
                Layout.fillWidth: true
                text: root.subtitle
                color: Theme.fgDescription
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSm
                wrapMode: Text.Wrap
            }
        }

        ColumnLayout {
            id: bodyCol
            Layout.fillWidth: true
            spacing: root.contentSpacing
        }
    }
}
