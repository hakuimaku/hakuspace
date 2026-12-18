import QtQuick
import "../../services"
import "../base" as Base

Item {
    id: root
    anchors.fill: parent
    enabled: false
    z: 100

    readonly property bool surfaceReady: !!(root.parent && root.parent.isFullyOpen)
    readonly property Item targetItem: DashboardTooltip.currentTarget
    property real relX: 0
    property real relY: 0

    Connections {
        target: root.parent
        function onMorphProgressChanged() {
            if (root.parent && root.parent.morphProgress < 0.95) DashboardTooltip.dismiss()
        }
    }

    function updateRelativePosition() {
        var target = root.targetItem
        if (!target) return
        try {
            var pt = target.mapToItem(root, 0, 0)
            var tw = target.width || 0
            var th = target.height || 0
            var pad = 12
            var minX = pad
            var maxX = (root.parent && root.parent.currentBodyWidth > 0)
                ? Math.min(root.width, root.parent.currentBodyWidth) - pad
                : root.width - pad
            var originY = (root.parent && root.parent.contentOriginY !== undefined)
                ? Math.max(0, root.parent.contentOriginY) : 0
            var minY = originY + pad
            var maxY = (root.parent && root.parent.currentBodyHeight > 0)
                ? Math.min(root.height, originY + root.parent.currentBodyHeight) - pad
                : root.height - pad

            var tx, ty
            if (DashboardTooltip.placement === "right") {
                tx = pt.x + tw + 10
                if (tx + bubble.width > maxX) {
                    var flippedLeft = pt.x - bubble.width - 10
                    if (flippedLeft >= minX) tx = flippedLeft
                }
                tx = Math.max(minX, Math.min(tx, Math.max(minX, maxX - bubble.width)))
                ty = pt.y + (th - bubble.height) / 2
                ty = Math.max(minY, Math.min(ty, Math.max(minY, maxY - bubble.height)))
            } else {
                tx = pt.x + (tw - bubble.width) / 2
                ty = pt.y + th + Theme.floatingTooltipOffset
                tx = Math.max(minX, Math.min(tx, Math.max(minX, maxX - bubble.width)))
                if (ty + bubble.height > maxY) ty = Math.max(minY, pt.y - bubble.height - Theme.floatingTooltipOffset)
                ty = Math.max(minY, Math.min(ty, Math.max(minY, maxY - bubble.height)))
            }
            root.relX = Math.round(tx - pt.x)
            root.relY = Math.round(ty - pt.y)
        } catch (e) {
            DashboardTooltip.dismiss()
        }
    }

    Connections {
        target: DashboardTooltip
        function onActiveChanged() { if (DashboardTooltip.active) root.updateRelativePosition() }
        function onCurrentTextChanged() { if (DashboardTooltip.active) root.updateRelativePosition() }
        function onPlacementChanged() { if (DashboardTooltip.active) root.updateRelativePosition() }
    }

    Base.FloatingTooltip {
        id: bubble
        target: root.targetItem
        text: DashboardTooltip.currentText
        active: DashboardTooltip.active && !!root.targetItem && root.surfaceReady
        x: root.relX
        y: root.relY
    }
}
