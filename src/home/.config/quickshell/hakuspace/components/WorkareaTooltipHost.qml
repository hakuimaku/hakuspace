import QtQuick
import Quickshell
import Quickshell.Wayland
import "../services"
import "base" as Base

// Demand-loaded workarea Flare host for status-bar tooltips so idle bars stay narrow.
Base.LayerWindow {
    id: root
    required property var modelData
    readonly property string outputName: modelData ? modelData.name : ""
    readonly property bool ownsTooltip: !!outputName
        && TooltipManager.activeEdge.length > 0
        && TooltipManager.activeScreenName === outputName
    readonly property bool hostActive: ownsTooltip && TooltipManager.shown
    readonly property bool releaseReady: !hostActive && !ownsTooltip && tooltipLayer.menuHeight <= 0.1

    property string latchedEdge: ChromeLayout.statusEdge
    property real latchedAttachOffset: 0
    property var latchedAnchorRect: null

    readonly property string edge: ownsTooltip ? TooltipManager.activeEdge : latchedEdge
    readonly property real attachOffset: ownsTooltip ? TooltipManager.activeAttachOffset : latchedAttachOffset

    function computeAnchorRect() {
        var cur = TooltipManager.current
        var target = cur ? cur.target : null
        var win = TooltipManager.activeWindow
        if (!target || !win || !root.modelData || !win.screen || win.screen.name !== root.outputName)
            return latchedAnchorRect
        try {
            var pt = target.mapToItem(null, target.width / 2, target.height / 2)
            var mx = (win.margins && win.margins.left) ? win.margins.left : 0
            var my = (win.margins && win.margins.top) ? win.margins.top : 0
            return { x: pt.x - target.width / 2 + mx, y: pt.y - target.height / 2 + my, width: target.width, height: target.height }
        } catch (e) {
            return latchedAnchorRect
        }
    }

    function syncLatched() {
        if (!ownsTooltip) return
        latchedEdge = TooltipManager.activeEdge
        latchedAttachOffset = TooltipManager.activeAttachOffset
        latchedAnchorRect = computeAnchorRect()
    }

    Component.onCompleted: syncLatched()
    onOwnsTooltipChanged: syncLatched()
    Connections {
        target: TooltipManager
        function onCurrentChanged() { root.syncLatched() }
        function onShownChanged() { root.syncLatched() }
        function onActiveAttachOffsetChanged() { root.syncLatched() }
    }

    screen: root.modelData
    anchors {
        top: root.edge === "top" || root.edge === "left"
        bottom: root.edge === "bottom" || root.edge === "left"
        left: true
        right: root.edge !== "left"
    }
    margins.top: root.edge === "top" ? Math.round(root.attachOffset) : 0
    margins.bottom: root.edge === "bottom" ? Math.round(root.attachOffset) : 0
    implicitWidth: root.edge === "left"
        ? Math.min(root.modelData ? root.modelData.width : Theme.workareaTooltipMaxWidth + 80,
            Math.ceil(root.attachOffset + Theme.workareaTooltipMaxWidth + ScreenGeometry.borderThickness * 2))
        : Math.max(1, root.modelData ? root.modelData.width : 1)
    implicitHeight: root.edge === "left"
        ? Math.max(1, root.modelData ? root.modelData.height : 1)
        : Theme.workareaTooltipAreaHeight

    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "hakuspace-workarea-tooltip"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    color: "transparent"
    visible: root.hostActive || tooltipLayer.menuHeight > 0.1
    mask: Region {}

    Base.TooltipLayer {
        id: tooltipLayer
        objectName: "workarea-tooltip-layer"
        externalHost: true
        externalShown: root.hostActive
        externalAnchorRect: root.ownsTooltip ? root.computeAnchorRect() : root.latchedAnchorRect
        screenName: root.outputName
        leftAttached: root.edge === "left"
        bottomAttached: root.edge === "bottom"
        sideAttachmentX: root.attachOffset
        tipAreaHeight: Theme.workareaTooltipAreaHeight
        y: root.edge === "bottom" ? parent.height : 0
        width: parent.width
        height: root.edge === "left" ? parent.height : Theme.workareaTooltipAreaHeight
    }
}
