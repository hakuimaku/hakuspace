pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../../services"
import "../../../config/UiCatalog.js" as UiCatalog

Item {
    id: root
    property bool previewMode: false
    property bool hiddenByFullscreen: false
    readonly property bool active: !previewMode && !hiddenByFullscreen
    property bool ready: false
    property bool subscribed: false
    function syncSubscription() {
        if (!ready || active === subscribed)
            return;
        subscribed = active;
        if (subscribed)
            Cava.acquireDashboard();
        else
            Cava.releaseDashboard();
    }
    onActiveChanged: syncSubscription()
    Component.onCompleted: {
        ready = true;
        syncSubscription();
    }
    Component.onDestruction: {
        if (subscribed) {
            subscribed = false;
            Cava.releaseDashboard();
        }
    }
    readonly property var wave: previewMode ? [0.25, 0.45, 0.72, 0.58, 0.88, 0.96, 0.82, 0.64, 0.76, 0.50, 0.34, 0.22] : active ? Cava.levels : []
    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.spaceSm
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: Theme.compactControlHeight
            radius: height / 2
            color: Qt.alpha(Theme.accent, Theme.isLight ? 0.12 : 0.16)
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.spaceMd
                anchors.rightMargin: Theme.spaceMd
                spacing: Theme.spaceSm
                Text {
                    text: UiCatalog.icons.music
                    color: Theme.accent
                    font.family: Theme.iconFontFamily
                    font.pixelSize: Theme.iconSm
                }
                Text {
                    Layout.fillWidth: true
                    text: root.previewMode ? "Ambient Wave" : Media.playing ? (Media.title || "Visualizer") : "Idle"
                    color: Theme.fg
                    elide: Text.ElideRight
                    font {
                        family: Theme.fontFamily
                        pixelSize: Theme.fontSm
                        weight: Font.Bold
                    }
                }
            }
        }
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radius
            color: Qt.alpha(Theme.accent, Theme.isLight ? 0.07 : 0.09)
            Row {
                id: bars
                anchors.fill: parent
                anchors.margins: Theme.spaceMd
                spacing: Theme.spaceXs
                Repeater {
                    model: 12
                    Rectangle {
                        required property int index
                        width: Math.max(0, (bars.width - bars.spacing * 11) / 12)
                        height: Math.max(0, Math.min(bars.height, Math.max(width, bars.height * Math.max(0, Math.min(1, root.wave[index] || 0)))))
                        anchors.verticalCenter: parent.verticalCenter
                        radius: width / 2
                        color: Theme.accent
                        opacity: 1 - Math.abs(index - 5.5) * 0.065
                        Behavior on height {
                            enabled: root.active
                            NumberAnimation {
                                duration: 80
                                easing.type: Easing.OutQuad
                            }
                        }
                    }
                }
            }
        }
    }
}
