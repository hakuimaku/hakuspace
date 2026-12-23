pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Shapes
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
    readonly property bool isPlaying: previewMode || (active && Media.playing)
    readonly property real progress: previewMode ? 0.42 : active && Media.length > 0 ? Math.max(0, Math.min(1, Media.position / Media.length)) : 0
    readonly property bool hasDuration: previewMode || Media.length > 0
    property bool durationTimedOut: false
    readonly property string trackIdentity: Media.available ? (Media.title + "|" + Media.artist + "|" + Media.album) : ""
    readonly property bool durationLoading: active && Media.available && !hasDuration && !durationTimedOut
    function resetDurationTimeout() {
        durationTimedOut = false;
        if (active && Media.available && !hasDuration)
            durationLoadTimer.restart();
        else
            durationLoadTimer.stop();
    }
    onTrackIdentityChanged: resetDurationTimeout()
    onHasDurationChanged: {
        if (hasDuration) {
            durationLoadTimer.stop();
            durationTimedOut = false;
        } else {
            resetDurationTimeout();
        }
    }
    onActiveChanged: {
        syncSubscription();
        resetDurationTimeout();
    }
    Component.onCompleted: {
        ready = true;
        syncSubscription();
        resetDurationTimeout();
    }
    Component.onDestruction: {
        durationLoadTimer.stop();
        if (subscribed) {
            subscribed = false;
            Media.releasePosition();
        }
    }
    Timer {
        id: durationLoadTimer
        interval: 4000
        onTriggered: {
            if (!root.hasDuration)
                root.durationTimedOut = true;
        }
    }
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
                visible: !(root.active && Media.artUrl.length > 0 && cover.status === Image.Ready)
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
                layer.enabled: true
            }
            Rectangle {
                id: artMask
                anchors.fill: parent
                radius: artwork.radius
                color: "white"
                layer.enabled: true
                visible: false
            }
            MultiEffect {
                anchors.fill: parent
                source: cover
                visible: root.active && Media.artUrl.length > 0 && cover.status === Image.Ready
                maskEnabled: true
                maskSource: artMask
                maskThresholdMin: 0.5
                maskSpreadAtMin: 0.025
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
                id: track
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: Math.max(Theme.spaceMd, 20)
                readonly property bool determinate: root.hasDuration
                readonly property bool loading: root.durationLoading
                property real animatedProgress: root.progress
                readonly property real activeX: width * animatedProgress
                readonly property real wavelength: 22
                readonly property real amplitude: 3.2
                readonly property real thumbGap: 5
                // Geometry depends on layout alone; playback translates the cached path.
                readonly property string wavePath: {
                    let path = "M 0 0";
                    const count = Math.ceil((width + wavelength * 2) / wavelength);
                    const controlY = amplitude * 4 / 3;
                    for (let i = 0; i < count; ++i) {
                        path += " c " + wavelength / 6 + " " + (-controlY)
                            + " " + wavelength / 3 + " " + (-controlY)
                            + " " + wavelength / 2 + " 0"
                            + " c " + wavelength / 6 + " " + controlY
                            + " " + wavelength / 3 + " " + controlY
                            + " " + wavelength / 2 + " 0";
                    }
                    return path;
                }
                Behavior on animatedProgress {
                    enabled: root.active
                    NumberAnimation {
                        duration: HAnimation.fast
                        easing.type: Easing.OutQuad
                    }
                }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    x: track.determinate ? Math.min(track.width, track.activeX + track.thumbGap) : 0
                    width: Math.max(0, track.width - x)
                    height: 4
                    radius: 2
                    color: Qt.alpha(Theme.accent, Theme.isLight ? 0.16 : 0.22)
                }
                Item {
                    id: loadingTrack
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width
                    height: 4
                    visible: track.loading
                    clip: true
                    Rectangle {
                        id: loadingPulse
                        width: Math.max(24, parent.width * 0.34)
                        height: parent.height
                        radius: 2
                        color: Qt.alpha(Theme.accent, 0.72)
                        SequentialAnimation on x {
                            running: root.active && track.loading && loadingTrack.width > 0
                            loops: Animation.Infinite
                            NumberAnimation {
                                from: -loadingPulse.width
                                to: loadingTrack.width
                                duration: 1400
                                easing.type: Easing.InOutCubic
                            }
                        }
                    }
                }
                Item {
                    id: activeClip
                    width: track.determinate ? track.activeX : 0
                    height: parent.height
                    visible: track.determinate
                    clip: true
                    Item {
                        width: Math.max(0, activeClip.width - track.thumbGap)
                        height: parent.height
                        clip: true
                        Shape {
                            id: wave
                            width: track.width + track.wavelength * 2
                            height: parent.height
                            preferredRendererType: Shape.CurveRenderer
                            opacity: root.isPlaying ? 1 : 0
                            Behavior on opacity {
                                enabled: root.active
                                NumberAnimation { duration: HAnimation.fast }
                            }
                            ShapePath {
                                fillColor: "transparent"
                                strokeColor: Theme.accent
                                strokeWidth: 4.5
                                capStyle: ShapePath.RoundCap
                                joinStyle: ShapePath.RoundJoin
                                PathSvg { path: track.wavePath }
                            }
                            y: height / 2
                            NumberAnimation on x {
                                from: 0
                                to: -track.wavelength
                                duration: 1800
                                loops: Animation.Infinite
                                running: root.active && root.isPlaying && track.determinate && activeClip.width > 2
                            }
                        }
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width
                            height: 4
                            radius: 2
                            color: Theme.accent
                            opacity: !root.isPlaying ? 1 : 0
                            Behavior on opacity {
                                enabled: root.active
                                NumberAnimation { duration: HAnimation.fast }
                            }
                        }
                    }
                }
                Rectangle {
                    visible: track.determinate
                    width: 4
                    height: 14
                    radius: 2
                    color: Theme.accent
                    anchors.verticalCenter: parent.verticalCenter
                    x: Math.max(0, Math.min(parent.width - width, track.activeX - width / 2))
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
                visible: root.previewMode || Media.length > 0 || Media.position > 0
                Text {
                    text: root.previewMode ? "01:32" : Media.formatTime(Media.position)
                    color: Theme.fgMuted
                    font { family: Theme.fontFamily; pixelSize: Theme.fontXs }
                }
                Item { Layout.fillWidth: true }
                Text {
                    text: root.previewMode ? "03:40" : Media.length > 0 ? Media.formatTime(Media.length) : "--:--"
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
