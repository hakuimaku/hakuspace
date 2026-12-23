import QtQuick
import "../../services"
import "../base" as Base

SidebarMorphButton {
    id: root
    property string tooltip: ""
    property Item tooltipHost: null
    radius: width / 2
    fontFamily: Theme.iconFontFamily
    fontSize: Math.max(Theme.iconMd, Math.round(width * 0.5))
    hoverColor: Theme.accent
    hoverForegroundColor: Theme.onAccentColor
    pressedColor: Theme.accent
    pressedForegroundColor: Theme.onAccentColor
    selectedOverridesHover: true

    Base.FloatingTooltip {
        target: root
        text: root.tooltip
        active: root.hovered && root.tooltip.length > 0
        immediate: true
        placement: "right"
        offset: Theme.floatingTooltipOffset * 2
        boundsItem: root.tooltipHost
    }
}
