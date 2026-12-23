pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../../services"
import "../../../config/UiCatalog.js" as UiCatalog
import "../../ui" as UI

Item {
    id: root
    property bool previewMode: false
    property bool hiddenByFullscreen: false
    readonly property bool motionEnabled: !previewMode && !hiddenByFullscreen
    property real monthReveal: 1
    property int monthDirection: 1
    property Translate monthSlide: Translate {
        x: root.monthDirection * Theme.spaceLg * (1 - root.monthReveal)
    }
    function showMonth(offset) {
        if (offset === monthOffset)
            return;
        monthDirection = offset < monthOffset ? -1 : 1;
        monthOffset = offset;
        if (motionEnabled)
            monthAnimation.restart();
    }
    onMotionEnabledChanged: if (!motionEnabled) {
        monthAnimation.stop();
        monthReveal = 1;
    }
    NumberAnimation {
        id: monthAnimation
        target: root
        property: "monthReveal"
        from: 0
        to: 1
        duration: HAnimation.fast
        easing.type: Easing.BezierSpline
        easing.bezierCurve: HAnimation.spatialCurve
    }
    property var widgetConfig: ({})
    property int monthOffset: 0
    property date today: Clock.date
    readonly property date month: new Date(today.getFullYear(), today.getMonth() + monthOffset, 1)
    readonly property int firstDay: (month.getDay() + 6) % 7
    Component.onCompleted: monthOffset = widgetConfig.monthOffset || 0
    Connections {
        target: Clock
        function onDateChanged() {
            if (!root.hiddenByFullscreen && Qt.formatDateTime(root.today, "yyyy-MM-dd") !== Qt.formatDateTime(Clock.date, "yyyy-MM-dd"))
                root.today = Clock.date;
        }
    }
    onHiddenByFullscreenChanged: if (!hiddenByFullscreen)
        today = Clock.date
    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.spaceMd
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spaceXs
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: Theme.compactControlHeight
                radius: height / 2
                color: Qt.alpha(Theme.accent, Theme.isLight ? 0.12 : 0.16)
                Text {
                    anchors.fill: parent
                    anchors.margins: Theme.spaceXs
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: Qt.formatDateTime(root.month, "MMMM yyyy")
                    color: Theme.fg
                    font {
                        family: Theme.fontFamily
                        pixelSize: Theme.fontMd
                        weight: Font.Bold
                    }
                    elide: Text.ElideRight
                }
            }
            UI.Button {
                interactive: !root.previewMode && !root.hiddenByFullscreen
                reducedMotion: !root.motionEnabled
                size: "sm"
                radius: height / 2
                variant: "tonal"
                icon: UiCatalog.icons.caretLeft
                tooltip: "Previous month"
                hoverScaleDelta: 0.05
                onClicked: root.showMonth(root.monthOffset - 1)
            }
            UI.Button {
                interactive: !root.previewMode && !root.hiddenByFullscreen
                reducedMotion: !root.motionEnabled
                size: "sm"
                radius: height / 2
                variant: "tonal"
                text: "Today"
                hoverScaleDelta: 0.05
                onClicked: root.showMonth(0)
            }
            UI.Button {
                interactive: !root.previewMode && !root.hiddenByFullscreen
                reducedMotion: !root.motionEnabled
                size: "sm"
                radius: height / 2
                variant: "tonal"
                icon: UiCatalog.icons.caretRight
                tooltip: "Next month"
                hoverScaleDelta: 0.05
                onClicked: root.showMonth(root.monthOffset + 1)
            }
        }
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            GridLayout {
                anchors.fill: parent
                opacity: root.monthReveal
                transform: root.monthSlide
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
                        font {
                            family: Theme.fontFamily
                            pixelSize: Theme.fontXs
                            weight: Font.Medium
                        }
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
                            radius: width / 2
                            color: dayCell.isToday ? Theme.accent : Qt.alpha(Theme.accent, 0)
                            scale: dayCell.isToday ? 1 : 0.9
                            Behavior on color {
                                enabled: root.motionEnabled
                                ColorAnimation {
                                    duration: HAnimation.fast
                                }
                            }
                            Behavior on scale {
                                enabled: root.motionEnabled
                                NumberAnimation {
                                    duration: HAnimation.fast
                                    easing.type: Easing.OutCubic
                                }
                            }
                        }
                        Text {
                            anchors.fill: parent
                            text: dayCell.date.getDate()
                            color: dayCell.isToday ? Theme.onAccentColor : dayCell.date.getMonth() === root.month.getMonth() ? Theme.fg : Qt.alpha(Theme.fgMuted, 0.42)
                            font {
                                family: Theme.fontFamily
                                pixelSize: Theme.fontSm
                                weight: dayCell.isToday ? Font.Bold : Font.Normal
                            }
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                    }
                }
            }
        }
    }
}
