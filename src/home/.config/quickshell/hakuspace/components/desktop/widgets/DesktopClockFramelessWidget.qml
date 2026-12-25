pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import "../../../services"

Item {
    id: root
    property bool previewMode: false
    property bool hiddenByFullscreen: false
    readonly property date sampleDate: new Date(2026, 11, 25, 10, 8, 24)
    property date displayedDate: sampleDate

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

    Column {
        id: clockText
        objectName: "clock-text"
        readonly property color outlineColor: Qt.alpha(Theme.shellTransitionBlack, Theme.isLight ? 0.22 : 0.24)
        anchors.centerIn: parent
        width: Math.max(timeRow.implicitWidth, metadata.implicitWidth)
        height: implicitHeight
        spacing: Theme.spaceXs
        scale: Math.max(0, Math.min(1,
            (root.width - Theme.spaceSm * 2) / Math.max(1, width),
            (root.height - Theme.spaceSm * 2) / Math.max(1, height)))
        layer.enabled: !root.hiddenByFullscreen && root.GraphicsInfo.api !== GraphicsInfo.Software
        layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: Qt.alpha(Theme.shellTransitionBlack, Theme.isLight ? 0.42 : 0.48)
            shadowBlur: 0.64
            shadowVerticalOffset: Theme.spaceXs / 2
            autoPaddingEnabled: true
        }

        Row {
            id: timeRow
            anchors.horizontalCenter: parent.horizontalCenter
            height: Math.max(hours.implicitHeight, minutes.implicitHeight)
            spacing: Theme.spaceXs

            Text {
                id: hours
                objectName: "clock-hours"
                anchors.verticalCenter: parent.verticalCenter
                text: ShellSettingsStore.clock24h ? Qt.formatDateTime(root.displayedDate, "HH")
                    : String(root.displayedDate.getHours() % 12 || 12).padStart(2, "0")
                color: Theme.isLight ? Theme.surface : Theme.fg
                textFormat: Text.PlainText
                style: Text.Outline
                styleColor: clockText.outlineColor
                font.family: Theme.fontFamily
                font.pixelSize: Math.round(Theme.fontSize * 5.8)
                font.weight: Font.Black
                font.letterSpacing: -Theme.borderWidthHairline * 2
                font.features: ({ "tnum": 1 })
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.spaceSm

                Repeater {
                    model: 2
                    Rectangle {
                        width: Theme.spaceXs
                        height: width
                        radius: width / 2
                        color: Theme.isLight ? Theme.surface : Qt.alpha(Theme.accent, 0.72)
                    }
                }
            }
            Text {
                id: minutes
                objectName: "clock-minutes"
                anchors.baseline: hours.baseline
                text: Qt.formatDateTime(root.displayedDate, "mm")
                color: Theme.isLight ? Theme.surface : Theme.accent
                textFormat: Text.PlainText
                style: Text.Outline
                styleColor: clockText.outlineColor
                font.family: Theme.fontFamily
                font.pixelSize: Math.round(Theme.fontSize * 5.2)
                font.weight: Font.Bold
                font.letterSpacing: -Theme.borderWidthHairline * 2
                font.features: ({ "tnum": 1 })
            }
        }
        Item {
            id: metadata
            width: parent.width
            implicitWidth: dateGroup.implicitWidth + (details.implicitWidth ? Theme.spaceMd + details.implicitWidth : 0)
            height: dateGroup.implicitHeight

            Row {
                id: dateGroup
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.spaceXs

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.spaceMd
                    height: Theme.borderWidthHairline * 3
                    radius: height / 2
                    color: Theme.isLight ? Theme.surface : Theme.accent
                }
                Text {
                    text: Qt.formatDateTime(root.displayedDate, "ddd, d MMM")
                    color: Theme.isLight ? Theme.surface : Theme.fg
                    textFormat: Text.PlainText
                    style: Text.Outline
                    styleColor: clockText.outlineColor
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSm
                    font.weight: Font.DemiBold
                }
            }
            Row {
                id: details
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.spaceSm

                Text {
                    objectName: "clock-seconds"
                    visible: ShellSettingsStore.clockSeconds
                    text: Qt.formatDateTime(root.displayedDate, "ss")
                    color: Theme.isLight ? Theme.surface : Theme.fg
                    textFormat: Text.PlainText
                    style: Text.Outline
                    styleColor: clockText.outlineColor
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSm
                    font.weight: Font.Bold
                    font.features: ({ "tnum": 1 })
                }
                Text {
                    objectName: "clock-period"
                    visible: !ShellSettingsStore.clock24h
                    text: Qt.formatDateTime(root.displayedDate, "AP")
                    color: Theme.isLight ? Theme.surface : Theme.fg
                    textFormat: Text.PlainText
                    style: Text.Outline
                    styleColor: clockText.outlineColor
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSm
                    font.weight: Font.DemiBold
                }
            }
        }
    }
}
