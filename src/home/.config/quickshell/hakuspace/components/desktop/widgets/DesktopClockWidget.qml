import QtQuick
import "../../../services"

Item {
    id: root
    property bool hiddenByFullscreen: false
    property date displayedDate: Clock.date
    Connections {
        target: Clock
        function onDateChanged() { if (!root.hiddenByFullscreen) root.displayedDate = Clock.date }
    }
    onHiddenByFullscreenChanged: if (!hiddenByFullscreen) displayedDate = Clock.date
    Column {
        anchors.centerIn: parent
        width: parent.width
        spacing: Theme.spaceXs
        Text {
            width: parent.width
            height: Math.max(0, root.height - details.implicitHeight - Theme.spaceMd)
            text: Qt.formatDateTime(root.displayedDate, ShellSettingsStore.clock24h ? "HH:mm" : "hh:mm")
            color: Theme.fg
            font { family: Theme.fontFamily; pixelSize: Theme.fontSize * 5; weight: Font.Bold }
            fontSizeMode: Text.Fit
            minimumPixelSize: Theme.fontXs
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
        Column {
            id: details
            width: parent.width
            spacing: Theme.spaceXs
            Rectangle { width: parent.width; height: 1; color: Theme.borderSubtle }
            Text {
                width: parent.width
                text: Qt.formatDateTime(root.displayedDate, "ddd · dd MMM")
                    + (ShellSettingsStore.clock24h ? "" : " · " + Qt.formatDateTime(root.displayedDate, "AP"))
                    + (ShellSettingsStore.clockSeconds ? " · " + Qt.formatDateTime(root.displayedDate, "ss") : "")
                color: Theme.fgMuted
                font { family: Theme.fontFamily; pixelSize: Theme.fontXs; weight: Font.Medium }
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignHCenter
            }
            Rectangle {
                visible: ShellSettingsStore.clockSeconds
                width: parent.width; height: 2; radius: height / 2
                color: Theme.surfaceControl
                Rectangle {
                    width: parent.width * (root.displayedDate.getSeconds() + 1) / 60
                    height: parent.height; radius: parent.radius
                    color: Theme.accent
                }
            }
        }
    }
}
