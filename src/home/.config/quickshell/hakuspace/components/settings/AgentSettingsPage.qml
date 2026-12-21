pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import "../../services"

SettingsCategoryPage {
    id: root
    category: "Agent"
    property bool confirmClone: false
    Component.onCompleted: AgentSettingsStore.reload()

    function titleFor(key) {
        return key.split("_").map(word => word.charAt(0).toUpperCase() + word.slice(1)).join(" ")
    }

    component Action: SettingsActionButton {
        id: button
        width: Math.max(Theme.controlHeight * 2, label.advanceWidth + Theme.cardPadding * 2)
        height: Theme.controlHeight
        activeFocusOnTab: true
        focused: activeFocus
        Keys.onReturnPressed: clicked()
        Keys.onSpacePressed: clicked()
        TextMetrics { id: label; font.family: Theme.fontFamily; font.pixelSize: Theme.fontSize; text: button.text }
    }

    component Hint: Text {
        width: parent.width
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSize - 1
        color: Theme.fgDescription
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
    }

    headerContent: Component {
        Column {
            spacing: Theme.spaceSm
            Flow {
                width: parent.width
                spacing: Theme.spaceSm
                Action {
                    objectName: "agentCheckout"
                    text: AgentService.sourceState === "missing" ? "Clone" : "Update"
                    enabled: !!AgentService.sourceState && !AgentService.busy && !AgentSettingsStore.anyBusy && !AgentSettingsStore.dirty
                    onClicked: {
                        root.confirmClone = false
                        AgentSettingsStore.checkout(AgentService.sourceState === "missing" ? "clone" : "update")
                    }
                }
                Action {
                    objectName: "agentReclone"
                    visible: AgentSettingsStore.canReclone
                    text: root.confirmClone ? "Confirm clone again" : "Clone again"
                    enabled: !AgentService.busy && !AgentSettingsStore.anyBusy && !AgentSettingsStore.dirty
                    onClicked: {
                        if (root.confirmClone) AgentSettingsStore.checkout("reclone")
                        root.confirmClone = !root.confirmClone
                    }
                }
                Action {
                    visible: !AgentService.unavailable
                    objectName: "agentApply"
                    text: AgentSettingsStore.saving ? "Saving…" : "Apply"
                    selected: enabled
                    enabled: AgentSettingsStore.dirty && AgentSettingsStore.valid && !AgentSettingsStore.anyBusy
                    onClicked: AgentSettingsStore.apply()
                }
                Action {
                    text: AgentSettingsStore.dirty ? "Discard and reload" : "Reload"
                    enabled: !AgentSettingsStore.anyBusy
                    onClicked: { root.confirmClone = false; AgentSettingsStore.reload(true) }
                }
            }
            Hint {
                text: AgentService.checkout
            }
            Hint {
                visible: !!text
                text: AgentSettingsStore.checkoutError || AgentSettingsStore.checkoutNotice
                color: AgentSettingsStore.checkoutError ? Theme.danger : Theme.fg
            }
            Hint {
                text: root.confirmClone ? "Replace the checkout after downloading and checking a fresh copy?"
                    : AgentSettingsStore.updating ? "Updating source…"
                    : AgentService.unavailable ? AgentService.setupHint
                    : AgentSettingsStore.error || (AgentSettingsStore.loading ? "Reading Tensey Agent settings…"
                    : AgentSettingsStore.notice || (AgentSettingsStore.dirty ? "Unsaved changes" : "Tensey Agent"))
                color: AgentSettingsStore.error && AgentService.sourceState !== "missing" ? Theme.danger : Theme.fg
            }
            Hint {
                visible: AgentSettingsStore.restartFields.length > 0
                text: "Runtime restart needed after applying " + AgentSettingsStore.restartFields.join(", ")
            }
        }
    }

    trailingContent: Component {
        Column {
            spacing: Theme.sectionGap
            enabled: AgentSettingsStore.ready && !AgentSettingsStore.anyBusy
            Repeater {
                model: AgentService.unavailable ? [] : Object.keys(AgentSettingsStore.fields)
                delegate: SettingsSectionCard {
                    id: group
                    required property string modelData
                    width: parent.width
                    title: root.titleFor(modelData)
                    Repeater {
                        model: Object.keys(AgentSettingsStore.fields[group.modelData] || {})
                        delegate: Column {
                            id: row
                            required property string modelData
                            readonly property string section: group.modelData
                            readonly property string path: section + "." + modelData
                            readonly property var field: AgentSettingsStore.fields[section][modelData]
                            readonly property var value: AgentSettingsStore.read(section, modelData)
                            width: parent.width
                            spacing: Theme.spaceXs

                            function update(value) { AgentSettingsStore.edit(section, modelData, value) }

                            Row {
                                width: parent.width
                                spacing: Theme.spaceSm
                                Hint {
                                    width: parent.width - reset.width - parent.spacing
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.titleFor(row.modelData) + (row.field.restart_required ? "  ·  Restart" : "")
                                    color: Theme.fg
                                    font.pixelSize: Theme.fontSize
                                    font.weight: Font.DemiBold
                                }
                                Action {
                                    id: reset
                                    text: "Reset"
                                    enabled: String(row.value) !== String(row.field.default)
                                    onClicked: row.update(row.field.default)
                                }
                            }
                            Hint {
                                text: {
                                    const field = row.field
                                    const limits = []
                                    if (field.minimum !== undefined) limits.push("≥ " + field.minimum)
                                    if (field.exclusive_minimum !== undefined) limits.push("> " + field.exclusive_minimum)
                                    if (field.maximum !== undefined) limits.push("≤ " + field.maximum)
                                    return [field.description, ...limits].join("  ·  ")
                                }
                            }
                            Loader {
                                width: parent.width
                                sourceComponent: row.field.enum ? choices : row.field.type === "boolean" ? toggle : editor
                            }
                            Component {
                                id: choices
                                SettingsChoiceRow {
                                    objectName: row.path
                                    height: Theme.controlHeight
                                    options: row.field.enum.map(v => ({label: v, value: v}))
                                    value: row.value
                                    shortcutTarget: root.shortcutTarget
                                    onChosen: value => row.update(value)
                                }
                            }
                            Component {
                                id: toggle
                                SettingsSwitch {
                                    objectName: row.path
                                    Accessible.name: row.path
                                    checked: row.value === true
                                    shortcutTarget: root.shortcutTarget
                                    onToggled: value => row.update(value)
                                }
                            }
                            Component {
                                id: editor
                                TextArea {
                                    objectName: row.path
                                    Accessible.name: row.path
                                    property bool settingsNavItem: true
                                    property string settingsNavRole: "control"
                                    text: String(row.value ?? "")
                                    textFormat: TextEdit.PlainText
                                    wrapMode: TextEdit.Wrap
                                    color: Theme.fg
                                    selectionColor: Theme.accent
                                    selectedTextColor: Theme.onAccentColor
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSize
                                    selectByMouse: true
                                    padding: Theme.spaceSm
                                    background: Rectangle {
                                        color: Theme.surface
                                        radius: Theme.radius
                                        border.color: parent.activeFocus ? Theme.accent : Theme.hoverMuted
                                    }
                                    onTextChanged: if (activeFocus && text !== String(row.value)) row.update(text)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
