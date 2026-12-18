import QtQuick
import QtQuick.Shapes
import "../../services"
import "FlareGeometry.js" as FG

Item {
    id: root
    // Attachment changes the silhouette without transforming content or input.
    property int attach: FlareHost.Top
    readonly property bool bottomAttached: attach === FlareHost.Bottom
    property real start: 0
    property real end: 0
    property real currentHeight: 0
    property var bounds: ({start: 0, end: 1920})
    property real r: Theme.largeRadius + 8
    property real rf: Theme.hugRadius
    property real bottomRadius: r
    property real bottomStartRadiusOverride: -1
    property real bottomEndRadiusOverride: -1
    property color surfaceColor: Theme.surface
    property bool edgeEmphasis: Theme.workareaEdgeEnabled
    // Cover the antialiased join at fractional body coordinates without moving the outer curve.
    readonly property real seamOverlap: 2

    // Morph the top ears geometrically from a flat edge into their final arcs.
    // Do not fade/gate the ears: that leaves a short body-only interval.
    // Do not scale a completed ear shape either: near zero that collapses into
    // the detached sharp tips visible during opening.
    property real earMorphHeightFactor: 1.5
    readonly property real earMorphProgress: {
        if (r <= 0) return 1;
        var span = Math.max(1, r * earMorphHeightFactor);
        var t = Math.max(0, Math.min(1, currentHeight / span));
        return t * t * (3 - 2 * t); // smoothstep
    }
    // Keep each ear above the body's rounded bottom, including short tooltip bodies.
    readonly property real bottomStartRadius: bottomStartRadiusOverride >= 0
        ? bottomStartRadiusOverride
        : Math.max(0, Math.min(bottomRadius * factors.kS, currentHeight / 2, (end - start) / 2))
    readonly property real bottomEndRadius: bottomEndRadiusOverride >= 0
        ? bottomEndRadiusOverride
        : Math.max(0, Math.min(bottomRadius * factors.kE, currentHeight / 2, (end - start) / 2))
    readonly property real earStartRadius: Math.max(0, Math.min(r * factors.kS * earMorphProgress, currentHeight - bottomStartRadius))
    readonly property real earEndRadius: Math.max(0, Math.min(r * factors.kE * earMorphProgress, currentHeight - bottomEndRadius))

    default property alias content: body.data

    property var factors: FG.hugFactors(start, end, {bounds: bounds, rf: rf})
    property var p: FG.pieces({start: start, end: end, height: currentHeight, kS: factors.kS, kE: factors.kE}, {r: r, rf: rf})
    readonly property real footStartRadius: rf * p.footStart.scale
    readonly property real footEndRadius: rf * p.footEnd.scale
    readonly property real maxFoot: Math.max(footStartRadius, footEndRadius)
    readonly property real shadowPad: edgeEmphasis ? 10 : 0
    readonly property real localOriginX: start - earStartRadius - shadowPad
    readonly property real localBoxW: Math.max(0, (end - start) + earStartRadius + earEndRadius + shadowPad * 2)
    readonly property real localBoxH: Math.max(0, currentHeight + maxFoot + shadowPad)
    readonly property color sc: Theme.workareaShadowColor
    readonly property bool showEdge: edgeEmphasis && paths.strokePath !== ""
    readonly property var paths: FG.buildPaths({
        start: start,
        end: end,
        height: currentHeight,
        earStart: earStartRadius,
        earEnd: earEndRadius,
        bottomStart: bottomStartRadius,
        bottomEnd: bottomEndRadius,
        footStart: footStartRadius,
        footEnd: footEndRadius,
        seamOverlap: seamOverlap,
        offsetX: localOriginX
    })

    // Unified silhouette fill with zero-FBO layered vector shadow, mirrored around the attachment edge.
    Item {
        z: 0
        transform: Scale { yScale: root.bottomAttached ? -1 : 1 }

        // Clipped at y = 0 so outer shadow strokes never bleed backward onto the attached bar.
        Item {
            visible: root.showEdge && root.localBoxW > 0 && root.localBoxH > 0
            x: root.localOriginX
            y: 0
            width: root.localBoxW
            height: root.localBoxH
            clip: true

            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: Qt.alpha(root.sc, root.sc.a * 0.14)
                    strokeWidth: 16
                    capStyle: ShapePath.FlatCap
                    joinStyle: ShapePath.RoundJoin
                    PathSvg { path: root.paths.strokePath }
                }
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: Qt.alpha(root.sc, root.sc.a * 0.24)
                    strokeWidth: 9
                    capStyle: ShapePath.FlatCap
                    joinStyle: ShapePath.RoundJoin
                    PathSvg { path: root.paths.strokePath }
                }
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: Qt.alpha(root.sc, root.sc.a * 0.36)
                    strokeWidth: 4
                    capStyle: ShapePath.FlatCap
                    joinStyle: ShapePath.RoundJoin
                    PathSvg { path: root.paths.strokePath }
                }
            }
        }

        // Opaque vector fill covers the inner half of the shadow strokes cleanly.
        Shape {
            x: root.localOriginX
            y: 0
            width: root.localBoxW
            height: Math.max(0, root.currentHeight + root.maxFoot)
            preferredRendererType: Shape.CurveRenderer
            visible: root.paths.fillPath !== ""
            ShapePath {
                fillColor: root.surfaceColor
                strokeColor: "transparent"
                PathSvg { path: root.paths.fillPath }
            }
        }
    }

    // Central chassis container clipping hosted content and rounding bottom corners.
    Rectangle {
        id: body
        z: 1
        x: root.start
        y: root.bottomAttached ? -root.currentHeight : 0
        width: Math.max(0, root.end - root.start)
        height: root.currentHeight
        color: "transparent"
        topLeftRadius: root.bottomAttached ? root.bottomStartRadius : 0
        topRightRadius: root.bottomAttached ? root.bottomEndRadius : 0
        bottomLeftRadius: root.bottomAttached ? 0 : root.bottomStartRadius
        bottomRightRadius: root.bottomAttached ? 0 : root.bottomEndRadius
        clip: true
    }

    // Open hairline stroke tracing only the contour that touches the workarea.
    Item {
        z: 2
        transform: Scale { yScale: root.bottomAttached ? -1 : 1 }
        visible: root.showEdge && Theme.workareaBorderWidth > 0

        Shape {
            x: root.localOriginX
            y: 0
            width: root.localBoxW
            height: Math.max(0, root.currentHeight + root.maxFoot)
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                fillColor: "transparent"
                strokeColor: Theme.workareaBorderColor
                strokeWidth: Theme.workareaBorderWidth
                capStyle: ShapePath.FlatCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: root.paths.strokePath }
            }
        }
    }
}
