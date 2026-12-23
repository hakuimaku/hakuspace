pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import "../../../services"
import "../../../config/UiCatalog.js" as UiCatalog
import "../../ui" as UI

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
            Media.acquirePosition();
        else
            Media.releasePosition();
    }
    onActiveChanged: syncSubscription()
    Component.onCompleted: {
        ready = true;
        syncSubscription();
    }
    Component.onDestruction: {
        if (subscribed) {
            subscribed = false;
            Media.releasePosition();
        }
    }
    readonly property bool isPlaying: previewMode || (active && Media.playing)
    readonly property real progress: previewMode ? 0.42 : active && Media.length > 0 ? Math.max(0, Math.min(1, Media.position / Media.length)) : 0
    RowLayout {
        anchors.fill: parent
        spacing: Theme.spaceMd
        Rectangle {
            id: artwork
            Layout.preferredWidth: Math.max(0, Math.min(root.height, root.width * 0.36))
            Layout.preferredHeight: width
            Layout.alignment: Qt.AlignVCenter
            radius: Theme.radius
            color: Qt.alpha(Theme.accent, Theme.isLight ? 0.12 : 0.16)
            Text {
                anchors.centerIn: parent
                text: UiCatalog.icons.music
                color: Theme.accent
                font.family: Theme.iconFontFamily
                font.pixelSize: Theme.iconLg * 2
            }
            Image {
                id: cover
                anchors.fill: parent
                source: root.active ? Media.artUrl : ""
                asynchronous: true
                cache: false
                sourceSize: Qt.size(Math.max(1, Math.min(512, Math.ceil(artwork.width * 2))), Math.max(1, Math.min(512, Math.ceil(artwork.height * 2))))
                fillMode: Image.PreserveAspectCrop
                visible: false
            }
            Rectangle {
                id: artMask
                anchors.fill: parent
                radius: artwork.radius
                color: Theme.fg
                layer.enabled: true
                visible: false
            }
            MultiEffect {
                anchors.fill: parent
                source: cover
                visible: cover.status === Image.Ready
                maskEnabled: true
                maskSource: artMask
            }
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Theme.spaceXs
            Text {
                Layout.fillWidth: true
                text: root.previewMode ? "Starlight Drift" : Media.title || "Nothing Playing"
                color: Theme.fg
                font {
                    family: Theme.fontFamily
                    pixelSize: Theme.fontMd
                    weight: Font.Bold
                }
                elide: Text.ElideRight
            }
            Text {
                Layout.fillWidth: true
                text: root.previewMode ? "Hikai Radio" : Media.artist || "Media"
                color: Theme.fgMuted
                font {
                    family: Theme.fontFamily
                    pixelSize: Theme.fontSm
                }
                elide: Text.ElideRight
            }
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: Theme.spaceMd
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width
                    height: Theme.spaceXs
                    radius: height / 2
                    color: Qt.alpha(Theme.accent, Theme.isLight ? 0.12 : 0.16)
                    Rectangle {
                        width: parent.width * root.progress
                        height: parent.height
                        radius: height / 2
                        color: Theme.accent
                        Behavior on width {
                            enabled: root.active
                            NumberAnimation {
                                duration: HAnimation.fast
                                easing.type: Easing.OutQuad
                            }
                        }
                    }
                }
                Accessible.role: Accessible.Slider
                Accessible.name: "Playback position"
                Accessible.onIncreaseAction: if (root.active && Media.canSeek)
                    Media.seekTo(Media.position + 5)
                Accessible.onDecreaseAction: if (root.active && Media.canSeek)
                    Media.seekTo(Media.position - 5)
                MouseArea {
                    anchors.fill: parent
                    enabled: root.active && Media.canSeek && width > 0
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: mouse => Media.seekTo(mouse.x / width * Media.length)
                }
            }
            RowLayout {
                Layout.fillWidth: true
                visible: root.previewMode || Media.length > 0
                Text {
                    text: root.previewMode ? "01:32" : Media.formatTime(Media.position)
                    color: Theme.fgMuted
                    font { family: Theme.fontFamily; pixelSize: Theme.fontXs }
                }
                Item { Layout.fillWidth: true }
                Text {
                    text: root.previewMode ? "03:40" : Media.formatTime(Media.length)
                    color: Theme.fgMuted
                    font { family: Theme.fontFamily; pixelSize: Theme.fontXs }
                }
            }
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                spacing: Theme.spaceSm
                UI.Button {
                    icon: UiCatalog.icons.previous
                    tooltip: "Previous track"
                    interactive: root.active
                    reducedMotion: !root.active
                    enabled: root.previewMode || root.active && Media.canGoPrevious
                    radius: height / 2
                    hoverScaleDelta: 0.05
                    onClicked: Media.previous()
                }
                UI.Button {
                    icon: root.isPlaying ? UiCatalog.icons.pause : UiCatalog.icons.play
                    tooltip: root.isPlaying ? "Pause" : "Play"
                    interactive: root.active
                    reducedMotion: !root.active
                    enabled: root.previewMode || root.active && Media.canTogglePlaying
                    implicitHeight: Math.max(Theme.comfortableControlHeight, Theme.radius * 2 + Theme.spaceMd)
                    implicitWidth: implicitHeight
                    variant: "accent"
                    radius: root.isPlaying ? Theme.radius : height / 2
                    hoverScaleDelta: 0.05
                    Behavior on radius {
                        enabled: root.active
                        NumberAnimation {
                            duration: HAnimation.fast
                            easing.type: Easing.OutCubic
                        }
                    }
                    onClicked: Media.togglePlaying()
                }
                UI.Button {
                    icon: UiCatalog.icons.next
                    tooltip: "Next track"
                    interactive: root.active
                    reducedMotion: !root.active
                    enabled: root.previewMode || root.active && Media.canGoNext
                    radius: height / 2
                    hoverScaleDelta: 0.05
                    onClicked: Media.next()
                }
            }
        }
    }
}
