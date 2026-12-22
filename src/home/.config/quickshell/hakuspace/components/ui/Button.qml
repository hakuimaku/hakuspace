import QtQuick
import "../../services"
import "../motion" as Motion
import "../base" as Base

Motion.MorphButton {
    id: root

    property string variant: "tonal"
    property string size: "md"
    property string icon: ""
    property int iconSize: size === "sm" ? Theme.iconSm : (size === "lg" ? Theme.iconLg : Theme.iconMd)
    property int fontWeight: Font.Medium
    property real horizontalPadding: iconOnly ? 0 : (size === "sm" ? Theme.spaceSm : Theme.spaceMd)
    property real contentSpacing: Theme.spaceXs
    property string tooltip: ""
    property bool tooltipImmediate: false
    property bool reducedMotion: false
    property string hoverScale: "normal"
    property bool bordered: false
    property int borderWidth: Theme.controlBorderWidth
    property color borderColor: Theme.borderSubtle
    property color focusBorderColor: Theme.borderFocus
    readonly property bool iconOnly: icon.length > 0 && text.length === 0
    readonly property int effectiveBorderWidth: (bordered || focused) ? borderWidth : 0
    readonly property color effectiveBorderColor: focused ? focusBorderColor : borderColor

    customContent: true
    fontSize: size === "sm" ? Theme.fontSm : Theme.fontMd
    implicitHeight: size === "sm" ? Theme.compactControlHeight
        : size === "lg" ? Theme.comfortableControlHeight
        : Theme.controlHeight
    implicitWidth: iconOnly ? implicitHeight : Math.max(implicitHeight, contentRow.implicitWidth + horizontalPadding * 2)
    radius: variant === "pill" ? height / 2 : Theme.radiusMd
    border.width: expandedVisual ? 0 : effectiveBorderWidth
    border.color: effectiveBorderColor
    expandedBorderWidth: effectiveBorderWidth
    expandedBorderColor: effectiveBorderColor

    idleColor: variant === "accent" ? Theme.accent
        : variant === "danger" ? Theme.dangerFill
        : variant === "ghost" ? "transparent"
        : Theme.surfaceControl
    hoverColor: idleColor
    pressedColor: variant === "accent" ? Qt.darker(Theme.accent, 1.12)
        : variant === "danger" ? Qt.darker(Theme.dangerFill, 1.12)
        : variant === "ghost" ? Theme.surfaceControl
        : Theme.hoverMuted
    selectedColor: variant === "danger" ? Theme.dangerFill : Theme.accent
    focusColor: idleColor

    foregroundColor: variant === "accent" ? Theme.onAccentColor
        : variant === "danger" ? Theme.onDangerColor
        : Theme.fg
    hoverForegroundColor: variant === "accent" ? Theme.onAccentColor
        : variant === "danger" ? Theme.onDangerColor
        : Theme.fg
    pressedForegroundColor: hoverForegroundColor
    selectedForegroundColor: variant === "danger" ? Theme.onDangerColor : Theme.onAccentColor
    focusForegroundColor: hoverForegroundColor

    hoverScaleDelta: reducedMotion ? 0 : Theme.hoverScaleDelta(hoverScale)
    pressScaleDelta: reducedMotion ? 0 : Theme.controlPressScaleDelta
    hoverXScaleDelta: 0
    disabledOpacity: Theme.disabledOpacity

    activeFocusOnTab: enabled && interactive
    focused: activeFocus
    Accessible.role: Accessible.Button
    Accessible.name: text.length > 0 ? text : tooltip
    Accessible.onPressAction: if (enabled && interactive) clicked()
    Keys.onReturnPressed: event => { if (enabled && interactive) { clicked(); event.accepted = true } }
    Keys.onEnterPressed: event => { if (enabled && interactive) { clicked(); event.accepted = true } }
    Keys.onSpacePressed: event => { if (enabled && interactive) { clicked(); event.accepted = true } }

    Row {
        id: contentRow
        z: 1
        anchors.centerIn: parent
        spacing: (root.icon.length > 0 && root.text.length > 0) ? root.contentSpacing : 0

        Text {
            visible: root.icon.length > 0
            text: root.icon
            color: root.foreground
            anchors.verticalCenter: parent.verticalCenter
            font.family: Theme.iconFontFamily
            font.pixelSize: root.iconSize
        }

        Text {
            visible: root.text.length > 0
            text: root.text
            color: root.foreground
            anchors.verticalCenter: parent.verticalCenter
            font.family: Theme.fontFamily
            font.pixelSize: root.fontSize
            font.weight: root.fontWeight
        }
    }

    Loader {
        active: root.tooltip.length > 0
        sourceComponent: Base.FloatingTooltip {
            target: root
            text: root.tooltip
            immediate: root.tooltipImmediate
            active: root.hovered && root.enabled && root.visible
        }
    }
}
