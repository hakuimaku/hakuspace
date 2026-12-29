import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import "../services"
import "base" as Base

Item {
    id: rootItem
    required property var modelData

    // Physical corner masks and reservations share the independent screen preferences.
    readonly property real sideInset: ScreenGeometry.borderThickness
    readonly property real cornerRadius: ScreenGeometry.roundedRadius
    readonly property color frameColor: Theme.surface
    readonly property Item frameItem: frame
    readonly property bool geometrySettled: frame.reserveProgress === (frame.barOpenOnOutput ? 1 : 0)
    property alias horizontalReservationWindow: horizontalReservation
    property alias leftReservationWindow: leftReservation

    Component.onCompleted: GeometrySettingsState.attach(rootItem)
    Component.onDestruction: GeometrySettingsState.detach(rootItem)
    function geometryEvidence() {
        return {
            output: modelData.name, width: modelData.width, height: modelData.height,
            edge: frame.edge, frame_width: frame.width, frame_height: frame.height,
            radius: cornerRadius, mask: frame.r, visual: visualWindow.visible,
            border: sideInset, left_inset: ScreenGeometry.leftInset, right_inset: ScreenGeometry.rightInset,
            top_inset: ScreenGeometry.topBorderThickness, bottom_inset: ScreenGeometry.bottomInset,
            bar_left: ScreenGeometry.leftChromeWidth, dock_zone: ScreenGeometry.dockbarReservation(modelData.name),
            horizontal: [horizontalReservation.visible, horizontalReservation.exclusiveZone, horizontalReservation.anchors.top],
            left: [leftReservation.visible, leftReservation.exclusiveZone],
            right: [rightReservation.visible, rightReservation.exclusiveZone]
        }
    }

    // Render corner masks and rails opposite the status bar without intercepting input.
    Base.LayerWindow {
        id: visualWindow
        screen: rootItem.modelData
        anchors { top: true; bottom: true; left: true; right: true }
        color: "transparent"
        visible: rootItem.cornerRadius > 0 || rootItem.sideInset > 0 || (Theme.workareaEdgeEnabled && frame.anyChrome)

        WlrLayershell.layer: WlrLayer.Top
        // Keep compositor geometry fixed when Settings opens or switches layouts.
        exclusionMode: ExclusionMode.Ignore
        mask: Region {}
        // Draw only the small corner masks and rails instead of repainting an output-sized image.
        Item {
            id: frame
            readonly property bool reducedMotion: Quickshell.env("HAKUSPACE_REDUCED_MOTION") === "1"
            readonly property bool transitionDriven: BarTransitionState.hostActive && BarTransitionState.armed
            readonly property string activeEdge: BarTransitionState.phase === "hiding" ? BarTransitionState.fromEdge
                : BarTransitionState.active ? BarTransitionState.toEdge
                : BarTransitionState.settledEdge
            readonly property string edge: transitionDriven ? activeEdge : ChromeLayout.statusEdge
            readonly property string outputName: rootItem.modelData ? rootItem.modelData.name : ""
            readonly property bool barOpenOnOutput: !ChromeLayout.statusBarAutoHide
                || ScreenGeometry.isStatusBarRevealed(edge, outputName)
            property real reserveProgress: barOpenOnOutput ? 1.0 : 0.0
            Behavior on reserveProgress {
                NumberAnimation {
                    duration: frame.reducedMotion ? 0
                        : (frame.barOpenOnOutput ? HAnimation.dockOpenDuration : HAnimation.dockCloseDuration)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: frame.barOpenOnOutput ? HAnimation.dockOpenCurve : HAnimation.dockCloseCurve
                }
            }
            readonly property real bottomReserve: edge === "bottom" ? Math.round(ScreenGeometry.taskbarHeight * reserveProgress) : 0

            opacity: transitionDriven ? BarTransitionState.modulesOpacity : 1
            x: edge === "left" ? ScreenGeometry.leftBarWidth * reserveProgress : 0
            width: parent.width - x
            y: edge === "top" ? Math.round(Theme.topBarHeight * reserveProgress) : 0
            height: Math.max(0, parent.height - y - bottomReserve)
            readonly property real t: rootItem.sideInset
            readonly property real leftRail: edge === "left" ? t * (1 - reserveProgress) : t
            readonly property real topInset: edge === "top" ? t * (1 - reserveProgress) : t
            readonly property real bottomInset: edge === "bottom" ? t * (1 - reserveProgress) : t
            readonly property real r: ScreenGeometry.maskRadius(width, height)
            readonly property bool hasTopChrome: topInset > 0 || (edge === "top" && reserveProgress > 0.001)
            readonly property bool hasBottomChrome: bottomInset > 0 || (edge === "bottom" && reserveProgress > 0.001)
            readonly property bool hasLeftChrome: leftRail > 0 || (edge === "left" && reserveProgress > 0.001)
            readonly property bool hasRightChrome: t > 0
            readonly property bool anyChrome: hasTopChrome || hasBottomChrome || hasLeftChrome || hasRightChrome
            readonly property bool edgeActive: Theme.workareaEdgeEnabled && anyChrome
            readonly property real innerW: Math.max(0, width - leftRail - t)
            readonly property real innerH: Math.max(0, height - topInset - bottomInset)
            readonly property real bw: Theme.workareaBorderWidth
            readonly property real sd: Theme.workareaShadowDepth
            readonly property color sc: Theme.workareaShadowColor
            readonly property color scNear: Qt.alpha(sc, sc.a * 0.45)
            readonly property color scFar: Qt.alpha(sc, sc.a * 0.12)

            // Match corner radial shadow falloff to straight edges even when r < sd.
            function shadowAt(u) {
                if (u <= 0) return sc
                if (u >= 1) return "transparent"
                if (u < 0.25) return Qt.alpha(sc, sc.a * (1.0 - (u / 0.25) * 0.55))
                if (u < 0.60) return Qt.alpha(sc, sc.a * (0.45 - ((u - 0.25) / 0.35) * 0.33))
                return Qt.alpha(sc, sc.a * (0.12 * (1.0 - (u - 0.60) / 0.40)))
            }

            // Straight inner drop shadows cast into the workarea (disjoint from corner arcs).
            Rectangle {
                visible: frame.edgeActive && frame.hasTopChrome && width > 0 && frame.sd > 0
                x: frame.leftRail + frame.r
                y: frame.topInset
                width: Math.max(0, frame.innerW - frame.r * 2)
                height: Math.min(frame.sd, frame.innerH)
                gradient: Gradient {
                    GradientStop { position: 0.0; color: frame.sc }
                    GradientStop { position: 0.25; color: frame.scNear }
                    GradientStop { position: 0.60; color: frame.scFar }
                    GradientStop { position: 1.0; color: "transparent" }
                }
            }
            Rectangle {
                visible: frame.edgeActive && frame.hasBottomChrome && width > 0 && frame.sd > 0
                x: frame.leftRail + frame.r
                y: frame.height - frame.bottomInset - height
                width: Math.max(0, frame.innerW - frame.r * 2)
                height: Math.min(frame.sd, frame.innerH)
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop { position: 0.40; color: frame.scFar }
                    GradientStop { position: 0.75; color: frame.scNear }
                    GradientStop { position: 1.0; color: frame.sc }
                }
            }
            Rectangle {
                visible: frame.edgeActive && frame.hasLeftChrome && height > 0 && frame.sd > 0
                x: frame.leftRail
                y: frame.topInset + (frame.r > 0 ? frame.r : (frame.hasTopChrome ? frame.sd : 0))
                width: Math.min(frame.sd, frame.innerW)
                height: Math.max(0, frame.innerH
                    - (frame.r > 0 ? frame.r * 2 : ((frame.hasTopChrome ? frame.sd : 0) + (frame.hasBottomChrome ? frame.sd : 0))))
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: frame.sc }
                    GradientStop { position: 0.25; color: frame.scNear }
                    GradientStop { position: 0.60; color: frame.scFar }
                    GradientStop { position: 1.0; color: "transparent" }
                }
            }
            Rectangle {
                visible: frame.edgeActive && frame.hasRightChrome && height > 0 && frame.sd > 0
                x: frame.width - frame.t - width
                y: frame.topInset + (frame.r > 0 ? frame.r : (frame.hasTopChrome ? frame.sd : 0))
                width: Math.min(frame.sd, frame.innerW)
                height: Math.max(0, frame.innerH
                    - (frame.r > 0 ? frame.r * 2 : ((frame.hasTopChrome ? frame.sd : 0) + (frame.hasBottomChrome ? frame.sd : 0))))
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop { position: 0.40; color: frame.scFar }
                    GradientStop { position: 0.75; color: frame.scNear }
                    GradientStop { position: 1.0; color: frame.sc }
                }
            }

            Repeater {
                model: 4
                delegate: Item {
                    required property int index
                    readonly property real r: frame.r
                    width: r; height: r
                    x: index === 1 || index === 2 ? frame.width - frame.t - width : frame.leftRail
                    y: index >= 2 ? frame.height - frame.bottomInset - height : frame.topInset
                    rotation: index * 90
                    transformOrigin: Item.Center
                    visible: r > 0

                    // Destroy corner shadow/border ShapePaths completely when edge emphasis is disabled.
                    Loader {
                        active: frame.edgeActive && r > 0
                        anchors.fill: parent
                        sourceComponent: Shape {
                            anchors.fill: parent
                            preferredRendererType: Shape.CurveRenderer
                            readonly property real ri: Math.max(0, r - frame.sd)
                            readonly property real sr: Math.max(0.5, r - frame.bw * 0.5)
                            readonly property real p0: frame.sd > 0 ? Math.max(0, 1.0 - frame.sd / Math.max(1, r)) : 1.0
                            readonly property real p1: frame.sd > 0 ? Math.max(0, 1.0 - (frame.sd * 0.60) / Math.max(1, r)) : 1.0
                            readonly property real p2: frame.sd > 0 ? Math.max(0, 1.0 - (frame.sd * 0.25) / Math.max(1, r)) : 1.0
                            ShapePath {
                                strokeColor: "transparent"
                                fillColor: "transparent"
                                fillGradient: RadialGradient {
                                    centerX: r; centerY: r
                                    focalX: r; focalY: r
                                    centerRadius: Math.max(1, r)
                                    GradientStop { position: p0; color: frame.shadowAt(frame.sd > 0 ? ((1.0 - p0) * r) / frame.sd : 1.0) }
                                    GradientStop { position: p1; color: frame.shadowAt(frame.sd > 0 ? ((1.0 - p1) * r) / frame.sd : 1.0) }
                                    GradientStop { position: p2; color: frame.shadowAt(frame.sd > 0 ? ((1.0 - p2) * r) / frame.sd : 1.0) }
                                    GradientStop { position: 1.0; color: frame.sc }
                                }
                                startX: r; startY: 0
                                PathArc { x: 0; y: r; radiusX: r; radiusY: r; direction: PathArc.Counterclockwise }
                                PathLine { x: r - ri; y: r }
                                PathArc { x: r; y: r - ri; radiusX: Math.max(0.01, ri); radiusY: Math.max(0.01, ri); direction: PathArc.Clockwise }
                                PathLine { x: r; y: 0 }
                            }
                            ShapePath {
                                fillColor: "transparent"
                                strokeColor: frame.bw > 0 ? Theme.workareaBorderColor : "transparent"
                                strokeWidth: frame.bw
                                capStyle: ShapePath.FlatCap
                                startX: r; startY: frame.bw * 0.5
                                PathArc { x: frame.bw * 0.5; y: r; radiusX: sr; radiusY: sr; direction: PathArc.Counterclockwise }
                            }
                        }
                    }

                    Shape {
                        anchors.fill: parent
                        preferredRendererType: Shape.CurveRenderer
                        ShapePath {
                            fillColor: rootItem.frameColor; strokeColor: "transparent"
                            startX: 0; startY: 0
                            PathLine { x: r; y: 0 }
                            PathArc { x: 0; y: r; radiusX: r; radiusY: r; direction: PathArc.Counterclockwise }
                            PathLine { x: 0; y: 0 }
                        }
                    }
                }
            }

            // Straight inner 1px hairline borders between corner arcs.
            Rectangle {
                visible: frame.edgeActive && frame.hasTopChrome && frame.bw > 0 && width > 0
                x: frame.leftRail + frame.r
                y: frame.topInset
                width: Math.max(0, frame.innerW - frame.r * 2)
                height: frame.bw
                color: Theme.workareaBorderColor
            }
            Rectangle {
                visible: frame.edgeActive && frame.hasBottomChrome && frame.bw > 0 && width > 0
                x: frame.leftRail + frame.r
                y: frame.height - frame.bottomInset - height
                width: Math.max(0, frame.innerW - frame.r * 2)
                height: frame.bw
                color: Theme.workareaBorderColor
            }
            Rectangle {
                visible: frame.edgeActive && frame.hasLeftChrome && frame.bw > 0 && height > 0
                x: frame.leftRail
                y: frame.topInset + frame.r
                width: frame.bw
                height: Math.max(0, frame.innerH - frame.r * 2)
                color: Theme.workareaBorderColor
            }
            Rectangle {
                visible: frame.edgeActive && frame.hasRightChrome && frame.bw > 0 && height > 0
                x: frame.width - frame.t - width
                y: frame.topInset + frame.r
                width: frame.bw
                height: Math.max(0, frame.innerH - frame.r * 2)
                color: Theme.workareaBorderColor
            }

            Rectangle { width: frame.leftRail; height: parent.height; color: rootItem.frameColor }
            Rectangle { x: parent.width - width; width: frame.t; height: parent.height; color: rootItem.frameColor }
            Rectangle { width: parent.width; height: frame.topInset; color: rootItem.frameColor }
            Rectangle { y: parent.height - height; width: parent.width; height: frame.bottomInset; color: rootItem.frameColor }
        }
    }

    // Reserve the horizontal rail opposite the active bar and both side rails.
    Base.LayerWindow {
        id: horizontalReservation
        screen: rootItem.modelData
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Top
        exclusionMode: ExclusionMode.Normal
        anchors { top: !ChromeLayout.topBarMode; bottom: ChromeLayout.topBarMode; left: true; right: true }
        exclusiveZone: rootItem.sideInset
        implicitHeight: rootItem.sideInset
        mask: Region {}
        visible: rootItem.sideInset > 0 && (!ChromeLayout.topBarMode || ScreenGeometry.dockbarReservation(rootItem.modelData.name) === 0)
    }

    Base.LayerWindow {
        id: leftReservation
        screen: rootItem.modelData
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Top
        exclusionMode: ExclusionMode.Normal
        anchors { top: true; bottom: true; left: true }
        exclusiveZone: ScreenGeometry.reservedLeft
        implicitWidth: ScreenGeometry.reservedLeft
        mask: Region {}
        visible: ScreenGeometry.reservedLeft > 0
    }

    Base.LayerWindow {
        id: rightReservation
        screen: rootItem.modelData
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Top
        exclusionMode: ExclusionMode.Normal
        anchors { top: true; bottom: true; right: true }
        exclusiveZone: ScreenGeometry.rightInset
        implicitWidth: ScreenGeometry.rightInset
        mask: Region {}
        visible: rootItem.sideInset > 0
    }
}
