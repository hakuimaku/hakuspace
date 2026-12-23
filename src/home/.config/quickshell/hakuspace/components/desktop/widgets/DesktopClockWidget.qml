pragma ComponentBehavior: Bound
import QtQuick
import "../../../services"

Item {
    id: root
    property bool previewMode: false
    property bool hiddenByFullscreen: false
    readonly property bool motionEnabled: !previewMode && !hiddenByFullscreen
    onMotionEnabledChanged: if (!motionEnabled) {
        timePulse.stop();
        timeText.opacity = 1;
        timeText.scale = 1;
    }
    property date displayedDate: Clock.date
    Connections {
        target: Clock
        function onDateChanged() {
            if (!root.hiddenByFullscreen)
                root.displayedDate = Clock.date;
        }
    }
    onHiddenByFullscreenChanged: if (!hiddenByFullscreen)
        displayedDate = Clock.date
    ParallelAnimation {
        id: timePulse
        NumberAnimation {
            target: timeText
            property: "opacity"
            from: 0.65
            to: 1
            duration: HAnimation.fast
        }
        NumberAnimation {
            target: timeText
            property: "scale"
            from: 0.97
            to: 1
            duration: HAnimation.fast
            easing.type: Easing.OutCubic
        }
    }
    Column {
        anchors.centerIn: parent
        width: parent.width
        spacing: Theme.spaceSm
        Column {
            id: timeText
            width: parent.width
            height: Math.max(0, root.height - details.implicitHeight - Theme.spaceSm)
            property string tick: Qt.formatDateTime(root.displayedDate, "hh:mm")
            onTickChanged: if (root.motionEnabled)
                timePulse.restart()
            spacing: -Theme.spaceSm
            Repeater {
                model: 2
                Text {
                    required property int index
                    width: timeText.width
                    height: (timeText.height + Theme.spaceSm) / 2
                    text: Qt.formatDateTime(root.displayedDate, index === 0 ? (ShellSettingsStore.clock24h ? "HH" : "hh") : "mm")
                    color: index === 0 ? Theme.fg : Theme.accent
                    font {
                        family: Theme.fontFamily
                        pixelSize: Theme.fontSize * 6
                        weight: Font.Bold
                    }
                    fontSizeMode: Text.Fit
                    minimumPixelSize: Theme.fontXs
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
            }
        }
        Column {
            id: details
            width: parent.width
            spacing: Theme.spaceSm
            Rectangle {
                width: parent.width
                height: dateLabel.implicitHeight + Theme.spaceXs * 2
                radius: height / 2
                color: Qt.alpha(Theme.accent, Theme.isLight ? 0.12 : 0.16)
                Text {
                    id: dateLabel
                    anchors.centerIn: parent
                    width: parent.width - Theme.spaceSm * 2
                    text: Qt.formatDateTime(root.displayedDate, "ddd · dd MMM") + (ShellSettingsStore.clock24h ? "" : " · " + Qt.formatDateTime(root.displayedDate, "AP")) + (ShellSettingsStore.clockSeconds ? " · " + Qt.formatDateTime(root.displayedDate, "ss") : "")
                    color: Theme.fgMuted
                    font {
                        family: Theme.fontFamily
                        pixelSize: Theme.fontXs
                        weight: Font.Medium
                    }
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignHCenter
                }
            }
            Rectangle {
                visible: ShellSettingsStore.clockSeconds
                width: parent.width
                height: 2
                radius: height / 2
                color: Theme.surfaceControl
                Rectangle {
                    width: parent.width * (root.displayedDate.getSeconds() + 1) / 60
                    height: parent.height
                    radius: parent.radius
                    color: Theme.accent
                    Behavior on width {
                        enabled: root.motionEnabled
                        NumberAnimation {
                            duration: HAnimation.fast
                            easing.type: Easing.OutCubic
                        }
                    }
                }
            }
        }
    }
}
