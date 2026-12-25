pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import "../../../services"

Item {
    id: root
    property bool previewMode: false
    property bool hiddenByFullscreen: false
    readonly property bool active: !previewMode && !hiddenByFullscreen
    property bool ready: false
    property bool subscribed: false
    readonly property int barCount: 32
    readonly property var wave: hiddenByFullscreen ? [] : previewMode
        ? [0.18, 0.32, 0.50, 0.39, 0.65, 0.94, 0.83, 0.60, 0.72, 0.49, 0.28, 0.15]
        : Cava.levels

    function syncSubscription() {
        if (!ready || active === subscribed)
            return
        subscribed = active
        if (subscribed)
            Cava.acquireDashboard()
        else
            Cava.releaseDashboard()
    }

    onActiveChanged: syncSubscription()
    Component.onCompleted: {
        ready = true
        syncSubscription()
    }
    Component.onDestruction: {
        if (subscribed) {
            subscribed = false
            Cava.releaseDashboard()
        }
    }

    function levelAt(index) {
        if (!wave.length)
            return 0
        const position = index * (wave.length - 1) / (barCount - 1)
        const left = Math.floor(position)
        const mix = position - left
        return wave[left] * (1 - mix) + wave[Math.ceil(position)] * mix
    }

    Row {
        id: bars
        objectName: "cava-wave"
        visible: !root.hiddenByFullscreen
        anchors {
            top: parent.top
            left: parent.left
            right: parent.right
            margins: Theme.spaceSm
        }
        height: Math.max(0, root.height - Theme.spaceSm * 2) * 0.73
        spacing: Math.max(0, Math.min(Theme.spaceXs, width / (root.barCount * 2)))
        layer.enabled: !root.hiddenByFullscreen && root.GraphicsInfo.api !== GraphicsInfo.Software
        layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: Qt.alpha(Theme.shellTransitionBlack, Theme.isLight ? 0.38 : 0.36)
            shadowBlur: 0.60
            shadowVerticalOffset: Theme.spaceXs / 2
            autoPaddingEnabled: true
        }

        Repeater {
            model: root.barCount

            Rectangle {
                id: bar
                required property int index
                objectName: "cava-wave-bar-" + index
                width: Math.max(0, (bars.width - bars.spacing * (root.barCount - 1)) / root.barCount)
                height: Math.min(bars.height, Math.max(width, bars.height * root.levelAt(index)))
                anchors.bottom: bars.bottom
                radius: Theme.borderWidthHairline
                topLeftRadius: width / 2
                topRightRadius: width / 2
                antialiasing: true
                color: Theme.isLight ? Theme.surface : Theme.accent
                Behavior on height {
                    enabled: root.active
                    NumberAnimation {
                        duration: HAnimation.fast
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: HAnimation.effectsCurve
                    }
                }

                // Share the animated height while keeping the reflection outside the shadow layer.
                Rectangle {
                    parent: reflections
                    objectName: "cava-wave-reflection-" + bar.index
                    x: bar.x
                    anchors.top: parent.top
                    width: bar.width
                    height: Math.min(reflections.height, bar.height * 0.35)
                    radius: bar.radius
                    bottomLeftRadius: bar.topLeftRadius
                    bottomRightRadius: bar.topRightRadius
                    antialiasing: true
                    color: Theme.isLight ? Theme.accent : Qt.tint(Theme.surface, Qt.alpha(Theme.accent, 0.38))
                }
            }
        }
    }

    Item {
        id: reflections
        objectName: "cava-wave-reflections"
        visible: bars.visible
        anchors {
            top: bars.bottom
            topMargin: Theme.spaceXs / 3
            left: bars.left
            right: bars.right
        }
        height: Math.max(0, root.height - y - Theme.spaceSm)
    }
}
