pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.impl as ControlsImpl
import "../../services"

Item {
    id: pose

    required property real strength
    required property real seconds
    required property real breath
    property bool hairOnly: false
    readonly property bool artworkFailed: (torso.item as Image)?.status === Image.Error
        || children.some(part => part instanceof Strand && part.status === Image.Error)
    // Preblend on the opaque panel so overlapping strands never double the tint.
    readonly property color ink: Qt.tint(Theme.surface, Qt.alpha(Theme.overlayInk, strength))
    readonly property real unit: width / 868

    Loader {
        id: torso
        active: !pose.hairOnly
        anchors.fill: parent
        sourceComponent: ControlsImpl.ColorImage {
            id: body
            source: "assets/background/welcome/body.svg"
            color: pose.ink

            // Only the shoulder contour rises. The wrist, chin and bottom edge stay on the base.
            ControlsImpl.ColorImage {
                id: shoulder
                readonly property real dpr: Screen.devicePixelRatio
                source: body.source
                sourceClipRect: Qt.rect(612 * dpr, 316 * dpr, 256 * dpr, 126 * dpr)
                x: 612 * pose.unit
                y: 316 * pose.unit
                width: 256 * pose.unit
                height: 126 * pose.unit
                color: pose.ink
                transform: Rotation {
                    origin.x: 0
                    origin.y: 38 * pose.unit
                    angle: -pose.breath * 0.7
                }
            }
        }
    }

    // Four 5.6 s gusts form one smooth calm → normal → breeze → normal cycle.
    readonly property real swell: Math.cos(seconds * 2 * Math.PI / 22.4)
    readonly property real intensity: 0.5 - 0.4 * swell + 0.1 * swell * swell

    function sway(amplitude: real, delayMs: int): real {
        const t = seconds - delayMs / 1000
        const wave = Math.sin(t * 2 * Math.PI / 5.6)
        return amplitude * intensity * wave
    }

    Strand {
        source: "assets/background/welcome/hair-back.svg"
        crop: Qt.rect(710, 140, 124, 176)
        pivot: Qt.point(774, 181)
        unit: pose.unit
        color: pose.ink
        windAngle: pose.sway(1.5, 320)
    }
    Strand {
        source: "assets/background/welcome/hair-left.svg"
        crop: Qt.rect(460, 104, 116, 176)
        pivot: Qt.point(510, 134)
        unit: pose.unit
        color: pose.ink
        windAngle: pose.sway(2, 130)
    }
    Strand {
        source: "assets/background/welcome/hair-right.svg"
        crop: Qt.rect(744, 90, 104, 178)
        pivot: Qt.point(782, 114)
        unit: pose.unit
        color: pose.ink
        windAngle: pose.sway(2.5, 240)
    }
    Strand {
        source: "assets/background/welcome/bangs.svg"
        crop: Qt.rect(548, 96, 126, 142)
        pivot: Qt.point(608, 152)
        unit: pose.unit
        color: pose.ink
        windAngle: pose.sway(0.8, 200)
    }
    Strand {
        source: "assets/background/welcome/ahoge.svg"
        crop: Qt.rect(590, 0, 152, 50)
        pivot: Qt.point(603, 33)
        unit: pose.unit
        color: pose.ink
        windAngle: pose.sway(3, 0) + pose.intensity * Math.sin(pose.seconds * 2 * Math.PI / 3.5)
    }

    component Strand: ControlsImpl.ColorImage {
        id: strand
        required property rect crop
        required property point pivot
        required property real unit
        required property real windAngle

        // Only the raster crop uses physical pixels. Pivots stay relative to the viewBox.
        readonly property real dpr: Screen.devicePixelRatio
        sourceClipRect: Qt.rect(crop.x * dpr, crop.y * dpr, crop.width * dpr, crop.height * dpr)
        x: crop.x * strand.unit
        y: crop.y * strand.unit
        width: crop.width * strand.unit
        height: crop.height * strand.unit
        transform: Rotation {
            origin.x: (strand.pivot.x - strand.crop.x) * strand.unit
            origin.y: (strand.pivot.y - strand.crop.y) * strand.unit
            angle: strand.windAngle
        }
    }
}
