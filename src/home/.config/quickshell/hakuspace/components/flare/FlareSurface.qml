import QtQuick
import QtQuick.Effects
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
    readonly property real shadowPad: edgeEmphasis ? Theme.workareaShadowMargin : 0
    readonly property real localOriginX: start - earStartRadius - shadowPad
    readonly property real localBoxW: Math.max(0, (end - start) + earStartRadius + earEndRadius + shadowPad * 2)
    readonly property real localBoxH: Math.max(0, currentHeight + maxFoot + shadowPad)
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

    // Unified silhouette fill and locally bounded shadow, mirrored around the attachment edge.
    Item {
        z: 0
        transform: Scale { yScale: root.bottomAttached ? -1 : 1 }

        // Local drop shadow clipped at y = 0 so it never bleeds backward onto the attached bar.
        Loader {
            id: shadowLoader
            active: root.edgeEmphasis && root.paths.fillPath !== "" && root.localBoxW > 0 && root.localBoxH > 0
            x: root.localOriginX
            y: 0
            width: root.localBoxW
            height: root.localBoxH
            sourceComponent: Item {
                anchors.fill: parent
                clip: true

                Shape {
                    id: shadowSource
                    anchors.fill: parent
                    visible: false
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        fillColor: root.surfaceColor
                        strokeColor: "transparent"
                        PathSvg { path: root.paths.fillPath }
                    }
                }

                MultiEffect {
                    anchors.fill: parent
                    source: shadowSource
                    autoPaddingEnabled: false
                    shadowEnabled: true
                    shadowColor: Theme.workareaShadowColor
                    shadowBlur: Theme.workareaShadowBlur
                    shadowHorizontalOffset: 0
                    shadowVerticalOffset: 2
                }
            }
        }

        // Crisp vector fill rendered directly at native DPR without FBO softening.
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
        visible: root.edgeEmphasis && Theme.workareaBorderWidth > 0 && root.paths.strokePath !== ""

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
