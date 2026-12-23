pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../../services"
import "../../../config/UiCatalog.js" as UiCatalog
import "../../ui" as UI

Item {
    id: root
    property bool hiddenByFullscreen: false
    property var widgetConfig: ({})
    property int monthOffset: 0
    property date today: Clock.date
    readonly property date month: new Date(today.getFullYear(), today.getMonth() + monthOffset, 1)
    readonly property int firstDay: (month.getDay() + 6) % 7
    Component.onCompleted: monthOffset = widgetConfig.monthOffset || 0
    Connections {
        target: Clock
        function onDateChanged() {
            if (!root.hiddenByFullscreen && Qt.formatDateTime(root.today, "yyyy-MM-dd") !== Qt.formatDateTime(Clock.date, "yyyy-MM-dd")) root.today = Clock.date
        }
    }
    onHiddenByFullscreenChanged: if (!hiddenByFullscreen) today = Clock.date
    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.spaceXs
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spaceXs
            Text {
                Layout.fillWidth: true
                text: Qt.formatDateTime(root.month, "MMMM yyyy")
                color: Theme.fg
                font { family: Theme.fontFamily; pixelSize: Theme.fontMd; weight: Font.Bold }
                elide: Text.ElideRight
            }
            UI.Button { size: "sm"; variant: "ghost"; icon: UiCatalog.icons.caretLeft; tooltip: "Previous month"; hoverScaleDelta: 0.05; onClicked: root.monthOffset-- }
            UI.Button { size: "sm"; variant: "ghost"; text: "Today"; hoverScaleDelta: 0.05; onClicked: root.monthOffset = 0 }
            UI.Button { size: "sm"; variant: "ghost"; icon: UiCatalog.icons.caretRight; tooltip: "Next month"; hoverScaleDelta: 0.05; onClicked: root.monthOffset++ }
        }
        GridLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            columns: 7
            rowSpacing: 0
            columnSpacing: 0
            Repeater {
                model: ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]
                Text {
                    required property string modelData
                    Layout.fillWidth: true
                    Layout.preferredHeight: Theme.compactControlHeight
                    Layout.preferredWidth: 1
                    text: modelData.toUpperCase()
                    color: Theme.fgMuted
                    font { family: Theme.fontFamily; pixelSize: Theme.fontXs; weight: Font.Medium }
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
            }
            Repeater {
                model: 42
                Item {
                    id: dayCell
                    required property int index
                    readonly property date date: new Date(root.month.getFullYear(), root.month.getMonth(), 1 - root.firstDay + index)
                    readonly property bool isToday: date.getFullYear() === root.today.getFullYear() && date.getMonth() === root.today.getMonth() && date.getDate() === root.today.getDate()
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 1
                    Rectangle {
                        anchors.centerIn: parent
                        width: Math.min(parent.width, parent.height, Theme.controlHeight)
                        height: width
                        radius: Theme.largeRadius
                        color: dayCell.isToday ? Theme.accent : "transparent"
                    }
                    Text {
                        anchors.fill: parent
                        text: dayCell.date.getDate()
                        color: dayCell.isToday ? Theme.onAccentColor : dayCell.date.getMonth() === root.month.getMonth() ? Theme.fg : Qt.alpha(Theme.fgMuted, 0.42)
                        font { family: Theme.fontFamily; pixelSize: Theme.fontSm; weight: dayCell.isToday ? Font.Bold : Font.Normal }
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                }
            }
        }
    }
}
