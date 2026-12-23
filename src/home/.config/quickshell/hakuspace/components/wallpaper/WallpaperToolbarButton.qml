import QtQuick
import "../../services"
import "../motion" as Motion
import "../base" as Base
import "../ui" as UI

// Icon and label fonts stay independent while the hitbox and padding remain stable.
Motion.MorphButton {
    id: root
    property string caption: ""
    property string icon: ""
    property string description: caption
    property bool showTooltip: true
    property bool useSettingsTooltip: false
    property real horizontalPadding: 12
    property real iconSize: Theme.iconMd
    readonly property bool wallpaperTooltipTarget: !useSettingsTooltip
    customContent: true
    text: ""
    fontSize: Theme.fontSm
    implicitWidth: Math.max(height, buttonContent.implicitWidth + horizontalPadding * 2)
    implicitHeight: Math.max(24, Math.floor(Theme.topBarHeight - 12))
    height: implicitHeight
    expandedVisual: false
    hoverXScaleDelta: 0
    pressXScaleDelta: 0
    hoverScaleDelta: 0.05
    pressScaleDelta: Theme.controlPressScaleDelta
    radius: Math.min(8, height / 2)
    idleColor: "transparent"
    hoverColor: Theme.accent
    hoverForegroundColor: Theme.onAccentColor
    pressedColor: Theme.accent
    pressedForegroundColor: Theme.onAccentColor
    selectedColor: Theme.accent
    selectedForegroundColor: Theme.onAccentColor
    focusColor: selected ? selectedColor : hoverColor
    focusForegroundColor: selected ? selectedForegroundColor : hoverForegroundColor
    selectedOverridesHover: true
    border.width: 0
    activeFocusOnTab: enabled && interactive
    focused: activeFocus
    Accessible.role: Accessible.Button
    Accessible.name: description
    Accessible.onPressAction: if (enabled && interactive) clicked()
    Keys.onReturnPressed: if (enabled && interactive) clicked()
    Keys.onEnterPressed: if (enabled && interactive) clicked()
    Keys.onSpacePressed: if (enabled && interactive) clicked()
    Row {
        id: buttonContent
        objectName: "wallpaper-button-content"
        z: 1
        anchors.centerIn: parent
        spacing: root.icon && root.caption ? 6 : 0
        Text {
            visible: root.icon.length > 0
            text: root.icon
            color: root.foreground
            anchors.verticalCenter: parent.verticalCenter
            font.family: Theme.iconFontFamily
            font.pixelSize: root.iconSize
        }
        Text {
            visible: root.caption.length > 0
            text: root.caption
            color: root.foreground
            anchors.verticalCenter: parent.verticalCenter
            font.family: Theme.fontFamily
            font.pixelSize: root.fontSize
        }
    }
    Base.HTooltip {
        target: root
        text: root.description
        active: !root.useSettingsTooltip && root.showTooltip && root.hovered && root.enabled && root.visible
    }
    Loader {
        objectName: "wallpaper-settings-tooltip-loader"
        active: root.useSettingsTooltip
        sourceComponent: UI.Tooltip {
            objectName: "wallpaper-settings-tooltip"
            target: root
            text: root.description
            active: root.showTooltip && root.hovered && root.enabled && root.visible
        }
    }
}
