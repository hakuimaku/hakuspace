import QtQuick
import QtQuick.Shapes
import "../../services"

Item {
    id: root
    property bool horizontal: false
    required property real bodyWidth
    property real bodyHeight: 50
    required property real currentHeight
    required property real morphProgress
    required property real rf
    required property real sideInset
    required property real topFlareY
    required property real earWidth
    required property real earRadius
    required property real cornerRadius
    required property color surfaceColor
    readonly property real shadowPad: Theme.workareaEdgeEnabled ? 10 : 0
    readonly property color sc: Theme.workareaShadowColor

    // Open workarea-edge stroke path for the vertical sidebar (top-right ear -> right edge -> bottom-right corner -> bottom edge -> bottom-left foot).
    readonly property string verticalStrokePath: {
        if (horizontal || currentHeight <= 0.5 || bodyWidth <= 0.5) return ""
        var cr = Math.max(0, Math.min(cornerRadius, currentHeight, bodyWidth - sideInset))
        var showEar = morphProgress > 0.05 && earWidth > 0.5 && earRadius > 0.5
        var showFoot = rf > 0.5 && morphProgress > 0.10
        var footR = showFoot ? Math.min(rf, Math.max(0, bodyWidth - cr - sideInset)) : 0
        var earTopY = 20 + topFlareY
        var bodyBottomY = 20 + currentHeight
        var parts = []
        if (showEar) {
            parts.push("M " + (bodyWidth + earWidth) + " " + earTopY)
            parts.push("A " + earWidth + " " + earRadius + " 0 0 0 " + bodyWidth + " " + (earTopY + earRadius))
        } else {
            parts.push("M " + bodyWidth + " " + earTopY)
        }
        parts.push("L " + bodyWidth + " " + (bodyBottomY - cr))
        if (cr > 0.1) {
            parts.push("A " + cr + " " + cr + " 0 0 1 " + (bodyWidth - cr) + " " + bodyBottomY)
        }
        if (footR > 0.1) {
            parts.push("L " + (sideInset + footR) + " " + bodyBottomY)
            parts.push("A " + footR + " " + footR + " 0 0 0 " + sideInset + " " + (bodyBottomY + footR))
        } else {
            parts.push("L " + sideInset + " " + bodyBottomY)
        }
        return parts.join(" ")
    }

    // Open workarea-edge stroke path for the horizontal sidebar (bottom-left ear -> bottom edge -> bottom-right corner -> right edge -> top-right foot).
    readonly property string horizontalStrokePath: {
        if (!horizontal || currentHeight <= 0.5 || bodyHeight <= 0.5) return ""
        var cr = Math.max(0, Math.min(cornerRadius, currentHeight, bodyHeight - sideInset))
        var showEar = morphProgress > 0.05 && earWidth > 0.5 && earRadius > 0.5
        var showFoot = rf > 0.5 && morphProgress > 0.10
        var footR = showFoot ? Math.min(rf, Math.max(0, bodyHeight - cr - sideInset)) : 0
        var earLeftX = 24 + topFlareY
        var bodyRightX = 24 + currentHeight
        var parts = []
        if (showEar) {
            parts.push("M " + earLeftX + " " + (bodyHeight + earWidth))
            parts.push("A " + earRadius + " " + earWidth + " 0 0 1 " + (earLeftX + earRadius) + " " + bodyHeight)
        } else {
            parts.push("M " + earLeftX + " " + bodyHeight)
        }
        parts.push("L " + (bodyRightX - cr) + " " + bodyHeight)
        if (cr > 0.1) {
            parts.push("A " + cr + " " + cr + " 0 0 0 " + bodyRightX + " " + (bodyHeight - cr))
        }
        if (footR > 0.1) {
            parts.push("L " + bodyRightX + " " + (sideInset + footR))
            parts.push("A " + footR + " " + footR + " 0 0 1 " + (bodyRightX + footR) + " " + sideInset)
        } else {
            parts.push("L " + bodyRightX + " " + sideInset)
        }
        return parts.join(" ")
    }

    // --- Vertical Sidebar (Topbar mode) ---
    Item {
        id: bodyClipper
        visible: !root.horizontal
        x: 0
        y: -20
        width: root.bodyWidth + root.earWidth + 4 + root.shadowPad
        height: root.currentHeight + root.rf + 20 + root.shadowPad
        clip: true

        // Zero-FBO layered vector shadow under the vertical sidebar contour.
        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: Theme.workareaEdgeEnabled && !root.horizontal && root.verticalStrokePath !== ""
            ShapePath {
                fillColor: "transparent"
                strokeColor: Qt.alpha(root.sc, root.sc.a * 0.14)
                strokeWidth: 16
                capStyle: ShapePath.FlatCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: root.verticalStrokePath }
            }
            ShapePath {
                fillColor: "transparent"
                strokeColor: Qt.alpha(root.sc, root.sc.a * 0.24)
                strokeWidth: 9
                capStyle: ShapePath.FlatCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: root.verticalStrokePath }
            }
            ShapePath {
                fillColor: "transparent"
                strokeColor: Qt.alpha(root.sc, root.sc.a * 0.36)
                strokeWidth: 4
                capStyle: ShapePath.FlatCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: root.verticalStrokePath }
            }
        }

        // Top extension behind circular shell to guarantee zero hairline gap
        Rectangle {
            id: topExtension
            x: 0
            y: 0
            width: root.bodyWidth
            height: 22
            color: root.surfaceColor
        }

        // 1. Vertical lobe body attached flush to the left edge
        Rectangle {
            id: body
            x: 0
            y: 20
            width: root.bodyWidth
            height: root.currentHeight
            color: root.surfaceColor
            bottomRightRadius: root.cornerRadius
            bottomLeftRadius: 0
            topRightRadius: 0
            topLeftRadius: 0
        }

        // 2. Flare foot at bottom connecting smoothly into RoundedScreen border (indented by sideInset)
        Rectangle {
            id: flareFootBacking
            x: 0
            y: flareFoot.y
            width: root.sideInset
            height: root.rf
            color: root.surfaceColor
            visible: flareFoot.visible
            opacity: flareFoot.opacity
        }

        Shape {
            id: flareFoot
            x: root.sideInset
            y: Math.max(20, 20 + root.currentHeight - 1)
            width: root.rf
            height: root.rf
            preferredRendererType: Shape.CurveRenderer
            visible: root.rf > 0 && root.morphProgress > 0.10
            opacity: Math.max(0, Math.min(1, (root.morphProgress - 0.10) / 0.90))

            ShapePath {
                fillColor: root.surfaceColor
                strokeColor: "transparent"
                PathSvg {
                    path: "M 0 0 L " + root.rf + " 0 A " + root.rf + " " + root.rf + " 0 0 0 0 " + root.rf + " Z"
                }
            }
        }

        // 3. Flare ear at top right wrapping smoothly into navigation layer
        Shape {
            id: topRightEar
            x: root.bodyWidth - 1
            y: 20 + root.topFlareY - 1
            width: root.earWidth + 1
            height: root.earRadius + 1
            preferredRendererType: Shape.CurveRenderer
            visible: root.morphProgress > 0.05
            opacity: Math.max(0, Math.min(1, (root.morphProgress - 0.05) / 0.65))

            ShapePath {
                fillColor: root.surfaceColor
                strokeColor: "transparent"
                PathSvg {
                    path: "M 0 0 L " + (root.earWidth + 1) + " 0 A " + (root.earWidth + 1) + " " + (root.earRadius + 1) + " 0 0 0 0 " + (root.earRadius + 1) + " Z"
                }
            }
        }

        // Open workarea-edge hairline stroke for vertical sidebar.
        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: Theme.workareaEdgeEnabled && Theme.workareaBorderWidth > 0 && root.verticalStrokePath !== ""
            ShapePath {
                fillColor: "transparent"
                strokeColor: Theme.workareaBorderColor
                strokeWidth: Theme.workareaBorderWidth
                capStyle: ShapePath.FlatCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: root.verticalStrokePath }
            }
        }
    }

    // --- Horizontal Sidebar (Leftbar mode) ---
    Item {
        id: horizontalBodyClipper
        visible: root.horizontal
        x: -24
        y: 0
        width: root.currentHeight + root.rf + 28 + root.shadowPad
        height: root.bodyHeight + root.earWidth + 24 + root.shadowPad
        clip: true

        // Zero-FBO layered vector shadow under the horizontal sidebar contour.
        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: Theme.workareaEdgeEnabled && root.horizontal && root.horizontalStrokePath !== ""
            ShapePath {
                fillColor: "transparent"
                strokeColor: Qt.alpha(root.sc, root.sc.a * 0.14)
                strokeWidth: 16
                capStyle: ShapePath.FlatCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: root.horizontalStrokePath }
            }
            ShapePath {
                fillColor: "transparent"
                strokeColor: Qt.alpha(root.sc, root.sc.a * 0.24)
                strokeWidth: 9
                capStyle: ShapePath.FlatCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: root.horizontalStrokePath }
            }
            ShapePath {
                fillColor: "transparent"
                strokeColor: Qt.alpha(root.sc, root.sc.a * 0.36)
                strokeWidth: 4
                capStyle: ShapePath.FlatCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: root.horizontalStrokePath }
            }
        }

        // Left extension behind circular shell to guarantee zero hairline gap
        Rectangle {
            id: leftExtension
            x: 0
            y: 0
            width: 26 + root.topFlareY
            height: root.bodyHeight
            color: root.surfaceColor
        }

        // 1. Horizontal lobe body attached flush to the top edge
        Rectangle {
            id: hBody
            x: 24
            y: 0
            width: root.currentHeight
            height: root.bodyHeight
            color: root.surfaceColor
            bottomRightRadius: root.cornerRadius
            bottomLeftRadius: 0
            topRightRadius: 0
            topLeftRadius: 0
        }

        // 2. Flare foot / ear at far right end connecting smoothly into screen top border
        Rectangle {
            id: hFlareBacking
            x: hFlareTop.x
            y: 0
            width: root.rf
            height: root.sideInset
            color: root.surfaceColor
            visible: hFlareTop.visible
            opacity: hFlareTop.opacity
        }

        Shape {
            id: hFlareTop
            x: Math.max(24, 24 + root.currentHeight - 1)
            y: 0
            width: root.rf
            height: root.rf
            preferredRendererType: Shape.CurveRenderer
            visible: root.rf > 0 && root.morphProgress > 0.10
            opacity: Math.max(0, Math.min(1, (root.morphProgress - 0.10) / 0.90))

            ShapePath {
                fillColor: root.surfaceColor
                strokeColor: "transparent"
                PathSvg {
                    path: "M 0 0 L " + root.rf + " 0 A " + root.rf + " " + root.rf + " 0 0 0 0 " + root.rf + " Z"
                }
            }
        }

        // 3. Flare ear at bottom left wrapping smoothly from circular shell into horizontal rail
        Shape {
            id: navFlareEar
            x: 24 + root.topFlareY - 1
            y: root.bodyHeight - 1
            width: root.earRadius + 1
            height: root.earWidth + 1
            preferredRendererType: Shape.CurveRenderer
            visible: root.morphProgress > 0.05
            opacity: Math.max(0, Math.min(1, (root.morphProgress - 0.05) / 0.65))

            ShapePath {
                fillColor: root.surfaceColor
                strokeColor: "transparent"
                PathSvg {
                    path: "M 0 0 L " + (root.earRadius + 1) + " 0 A " + (root.earRadius + 1) + " " + (root.earWidth + 1) + " 0 0 0 0 " + (root.earWidth + 1) + " Z"
                }
            }
        }

        // Open workarea-edge hairline stroke for horizontal sidebar.
        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: Theme.workareaEdgeEnabled && Theme.workareaBorderWidth > 0 && root.horizontalStrokePath !== ""
            ShapePath {
                fillColor: "transparent"
                strokeColor: Theme.workareaBorderColor
                strokeWidth: Theme.workareaBorderWidth
                capStyle: ShapePath.FlatCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: root.horizontalStrokePath }
            }
        }
    }
}
