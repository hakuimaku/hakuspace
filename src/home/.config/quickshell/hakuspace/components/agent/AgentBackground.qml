pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.impl as ControlsImpl
import "../../services"

Loader {
    id: root

    enum Scene { Welcome, Conversation }
    required property int scene
    required property real greetingWidth

    active: visible && width > 0 && height > 0
    sourceComponent: scene === AgentBackground.Welcome ? welcome : null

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

            Artwork {
                // The head occupies the right 47% of the SVG at greeting height.
                readonly property real headWidth: width * 0.47
                source: "assets/background/welcome.svg"
                width: Math.min(parent.width * 0.55, parent.height * 1.3)
                anchors.bottom: parent.bottom
                anchors.right: parent.right
                anchors.rightMargin: Math.min(parent.width * 0.12, Math.max(0, illustration.sideSpace - headWidth - Theme.spaceLg))
                opacity: illustration.sideSpace < headWidth ? 0.08 : 0.16
            }

            Artwork {
                source: "assets/background/cloud.svg"
                width: Math.min(parent.width * 0.068, parent.height * 0.16)
                x: parent.width * 0.27 - width / 2
                y: parent.height * 0.32 - height / 2
                visible: illustration.showClouds
                opacity: 0.14
            }

            Artwork {
                source: "assets/background/cloud.svg"
                width: Math.min(parent.width * 0.083, parent.height * 0.2)
                x: parent.width * 0.46 - width / 2
                y: parent.height * 0.30 - height / 2
                visible: illustration.showClouds
                opacity: 0.14
            }
        }
    }
}
