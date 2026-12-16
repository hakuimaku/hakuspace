import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import "../services"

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
    PanelWindow {
        id: visualWindow
        screen: rootItem.modelData
        anchors { top: true; bottom: true; left: true; right: true }
        color: "transparent"
        visible: rootItem.cornerRadius > 0 || rootItem.sideInset > 0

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
            Repeater {
                model: 4
                delegate: Shape {
                    required property int index
                    width: frame.r; height: frame.r
                    x: index === 1 || index === 2 ? frame.width - frame.t - width : frame.leftRail
                    y: index >= 2 ? frame.height - frame.bottomInset - height : frame.topInset
                    rotation: index * 90
                    transformOrigin: Item.Center
                    visible: frame.r > 0
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        fillColor: rootItem.frameColor; strokeColor: "transparent"
                        startX: 0; startY: 0
                        PathLine { x: frame.r; y: 0 }
                        PathArc { x: 0; y: frame.r; radiusX: frame.r; radiusY: frame.r; direction: PathArc.Counterclockwise }
                        PathLine { x: 0; y: 0 }
                    }
                }
            }
            Rectangle { width: frame.leftRail; height: parent.height; color: rootItem.frameColor }
            Rectangle { x: parent.width - width; width: frame.t; height: parent.height; color: rootItem.frameColor }
            Rectangle { width: parent.width; height: frame.topInset; color: rootItem.frameColor }
            Rectangle { y: parent.height - height; width: parent.width; height: frame.bottomInset; color: rootItem.frameColor }
        }
    }

    // Reserve the horizontal rail opposite the active bar and both side rails.
    PanelWindow {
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

    PanelWindow {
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

    PanelWindow {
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
