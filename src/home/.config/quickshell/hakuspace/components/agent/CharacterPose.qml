pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.impl as ControlsImpl
import "../../services"

Item {
    id: root

    property string pose: "listening"
    property real strength: 0.06
    property real seconds: 0
    property real breath: 0
    readonly property bool listening: pose === "listening"

    // Each body locates the neck on a 640 × 600 canvas. The head pivots at its center.
    readonly property var drawing: {
        switch (pose) {
        case "listening": return { body: "listening", x: 370, y: 287, tilt: -12 }
        case "thinking": return { body: "thinking", x: 360, y: 292, tilt: 14 }
        case "responding": return { body: "responding", x: 405, y: 323, tilt: -13 }
        case "confused": return { body: "confused", x: 305, y: 307, tilt: 22 }
        case "resting": return { body: "resting", x: 308, y: 426, tilt: -44 }
        default: return null
        }
    }
    readonly property real unit: width / 640
    readonly property color ink: Qt.tint(Theme.surface, Qt.alpha(Theme.overlayInk, strength))
    implicitHeight: 600 * unit
    visible: body.status === Image.Ready && head.status === Image.Ready

    ControlsImpl.ColorImage {
        id: body
        anchors.fill: parent
        source: root.drawing ? "assets/background/poses/" + root.drawing.body + ".svg" : ""
        color: root.ink
        transform: Scale {
            origin.y: root.height
            yScale: 1 + (root.listening ? root.breath * 0.009 : 0)
        }
    }

    Item {
        width: root.width
        height: root.height
        x: root.drawing ? (root.drawing.x - 320) * root.unit : 0
        y: root.drawing ? (root.drawing.y - 300) * root.unit : 0
        rotation: root.drawing?.tilt ?? 0

        ControlsImpl.ColorImage {
            id: head
            anchors.fill: parent
            source: locks.artworkFailed ? "assets/background/poses/head-static.svg" : "assets/background/poses/head.svg"
            color: root.ink
        }

        WelcomeCharacter {
            id: locks
            visible: !artworkFailed
            hairOnly: true
            // The neck (1284, 434) maps to the center of the pose canvas.
            x: -384 * root.unit
            y: 36 * root.unit
            width: 868 * root.unit
            strength: root.strength
            breath: 0
            seconds: root.listening ? root.seconds : 0
        }
    }
}
