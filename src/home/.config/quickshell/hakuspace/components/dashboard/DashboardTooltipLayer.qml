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

    Connections {
        target: root.parent
        function onMorphProgressChanged() {
            if (root.parent && root.parent.morphProgress < 0.95) DashboardTooltip.dismiss()
        }
    }

    Item {
        id: tooltipBounds
        y: root.parent ? Math.max(0, root.parent.contentOriginY) : 0
        width: root.parent ? Math.min(root.width, root.parent.currentBodyWidth) : root.width
        height: root.parent ? Math.min(root.height - y, root.parent.currentBodyHeight) : root.height
    }

    Base.FloatingTooltip {
        id: bubble
        target: root.targetItem
        text: DashboardTooltip.currentText
        active: DashboardTooltip.active && !!root.targetItem && root.surfaceReady
        boundsItem: tooltipBounds
        placement: DashboardTooltip.placement
    }
}
