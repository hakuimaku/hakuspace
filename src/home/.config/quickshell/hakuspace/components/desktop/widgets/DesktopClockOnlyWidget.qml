pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import "../../../services"

Item {
    id: root
    property bool previewMode: false
    property bool hiddenByFullscreen: false
    readonly property date sampleDate: new Date(2026, 11, 25, 10, 10, 24)
    property date displayedDate: sampleDate
    readonly property real minute: displayedDate.getMinutes()
        + (ShellSettingsStore.clockSeconds ? displayedDate.getSeconds() / 60 : 0)

    function syncDate() {
        if (!hiddenByFullscreen)
            displayedDate = previewMode ? sampleDate : Clock.date
    }

    Component.onCompleted: syncDate()
    onPreviewModeChanged: syncDate()
    onHiddenByFullscreenChanged: syncDate()
    Connections {
        target: Clock
        enabled: !root.hiddenByFullscreen && !root.previewMode
        function onDateChanged() { root.displayedDate = Clock.date }
    }

    Item {
        id: dial
        objectName: "analog-dial"
        anchors.centerIn: parent
        width: Math.max(0, Math.min(parent.width, parent.height) - Theme.spaceXs * 2)
        height: width

        Rectangle {
            objectName: "analog-face"
            anchors.centerIn: parent
            width: dial.width * 0.94
            height: width
            radius: width / 2
            antialiasing: true
            color: Qt.tint(Theme.surface, Qt.alpha(Theme.accent, Theme.isLight ? 0.14 : 0.16))
            border.width: Math.max(Theme.spaceXs, Math.round(dial.width * 0.048))
            border.color: Theme.accent
            layer.enabled: !root.hiddenByFullscreen && root.GraphicsInfo.api !== GraphicsInfo.Software
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: Qt.alpha(Theme.shellTransitionBlack, 0.42)
                shadowBlur: 0.72
                shadowVerticalOffset: Theme.spaceXs
                autoPaddingEnabled: true
            }
        }

        Repeater {
            model: 12
            Rectangle {
                required property int index
                readonly property bool cardinal: index % 3 === 0
                readonly property real angle: index * Math.PI / 6
                width: dial.width * (cardinal ? 0.023 : 0.014)
                height: cardinal ? width * 1.65 : width
                x: dial.width * (0.5 + 0.342 * Math.sin(angle)) - width / 2
                y: dial.height * (0.5 - 0.342 * Math.cos(angle)) - height / 2
                rotation: index * 30
                radius: width / 2
                antialiasing: true
                color: cardinal ? Theme.fg : Theme.fgMuted
            }
        }

        Item {
            id: hourHand
            objectName: "hour-hand"
            property real thickness: dial.width * 0.067
            property real reach: dial.width * 0.208
            property real tail: dial.width * 0.038
            property color fill: Theme.fg
            anchors.fill: parent
            rotation: (root.displayedDate.getHours() % 12 + root.minute / 60) * 30

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                y: hourHand.height / 2 - hourHand.reach
                width: Math.max(Theme.borderWidthHairline, hourHand.thickness)
                height: hourHand.reach + hourHand.tail
                color: hourHand.fill
                radius: width / 2
                antialiasing: true
            }
        }
        Item {
            id: minuteHand
            objectName: "minute-hand"
            property real thickness: dial.width * 0.041
            property real reach: dial.width * 0.315
            property real tail: dial.width * 0.046
            property color fill: Theme.accent
            anchors.fill: parent
            rotation: root.minute * 6

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                y: minuteHand.height / 2 - minuteHand.reach
                width: Math.max(Theme.borderWidthHairline, minuteHand.thickness)
                height: minuteHand.reach + minuteHand.tail
                color: minuteHand.fill
                radius: width / 2
                antialiasing: true
            }
        }
        Item {
            id: secondHand
            objectName: "second-hand"
            property real thickness: dial.width * 0.011
            property real reach: dial.width * 0.312
            property real tail: dial.width * 0.115
            property color fill: Theme.accent
            anchors.fill: parent
            visible: ShellSettingsStore.clockSeconds
            rotation: root.displayedDate.getSeconds() * 6

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                y: secondHand.height / 2 - secondHand.reach
                width: Math.max(Theme.borderWidthHairline, secondHand.thickness)
                height: secondHand.reach + secondHand.tail
                color: secondHand.fill
                radius: width / 2
                antialiasing: true
            }
        }

        Rectangle {
            anchors.centerIn: parent
            width: dial.width * 0.069
            height: width
            radius: width / 2
            color: Theme.onAccentColor
            border.width: Theme.borderWidthHairline
            border.color: Theme.accent
            antialiasing: true
        }
    }
}
