import QtQuick
import QtQuick.Controls
import "../../services"
import "SettingsValueLogic.js" as Logic

Column {
    id: root
    required property var descriptor
    property int value: 0
    property Item shortcutTarget: null
    property string unit: value >= 60 && value % 60 === 0 ? "min" : "sec"
    readonly property int stepSeconds: descriptor.step || 1
    readonly property int buttonDelta: unit === "min" ? Math.max(60, Math.ceil(60 / stepSeconds) * stepSeconds) : stepSeconds
    readonly property real controlHeight: Theme.comfortableControlHeight
    readonly property string displayNumber: unit === "min" ? String(Math.round(value / 60)) : String(value)
    signal edited(int value)
    spacing: Theme.spaceXs

    function clampAndSnap(seconds) {
        var minVal = Number(descriptor.min)
        var maxVal = Number(descriptor.max)
        if (!Number.isFinite(minVal)) minVal = 0
        if (!Number.isFinite(maxVal)) maxVal = 86400
        var snapped = Math.round(seconds / stepSeconds) * stepSeconds
        return Math.max(minVal, Math.min(maxVal, snapped))
    }

    function commitText(raw) {
        var trimmed = String(raw || "").trim()
        if (!trimmed) return false
        var parsed = /^[0-9]+(?:\.[0-9]+)?$/.test(trimmed)
            ? Logic.parseDuration(trimmed + " " + unit, descriptor)
            : Logic.parseDuration(trimmed, descriptor)
        if (parsed === null) return false
        if (parsed !== value) edited(parsed)
        return true
    }

    function stepBy(direction) {
        var next = clampAndSnap(value + direction * buttonDelta)
        if (next !== value) edited(next)
    }

    onValueChanged: {
        if (unit === "min" && value % 60 !== 0) unit = "sec"
        field.text = displayNumber
    }
    onUnitChanged: field.text = displayNumber

    Row {
        spacing: Theme.spaceSm

        Rectangle {
            width: Math.min(200, Math.max(148, root.width - unitChoice.width - parent.spacing))
            height: root.controlHeight
            radius: height / 2
            color: Theme.hoverMuted
            border.width: field.activeFocus ? 1 : 0
            border.color: Theme.accent

            SettingsActionButton {
                id: minusButton
                anchors {
                    left: parent.left
                    leftMargin: 4
                    verticalCenter: parent.verticalCenter
                }
                width: root.controlHeight - 8
                height: width
                radius: height / 2
                text: "−"
                fontSize: Theme.fontSize + 2
                enabled: root.enabled && root.value > root.descriptor.min
                idleColor: "transparent"
                hoverColor: idleColor
                pressedColor: Theme.surfaceHighlight(1.28)
                hoverScaleDelta: Theme.controlHoverScaleDelta
                hoverXScaleDelta: 0
                activeFocusOnTab: true
                focused: activeFocus
                Accessible.name: "Decrease " + root.descriptor.label
                Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                onClicked: root.stepBy(-1)
                Keys.onReturnPressed: clicked()
                Keys.onSpacePressed: clicked()
            }

            TextField {
                id: field
                ContextMenu.menu: null
                property bool settingsNavItem: true
                property string settingsNavRole: "input"
                anchors {
                    left: minusButton.right
                    right: plusButton.left
                    top: parent.top
                    bottom: parent.bottom
                }
                padding: 0
                horizontalAlignment: TextInput.AlignHCenter
                verticalAlignment: TextInput.AlignVCenter
                text: root.displayNumber
                color: acceptable ? Theme.fg : Theme.accent
                readonly property bool acceptable: {
                    var trimmed = String(text || "").trim()
                    if (!trimmed) return false
                    return (/^[0-9]+(?:\.[0-9]+)?$/.test(trimmed)
                        ? Logic.parseDuration(trimmed + " " + root.unit, root.descriptor)
                        : Logic.parseDuration(trimmed, root.descriptor)) !== null
                }
                inputMethodHints: Qt.ImhFormattedNumbersOnly
                selectByMouse: true
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize
                font.weight: Font.Medium
                Accessible.name: root.descriptor.label + " (" + root.unit + ")"
                Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                background: null
                onEditingFinished: {
                    if (!root.commitText(text)) text = root.displayNumber
                }
            }

            SettingsActionButton {
                id: plusButton
                anchors {
                    right: parent.right
                    rightMargin: 4
                    verticalCenter: parent.verticalCenter
                }
                width: root.controlHeight - 8
                height: width
                radius: height / 2
                text: "+"
                fontSize: Theme.fontSize + 2
                enabled: root.enabled && root.value < root.descriptor.max
                idleColor: "transparent"
                hoverColor: idleColor
                pressedColor: Theme.surfaceHighlight(1.28)
                hoverScaleDelta: Theme.controlHoverScaleDelta
                hoverXScaleDelta: 0
                activeFocusOnTab: true
                focused: activeFocus
                Accessible.name: "Increase " + root.descriptor.label
                Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                onClicked: root.stepBy(1)
                Keys.onReturnPressed: clicked()
                Keys.onSpacePressed: clicked()
            }
        }

        SettingsChoiceRow {
            id: unitChoice
            width: 96
            height: root.controlHeight
            compactTrigger: true
            triggerCenterTitle: true
            options: [{value: "sec", label: "sec"}, {value: "min", label: "min"}]
            value: root.unit
            shortcutTarget: root.shortcutTarget
            Accessible.name: root.descriptor.label + " unit"
            onChosen: nextUnit => {
                if (nextUnit === root.unit) return
                root.unit = nextUnit
                if (nextUnit === "min" && root.value % 60 !== 0) {
                    var rounded = root.clampAndSnap(Math.max(60, Math.round(root.value / 60) * 60))
                    if (rounded !== root.value) root.edited(rounded)
                }
            }
        }
    }

    Text {
        visible: !field.acceptable
        text: "Range: " + root.descriptor.min + "–" + root.descriptor.max + " sec (step " + root.stepSeconds + ")"
        color: Theme.accent
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSize - 2
    }
}
