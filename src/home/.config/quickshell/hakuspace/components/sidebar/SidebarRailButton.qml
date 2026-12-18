import QtQuick
import "../../services"
import "../base" as Base

SidebarMorphButton {
    id: root
    property string tooltip: ""
    property Item tooltipHost: null
    radius: width / 2
    fontSize: Math.round(width * 0.45)
    selectedOverridesHover: false

    Base.FloatingTooltip {
        target: root
        text: root.tooltip
        active: root.hovered && root.tooltip.length > 0
        immediate: true
        x: root.width + Theme.floatingTooltipOffset * 2
        y: (root.height - height) / 2
    }
}
