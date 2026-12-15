pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.impl as ControlsImpl
import Quickshell
import "../../services"

Loader {
    id: root

    // A running Quickshell can retain old QML enum members across hot reloads.
    required property string scene
    required property real greetingWidth
    property real greetingOffset: 0

    readonly property bool reducedMotion: Quickshell.env("HAKUSPACE_REDUCED_MOTION") === "1"
    property bool idle: true
    readonly property int samplesPerSecond: 20
    property int tick: 0
    readonly property real seconds: tick / samplesPerSecond
    readonly property real breath: (1 - Math.cos(seconds * 2 * Math.PI / 4.48)) / 2

    active: visible && width > 0 && height > 0 && Window.window?.visible === true
    sourceComponent: Item {
        id: stage
        property real progress: 0

        property string firstScene: ""
        property string secondScene: ""
        Component.onCompleted: firstScene = root.scene

        Connections {
            target: root
            function onSceneChanged() {
                if (root.scene === "thinking") thinkingDelay.restart()
                else {
                    thinkingDelay.stop()
                    // Restoring history clears and refills the model in the same event loop turn.
                    Qt.callLater(stage.switchScene)
                }
            }
        }

        Timer {
            id: thinkingDelay
            interval: HAnimation.fast
            onTriggered: stage.switchScene()
        }

        function switchScene() {
            if (!root.active || thinkingDelay.running) return
            // Reverse in place, or coalesce a third pose until a slot becomes free.
            if (firstScene !== root.scene && secondScene !== root.scene) {
                if (transition.running) return
                if (progress === 0) secondScene = root.scene
                else firstScene = root.scene
            }
            const end = firstScene === root.scene ? 0 : 1
            if (transition.running && transition.to === end) return
            transition.stop()
            if (root.reducedMotion || progress === end) {
                progress = end
                releaseHidden()
                return
            }
            transition.to = end
            transition.duration = Math.max(1, Math.round(HAnimation.normal * Math.abs(end - progress)))
            transition.start()
        }

        function releaseHidden() {
            if (progress === 0) secondScene = ""
            else firstScene = ""
        }

        NumberAnimation {
            id: transition
            target: stage
            property: "progress"
            easing.type: Easing.InOutSine
            onFinished: {
                stage.releaseHidden()
                stage.switchScene()
            }
        }

        Repeater {
            model: 2
            delegate: Item {
                id: slot
                required property int index
                readonly property string scene: index === 0 ? stage.firstScene : stage.secondScene
                readonly property real amount: index === 0 ? 1 - stage.progress : stage.progress
                anchors.fill: parent
                transform: Translate { x: Theme.spaceMd * (stage.progress - slot.index) }

                // Only the destination advances the shared clock. Continuous animation
                // schedules swaps at display refresh even for identical integer samples.
                SequentialAnimation {
                    loops: Animation.Infinite
                    running: root.idle && !root.reducedMotion && slot.scene === root.scene
                        && (welcomeLoader.status === Loader.Ready || (characterPose.item as Item)?.visible === true)
                    PauseAnimation { duration: 1000 / root.samplesPerSecond }
                    // All motion periods divide 112 seconds. Stopping preserves the current pose.
                    ScriptAction { script: root.tick = (root.tick + 1) % (112 * root.samplesPerSecond) }
                }

                onSceneChanged: {
                    if (!scene || scene === "welcome") {
                        characterPose.source = ""
                        return
                    }
                    characterPose.setSource("CharacterPose.qml", {
                        pose: scene,
                        seconds: Qt.binding(() => root.seconds),
                        breath: Qt.binding(() => root.breath)
                    })
                }

                Loader {
                    id: welcomeLoader
                    anchors.fill: parent
                    active: slot.scene === "welcome"
                    sourceComponent: welcome
                    opacity: slot.amount
                }

                Loader {
                    id: characterPose
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    width: Math.min(parent.width * 0.35, parent.height * 0.92)
                    opacity: slot.amount
                    layer.enabled: opacity > 0 && opacity < 1
                }
            }
        }
    }

    // Tint at load time so the illustration also works on Qt's software renderer.
    component Artwork: ControlsImpl.ColorImage {
        color: Theme.overlayInk
        fillMode: Image.PreserveAspectFit
        height: width * sourceSize.height / Math.max(1, sourceSize.width)
    }

    Component {
        id: welcome

        Item {
            id: illustration
            readonly property real sideSpace: (width - root.greetingWidth) / 2
            readonly property bool showClouds: height > Theme.fontSize * 18

            Loader {
                id: character
                // The head occupies the right 47% of the SVG at greeting height.
                readonly property real headWidth: width * 0.47
                property bool useFallback: false
                sourceComponent: root.reducedMotion || useFallback ? still : moving
                onLoaded: if ((item as WelcomeCharacter)?.artworkFailed) useFallback = true
                // Apply the fade to the assembled silhouette so hair overlaps stay invisible.
                layer.enabled: illustration.parent?.opacity < 1
                width: Math.min(parent.width * 0.55, parent.height * 1.3)
                height: width * 592 / 868
                anchors.bottom: parent.bottom
                anchors.right: parent.right
                anchors.rightMargin: Math.min(parent.width * 0.12, Math.max(0, illustration.sideSpace - headWidth - Theme.spaceLg))
                readonly property real strength: illustration.sideSpace - root.greetingOffset < headWidth ? 0.08 : 0.16
            }

            Component {
                id: still
                Artwork {
                    source: "assets/background/welcome.svg"
                    opacity: character.strength
                }
            }
            Component {
                id: moving
                WelcomeCharacter {
                    strength: character.strength
                    seconds: root.seconds
                    breath: root.breath
                }
            }

            Artwork {
                source: "assets/background/cloud.svg"
                width: Math.min(parent.width * 0.068, parent.height * 0.16)
                x: parent.width * 0.27 - width / 2 + Theme.spaceSm * Math.sin(root.seconds * 2 * Math.PI / 16)
                y: parent.height * 0.32 - height / 2
                visible: illustration.showClouds
                opacity: 0.14
            }

            Artwork {
                source: "assets/background/cloud.svg"
                width: Math.min(parent.width * 0.083, parent.height * 0.2)
                x: parent.width * 0.46 - width / 2 + Theme.spaceMd * Math.sin(root.seconds * 2 * Math.PI / 22.4)
                y: parent.height * 0.30 - height / 2
                visible: illustration.showClouds
                opacity: 0.14
            }
        }
    }
}
