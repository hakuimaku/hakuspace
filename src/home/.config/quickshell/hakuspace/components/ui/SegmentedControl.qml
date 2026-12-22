import QtQuick
import "../../services"
import "../motion" as Motion

Rectangle {
    id: root

    required property var options
    property var value: undefined
    property bool compact: false
    property bool pill: false
    property string hoverScale: "normal"
    property bool bordered: false
    property int borderWidth: Theme.controlBorderWidth
    property color borderColor: Theme.borderSubtle
    property Item shortcutTarget: null

    signal chosen(var value)

    readonly property var normalizedOptions: {
        var list = root.options || []
        var out = []
        for (var i = 0; i < list.length; ++i) {
            var item = list[i]
            if (item !== null && typeof item === "object") {
                out.push({
                    value: item.value !== undefined ? item.value : item.label,
                    label: item.label !== undefined ? String(item.label) : String(item.value),
                    icon: item.icon ? String(item.icon) : ""
                })
            } else {
                var text = item !== undefined && item !== null ? String(item) : ""
                out.push({
                    value: item,
                    label: text,
                    icon: ""
                })
            }
        }
        return out
    }

    implicitHeight: (compact ? Theme.controlHeight : Theme.comfortableControlHeight) + Theme.spaceXs * 2
    height: implicitHeight
    radius: pill ? height / 2 : Theme.radiusMd
    color: Theme.surfaceQuiet
    border.width: bordered ? borderWidth : 0
    border.color: borderColor
    opacity: enabled ? 1 : Theme.disabledOpacity

    Item {
        id: lane
        anchors.fill: parent
        anchors.margins: Theme.spaceXs

        Motion.SelectionPill {
            targetIndex: root.normalizedOptions.findIndex(option => option.value === root.value)
            slotCount: root.normalizedOptions.length
            slotSpacing: segments.spacing
            shown: targetIndex >= 0 && slotCount > 0
            radius: root.pill ? lane.height / 2 : Theme.radiusSm
            duration: HAnimation.spatial
            trailFactor: HAnimation.trailFactor
            z: 0
        }

        Row {
            id: segments
            anchors.fill: parent
            spacing: Theme.spaceXs
            z: 1

            Repeater {
                model: root.normalizedOptions
                delegate: Motion.MorphButton {
                    id: segment
                    required property var modelData
                    readonly property int count: Math.max(1, root.normalizedOptions.length)

                    width: Math.max(0, (segments.width - segments.spacing * (count - 1)) / count)
                    height: segments.height
                    radius: root.pill ? height / 2 : Theme.radiusSm
                    customContent: true
                    text: ""
                    selected: root.value === modelData.value
                    selectedOverridesHover: true
                    disabledOpacity: 1
                    idleColor: "transparent"
                    hoverColor: "transparent"
                    pressedColor: "transparent"
                    selectedColor: "transparent"
                    focusColor: "transparent"
                    foregroundColor: Theme.fgDim
                    selectedForegroundColor: Theme.onAccentColor
                    hoverForegroundColor: selected ? Theme.onAccentColor : Theme.fg
                    pressedForegroundColor: hoverForegroundColor
                    focusForegroundColor: hoverForegroundColor
                    hoverScaleDelta: Theme.hoverScaleDelta(root.hoverScale)
                    pressScaleDelta: Theme.controlPressScaleDelta
                    hoverXScaleDelta: 0
                    activeFocusOnTab: root.enabled
                    focused: activeFocus
                    Accessible.role: Accessible.RadioButton
                    Accessible.name: modelData.label
                    Accessible.checked: selected
                    Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                    onClicked: root.chosen(modelData.value)
                    Keys.onReturnPressed: if (root.enabled) clicked()
                    Keys.onEnterPressed: if (root.enabled) clicked()
                    Keys.onSpacePressed: if (root.enabled) clicked()

                    Row {
                        z: 1
                        anchors.centerIn: parent
                        spacing: (segment.modelData.icon.length > 0 && segment.modelData.label.length > 0) ? Theme.spaceXs : 0

                        Text {
                            visible: segment.modelData.icon.length > 0
                            anchors.verticalCenter: parent.verticalCenter
                            text: segment.modelData.icon
                            color: segment.foreground
                            font.family: Theme.iconFontFamily
                            font.pixelSize: root.compact ? Theme.iconSm : Theme.iconMd
                        }

                        Text {
                            visible: segment.modelData.label.length > 0
                            anchors.verticalCenter: parent.verticalCenter
                            text: segment.modelData.label
                            color: segment.foreground
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSm
                            font.weight: segment.selected ? Font.DemiBold : Font.Normal
                        }
                    }
                }
            }
        }
    }
}
