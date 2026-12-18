import QtQuick
import QtQuick.Shapes
import "../../services"

Item {
    id: root
    property bool flatEdge: false
    // Small concave feet join the slanted sides to the bottom attachment edge.
    readonly property real baseFlareRadius: flatEdge ? 0 : Math.min(Theme.radius / 2, height / 8)
    // Keep the slant and feet inside the existing horizontal safe envelope.
    readonly property real sideSlope: flatEdge ? 0 : Math.min(Theme.hugRadius - baseFlareRadius, height / 2)
    readonly property real topInset: sideSlope + baseFlareRadius
    // Round the upper vertices without consuming the straight portions of short sides.
    readonly property real cornerRadius: flatEdge ? 0 : Math.min(Theme.radius, height / 4, width / 4)
    // Place curve endpoints equally far along each slanted edge.
    readonly property real sideStepX: cornerRadius * sideSlope / Math.max(1, Math.hypot(sideSlope, height))
    readonly property real sideStepY: cornerRadius * height / Math.max(1, Math.hypot(sideSlope, height))
    readonly property real flareStepX: baseFlareRadius * sideSlope / Math.max(1, height)
    readonly property real fullWidth: width + topInset * 2
    readonly property color sc: Theme.workareaShadowColor
    readonly property string openContourPath: {
        if (width <= 0.5 || height <= 0.5) return ""
        if (flatEdge) return "M 0 0 L " + width + " 0"
        var x1 = baseFlareRadius + flareStepX
        var y1 = height - baseFlareRadius
        var x2 = topInset - sideStepX
        var y2 = sideStepY
        var x3 = topInset + cornerRadius
        var x4 = topInset + width - cornerRadius
        var x5 = topInset + width + sideStepX
        var x6 = width + baseFlareRadius + sideSlope * 2 - flareStepX
        var cR = width + baseFlareRadius + sideSlope * 2
        return "M 0 " + height
            + " Q " + baseFlareRadius + " " + height + " " + x1 + " " + y1
            + " L " + x2 + " " + y2
            + " Q " + topInset + " 0 " + x3 + " 0"
            + " L " + x4 + " 0"
            + " Q " + (topInset + width) + " 0 " + x5 + " " + y2
            + " L " + x6 + " " + y1
            + " Q " + cR + " " + height + " " + fullWidth + " " + height
    }

    // Zero-FBO layered vector shadow clipped at the bottom attachment edge.
    Item {
        visible: Theme.workareaEdgeEnabled && root.openContourPath !== ""
        x: -root.topInset - 10
        y: -10
        width: root.fullWidth + 20
        height: root.height + 10
        clip: true

        Shape {
            x: 10
            y: 10
            width: root.fullWidth
            height: root.height
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                fillColor: "transparent"
                strokeColor: Qt.alpha(root.sc, root.sc.a * 0.14)
                strokeWidth: 16
                capStyle: ShapePath.FlatCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: root.openContourPath }
            }
            ShapePath {
                fillColor: "transparent"
                strokeColor: Qt.alpha(root.sc, root.sc.a * 0.24)
                strokeWidth: 9
                capStyle: ShapePath.FlatCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: root.openContourPath }
            }
            ShapePath {
                fillColor: "transparent"
                strokeColor: Qt.alpha(root.sc, root.sc.a * 0.36)
                strokeWidth: 4
                capStyle: ShapePath.FlatCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: root.openContourPath }
            }
        }
    }

    Shape {
        x: -root.topInset
        width: root.fullWidth
        height: root.height
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            fillColor: Theme.surface
            strokeColor: "transparent"
            startX: root.topInset + root.cornerRadius
            startY: 0
            PathLine { x: root.topInset + root.width - root.cornerRadius; y: 0 }
            PathQuad {
                controlX: root.topInset + root.width; controlY: 0
                x: controlX + root.sideStepX; y: root.sideStepY
            }
            PathLine {
                x: root.width + root.baseFlareRadius + root.sideSlope * 2 - root.flareStepX
                y: root.height - root.baseFlareRadius
            }
            PathQuad {
                controlX: root.width + root.baseFlareRadius + root.sideSlope * 2; controlY: root.height
                x: root.fullWidth; y: root.height
            }
            PathLine { x: 0; y: root.height }
            PathQuad {
                controlX: root.baseFlareRadius; controlY: root.height
                x: root.baseFlareRadius + root.flareStepX; y: root.height - root.baseFlareRadius
            }
            PathLine { x: root.topInset - root.sideStepX; y: root.sideStepY }
            PathQuad {
                controlX: root.topInset; controlY: 0
                x: root.topInset + root.cornerRadius; y: 0
            }
        }
        // Open workarea-edge hairline border excluding the bottom attachment edge.
        ShapePath {
            fillColor: "transparent"
            strokeColor: Theme.workareaEdgeEnabled && Theme.workareaBorderWidth > 0 ? Theme.workareaBorderColor : "transparent"
            strokeWidth: Theme.workareaBorderWidth
            capStyle: ShapePath.FlatCap
            joinStyle: ShapePath.RoundJoin
            PathSvg { path: root.openContourPath }
        }
    }
}
