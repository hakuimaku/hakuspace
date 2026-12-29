pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"

SettingsCategoryPage {
    id: root
    category: "Agent"
    property bool confirmClone: false
    property bool confirmDeleteAgent: false
    property bool confirmDeleteLlm: false
    Component.onCompleted: AgentSettingsStore.reload()

    function titleFor(key) {
        return key.split("_").map(word => {
            if (["gpu", "ram", "mb"].includes(word)) return word.toUpperCase()
            if (word === "ctx") return "Context"
            return word.charAt(0).toUpperCase() + word.slice(1)
        }).join(" ")
    }

    readonly property var fieldUnits: ({
        "runtime.threads": "threads",
        "runtime.gpu_layers": "layers",
        "runtime.batch_size": "tokens",
        "runtime.startup_timeout": "s",
        "runtime.request_timeout": "s",
        "inference.top_k": "candidates",
        "inference.repeat_penalty": "×",
        "safety.max_temperature": "°C",
        "safety.temperature_warning_seconds": "s",
        "safety.min_available_ram_mb": "MiB"
    })

    component Action: SettingsActionButton {
        id: button
        width: Math.max(Theme.controlHeight * 2, label.advanceWidth + (button.icon.length > 0 ? button.iconSize + button.contentSpacing : 0) + Theme.cardPadding * 2)
        height: Theme.controlHeight
        idleColor: variant === "danger" ? Theme.dangerFill : Theme.surfaceQuiet
        hoverScaleOnly: true
        hoverXScaleDelta: 0
        activeFocusOnTab: true
        Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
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
        Flow {
            spacing: Theme.spaceSm
            Action {
                objectName: "agentApply"
                visible: !AgentService.unavailable
                text: AgentSettingsStore.saving ? "Saving…" : "Apply"
                selected: enabled
                enabled: AgentSettingsStore.canApply
                onClicked: AgentSettingsStore.apply()
            }
            Action {
                text: AgentSettingsStore.dirty ? "Discard and reload" : "Reload"
                enabled: !AgentSettingsStore.anyBusy
                onClicked: {
                    root.confirmClone = false
                    root.confirmDeleteAgent = false
                    root.confirmDeleteLlm = false
                    AgentSettingsStore.reload(true)
                }
            }
            Hint {
                id: status
                visible: !!text
                width: Math.min(implicitWidth, parent.width)
                maximumLineCount: 1
                elide: Text.ElideRight
                height: Theme.controlHeight
                verticalAlignment: Text.AlignVCenter
                text: AgentService.unavailable ? "" : AgentSettingsStore.error || AgentSettingsStore.notice
                    || (AgentSettingsStore.loading ? "Loading…" : "")
                color: AgentSettingsStore.error ? Theme.danger : Theme.fg
                HoverHandler { id: statusHover }
                SettingsTooltip { target: status; active: statusHover.hovered && status.truncated; text: status.text }
            }
        }
    }

    leadingContent: Component {
        SettingsSectionCard {
            title: "Tensey Agent"
            Hint { text: AgentService.checkout }
            Row {
                width: parent.width
                visible: AgentService.sourceState === "missing"
                spacing: Theme.spaceSm
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(0, parent.width - defaultLlmToggle.width - parent.spacing)
                    spacing: Theme.spaceXs
                    Hint {
                        text: "Install default LLM"
                        color: Theme.fg
                        font.pixelSize: Theme.fontSize
                        font.weight: Font.Medium
                    }
                    Hint {
                        text: "Also download Gemma 4 E2B and llama-server (~3.1 GB) so local chat works right away."
                    }
                }
                SettingsSwitch {
                    id: defaultLlmToggle
                    objectName: "agentInstallWithLlm"
                    anchors.verticalCenter: parent.verticalCenter
                    Accessible.name: "Install default LLM"
                    checked: AgentSettingsStore.installWithDefaultLlm
                    enabled: !AgentService.busy && !AgentSettingsStore.anyBusy
                    shortcutTarget: root.shortcutTarget
                    onToggled: value => AgentSettingsStore.installWithDefaultLlm = value
                }
            }
            Flow {
                width: parent.width
                spacing: Theme.spaceSm
                Action {
                    objectName: "agentCheckout"
                    icon: AgentService.sourceState === "missing" ? UiCatalog.icons.add : UiCatalog.icons.refresh
                    text: {
                        if (AgentSettingsStore.installingLlm) return "Installing LLM…"
                        if (AgentSettingsStore.updating) return "Working…"
                        return AgentService.sourceState === "missing" ? "Install" : "Update"
                    }
                    selected: AgentService.sourceState === "missing" && enabled
                    enabled: !!AgentService.sourceState && !AgentService.busy && !AgentSettingsStore.anyBusy && !AgentSettingsStore.dirty
                    onClicked: {
                        root.confirmClone = false
                        root.confirmDeleteAgent = false
                        root.confirmDeleteLlm = false
                        if (AgentService.sourceState === "missing")
                            AgentSettingsStore.installAgent(AgentSettingsStore.installWithDefaultLlm)
                        else
                            AgentSettingsStore.checkout("update")
                    }
                }
                Action {
                    objectName: "agentInstallDefaultLlm"
                    visible: AgentService.sourceState === "ready" && AgentSettingsStore.llmChecked && !AgentSettingsStore.llmReady && !AgentSettingsStore.installingLlm
                    icon: UiCatalog.icons.add
                    text: "Install Default LLM"
                    selected: enabled
                    enabled: !AgentService.busy && !AgentSettingsStore.anyBusy && !AgentSettingsStore.dirty
                    onClicked: {
                        root.confirmClone = false
                        root.confirmDeleteAgent = false
                        root.confirmDeleteLlm = false
                        AgentSettingsStore.installLlm()
                    }
                }
                Action {
                    objectName: "agentCancelLlm"
                    visible: AgentSettingsStore.installingLlm
                    icon: UiCatalog.icons.close
                    text: AgentSettingsStore.cancellingLlm ? "Cancelling…" : "Cancel"
                    enabled: !AgentSettingsStore.cancellingLlm
                    onClicked: AgentSettingsStore.cancelLlmInstall()
                }
                Action {
                    objectName: "agentReclone"
                    visible: AgentSettingsStore.canReclone
                    text: root.confirmClone ? "Confirm clone again" : "Clone again"
                    enabled: !AgentService.busy && !AgentSettingsStore.anyBusy && !AgentSettingsStore.dirty
                    onClicked: {
                        root.confirmDeleteAgent = false
                        root.confirmDeleteLlm = false
                        if (root.confirmClone) AgentSettingsStore.checkout("reclone")
                        root.confirmClone = !root.confirmClone
                    }
                }
                Action {
                    objectName: "agentDelete"
                    visible: !!AgentService.sourceState && AgentService.sourceState !== "missing" && !AgentSettingsStore.installingLlm
                    text: root.confirmDeleteAgent ? "Confirm delete Tensey" : "Delete Tensey Agent"
                    icon: UiCatalog.icons.trash
                    variant: root.confirmDeleteAgent ? "danger" : "tonal"
                    enabled: !AgentService.busy && !AgentSettingsStore.anyBusy
                    onClicked: {
                        root.confirmClone = false
                        root.confirmDeleteLlm = false
                        if (root.confirmDeleteAgent) AgentSettingsStore.deleteAgent()
                        root.confirmDeleteAgent = !root.confirmDeleteAgent
                    }
                }
                Action {
                    objectName: "agentDeleteLlm"
                    visible: AgentService.sourceState === "missing" && AgentSettingsStore.llmTargets.length > 0
                    text: root.confirmDeleteLlm ? "Confirm delete LLM" : "Delete LLM"
                    icon: UiCatalog.icons.trash
                    variant: root.confirmDeleteLlm ? "danger" : "tonal"
                    enabled: !AgentService.busy && !AgentSettingsStore.anyBusy
                    onClicked: {
                        root.confirmClone = false
                        root.confirmDeleteAgent = false
                        if (root.confirmDeleteLlm) AgentSettingsStore.deleteLlm()
                        root.confirmDeleteLlm = !root.confirmDeleteLlm
                    }
                }
            }
            Rectangle {
                width: parent.width
                height: 6
                radius: 3
                visible: AgentSettingsStore.installingLlm
                color: Theme.surfaceQuiet
                Rectangle {
                    width: parent.width * Math.max(0, Math.min(100, AgentSettingsStore.llmProgressPercent)) / 100
                    height: parent.height
                    radius: parent.radius
                    color: Theme.accent
                }
            }
            Hint {
                visible: !!text
                text: {
                    if (AgentSettingsStore.installingLlm)
                        return AgentSettingsStore.llmProgressText || "Downloading default LLM…"
                    if (root.confirmClone) return "Replace the checkout after checking a fresh copy?"
                    if (root.confirmDeleteAgent) return "Stop Tensey Agent and permanently delete its checkout, config, history, memory, cache, and runtime files?"
                    if (root.confirmDeleteLlm) return "Permanently delete these LLM directories/files?\n" + AgentSettingsStore.llmTargets.map(item => "• " + item.path).join("\n")
                    if (AgentSettingsStore.checkoutError) return AgentSettingsStore.checkoutError
                    if (AgentService.sourceState === "missing" && AgentSettingsStore.llmTargets.length > 0)
                        return (AgentSettingsStore.checkoutNotice ? AgentSettingsStore.checkoutNotice + "\n" : "")
                            + "Detected LLM paths:\n" + AgentSettingsStore.llmTargets.map(item => "• " + item.path).join("\n")
                    if (AgentService.sourceState === "ready" && AgentSettingsStore.llmChecked && !AgentSettingsStore.llmReady) {
                        const missing = []
                        if (!AgentSettingsStore.llmServerExists) missing.push("llama-server")
                        if (!AgentSettingsStore.llmModelExists) missing.push("model (.gguf)")
                        const note = "Missing " + missing.join(" and ") + ". Click Install Default LLM (Gemma 4 E2B + llama-server, ~3.1 GB) or set custom paths below."
                        return AgentSettingsStore.checkoutNotice ? AgentSettingsStore.checkoutNotice + "\n" + note : note
                    }
                    if (AgentService.sourceState === "ready" && AgentSettingsStore.checkoutNotice)
                        return AgentSettingsStore.checkoutNotice
                    if (AgentService.sourceState === "ready")
                        return "Update refreshes the Tensey Agent repository only and keeps your LLM files untouched."
                    return AgentService.unavailable ? (AgentSettingsStore.checkoutNotice || AgentService.setupHint) : AgentSettingsStore.checkoutNotice
                }
                color: root.confirmDeleteAgent || root.confirmDeleteLlm || AgentSettingsStore.checkoutError || AgentService.sourceState === "invalid"
                    ? Theme.danger : Theme.fgDescription
            }
        }
    }

    trailingContent: Component {
        Column {
            function sectionAt(offset) {
                let name = contextCard.visible && contextCard.y <= offset ? contextCard.title : ""
                for (let i = 0; i < sections.count; ++i) {
                    const card = sections.itemAt(i)
                    if (card && card.y <= offset) name = root.titleFor(sections.model[i])
                }
                return name
            }
            spacing: Theme.sectionGap
            enabled: AgentSettingsStore.ready && !AgentSettingsStore.anyBusy
            AgentContextCard {
                id: contextCard
                width: parent.width
                shortcutTarget: root.shortcutTarget
            }
            Repeater {
                id: sections
                model: {
                    if (AgentService.unavailable) return []
                    const groups = Object.keys(AgentSettingsStore.fields)
                    return AgentSettingsStore.fields.runtime?.reasoning ? ["reasoning", ...groups] : groups
                }
                delegate: SettingsSectionCard {
                    id: group
                    required property string modelData
                    readonly property bool reasoningGroup: modelData === "reasoning"
                    readonly property string section: reasoningGroup ? "runtime" : modelData
                    readonly property var reasoningOptions: ["reasoning_format", "reasoning_effort"]
                    width: parent.width
                    title: root.titleFor(modelData)
                    Column {
                        width: parent.width
                        visible: group.reasoningGroup
                        spacing: Theme.spaceSm
                        Hint {
                            text: "Thinking"
                            color: Theme.fg
                            font.pixelSize: Theme.fontSize + 1
                            font.weight: Font.DemiBold
                        }
                        SettingsSegmentedControl {
                            width: parent.width
                            objectName: group.reasoningGroup ? "runtime.reasoning" : ""
                            options: (AgentSettingsStore.fields.runtime?.reasoning?.enum ?? [])
                                .map(value => ({label: root.titleFor(value), value}))
                            value: AgentSettingsStore.read("runtime", "reasoning")
                            shortcutTarget: root.shortcutTarget
                            onChosen: value => AgentSettingsStore.edit("runtime", "reasoning", value)
                        }
                    }
                    Repeater {
                        model: Object.keys(AgentSettingsStore.fields[group.section] || {}).filter(key => {
                            if (group.reasoningGroup) return group.reasoningOptions.includes(key)
                            if (AgentSettingsStore.contextFields.includes(group.section + "." + key)) return false
                            return group.section !== "runtime" || !["reasoning", "reasoning_budget", ...group.reasoningOptions].includes(key)
                        })
                        delegate: Column {
                            id: row
                            required property string modelData
                            readonly property string section: group.section
                            readonly property string path: section + "." + modelData
                            readonly property var field: AgentSettingsStore.fields[section][modelData]
                            readonly property var value: AgentSettingsStore.read(section, modelData)
                            width: parent.width
                            spacing: Theme.spaceSm
                            readonly property bool numeric: field.type === "number" || field.type === "integer"
                            readonly property bool useSlider: numeric && !["port", "seed"].includes(modelData)
                            readonly property var options: (field.enum || []).map(v => ({label: root.titleFor(v), value: v}))
                            readonly property string label: root.titleFor(modelData)

                            function update(value) { AgentSettingsStore.edit(section, modelData, value) }

                            Row {
                                width: parent.width
                                spacing: Theme.spaceSm
                                Column {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.max(0, parent.width - (toggle.visible ? toggle.width + parent.spacing : 0)
                                        - (reset.visible ? reset.width + parent.spacing : 0))
                                    spacing: Theme.spaceXs
                                    Hint {
                                        text: row.label
                                        color: Theme.fg
                                        font.pixelSize: Theme.fontSize + 1
                                        font.weight: Font.DemiBold
                                    }
                                    Hint {
                                        text: row.field.description + (row.field.restart_required ? "  ·  Restart required" : "")
                                    }
                                }
                                Action {
                                    id: reset
                                    visible: String(row.value) !== String(row.field.default)
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Theme.controlHeight
                                    icon: UiCatalog.icons.refresh
                                    idleColor: "transparent"
                                    Accessible.name: "Reset " + row.label + " to default"
                                    onClicked: row.update(row.field.default)
                                    SettingsTooltip { target: reset; active: reset.hovered || reset.activeFocus; text: reset.Accessible.name }
                                }
                                SettingsSwitch {
                                    id: toggle
                                    visible: row.field.type === "boolean"
                                    objectName: visible ? row.path : ""
                                    anchors.verticalCenter: parent.verticalCenter
                                    Accessible.name: row.label
                                    checked: row.value === true
                                    shortcutTarget: root.shortcutTarget
                                    onToggled: value => row.update(value)
                                }
                            }
                            Loader {
                                width: parent.width
                                active: row.field.type !== "boolean"
                                sourceComponent: row.field.enum ? (row.options.length <= 4 && width >= row.options.length * Theme.fontSize * 10 ? segmented : choices)
                                    : row.numeric ? numericControl : editor
                            }
                            Component {
                                id: segmented
                                SettingsSegmentedControl {
                                    objectName: row.path
                                    options: row.options
                                    value: row.value
                                    shortcutTarget: root.shortcutTarget
                                    onChosen: value => row.update(value)
                                }
                            }
                            Component {
                                id: choices
                                SettingsChoiceRow {
                                    objectName: row.path
                                    height: Theme.comfortableControlHeight
                                    options: row.options
                                    value: row.value
                                    shortcutTarget: root.shortcutTarget
                                    onChosen: value => row.update(value)
                                }
                            }
                            Component {
                                id: numericControl
                                Column {
                                    id: numbers
                                    spacing: Theme.spaceSm
                                    readonly property bool integer: row.field.type === "integer"
                                    readonly property real step: integer ? 1 : 0.01
                                    readonly property real lower: row.field.minimum ?? (row.field.exclusive_minimum + step)
                                    // An int64 ceiling is a storage limit, not a useful drag range.
                                    readonly property bool adjustable: row.useSlider && (row.field.maximum === undefined
                                        || Number(row.field.maximum) > Number.MAX_SAFE_INTEGER)
                                    readonly property real initialMax: {
                                        const saved = Number(AgentSettingsStore.values[row.section]?.[row.modelData])
                                        // Give positive defaults room on both sides.
                                        const extent = row.field.default > 0 ? Math.ceil(row.field.default * 2) : 100
                                        return Math.min(Number.MAX_SAFE_INTEGER, Math.max(saved || 0, extent || step))
                                    }
                                    readonly property real upper: adjustable ? (AgentSettingsStore.sliderMaxima[row.path] ?? initialMax)
                                        : Number(row.field.maximum)
                                    readonly property string unit: row.field.unit || root.fieldUnits[row.path] || ""

                                    Row {
                                        spacing: Theme.spaceXs
                                        TextField {
                                            id: valueInput
                                            property bool settingsNavItem: true
                                            property string settingsNavRole: "input"
                                            height: Theme.comfortableControlHeight
                                            color: Theme.fg
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontSize - 1
                                            horizontalAlignment: TextInput.AlignHCenter
                                            selectByMouse: true
                                            Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                                            background: Rectangle {
                                                radius: Theme.radius
                                                color: Theme.hoverMuted
                                                border.width: valueInput.activeFocus ? 1 : 0
                                                border.color: Theme.accent
                                            }
                                            objectName: row.path
                                            Accessible.name: row.label + (numbers.unit ? " (" + numbers.unit + ")" : "")
                                            width: Theme.fontSize * 8
                                            text: String(row.value)
                                            onTextEdited: row.update(text)
                                        }
                                        Hint {
                                            width: implicitWidth
                                            anchors.verticalCenter: parent.verticalCenter
                                            visible: !!text
                                            text: numbers.unit
                                        }
                                    }

                                    Row {
                                        id: rangeRow
                                        width: parent.width
                                        visible: row.useSlider
                                        spacing: Theme.spaceXs
                                        Hint {
                                            id: minimum
                                            width: implicitWidth
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: String(numbers.lower)
                                            Accessible.name: "Minimum " + text
                                        }
                                        SettingsSlider {
                                            id: slider
                                            objectName: row.path + ".slider"
                                            width: Math.max(0, rangeRow.width - minimum.width - maximum.width - rangeRow.spacing * 2)
                                            height: Theme.controlHeight
                                            audioStyle: true
                                            markerValue: row.field.default
                                            shortcutTarget: root.shortcutTarget
                                            Accessible.name: row.label
                                            from: numbers.lower
                                            to: numbers.upper
                                            stepSize: numbers.step
                                            function current() {
                                                const n = Number(row.value)
                                                return Number.isFinite(n) ? Math.max(from, Math.min(to, n)) : from
                                            }
                                            value: current()
                                            onMoved: {
                                                const target = row.field.default
                                                const distance = Math.abs(value - target) * Math.max(1, availableWidth - handle.width) / (to - from)
                                                const snap = pressed && !keyboardEditing && target >= from && target <= to
                                                    && value !== from && value !== to && distance <= Theme.spaceSm
                                                row.update(snap ? target : Number(value.toFixed(numbers.integer ? 0 : 2)))
                                                // The draft may already equal the default, leaving the handle at the pointer.
                                                if (snap) value = Qt.binding(() => current())
                                            }
                                        }
                                        Loader {
                                            id: maximum
                                            anchors.verticalCenter: parent.verticalCenter
                                            sourceComponent: numbers.adjustable ? maximumInput : maximumLabel
                                        }
                                        Component {
                                            id: maximumLabel
                                            Hint {
                                                width: implicitWidth
                                                text: String(numbers.upper)
                                                Accessible.name: "Maximum " + text
                                            }
                                        }
                                        Component {
                                            id: maximumInput
                                            TextField {
                                                id: maxInput
                                                property bool settingsNavItem: true
                                                property string settingsNavRole: "input"
                                                color: Theme.fg
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontSize - 1
                                                horizontalAlignment: TextInput.AlignHCenter
                                                selectByMouse: true
                                                Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                                                background: Rectangle {
                                                    radius: Theme.radius
                                                    color: Theme.hoverMuted
                                                    border.width: maxInput.activeFocus ? 1 : 0
                                                    border.color: Theme.accent
                                                }
                                                objectName: row.path + ".max"
                                                Accessible.name: row.label + " slider maximum"
                                                width: Math.max(Theme.controlHeight, Math.min(rangeRow.width / 3, maxText.advanceWidth + Theme.spaceMd))
                                                height: Theme.controlHeight - Theme.spaceSm
                                                leftPadding: Theme.spaceXs
                                                rightPadding: Theme.spaceXs
                                                text: String(numbers.upper)
                                                TextMetrics {
                                                    id: maxText
                                                    text: String(numbers.upper)
                                                    font: maxInput.font
                                                }
                                                onEditingFinished: {
                                                    const n = Number(text)
                                                    if (text.trim() && Number.isFinite(n) && n >= numbers.lower + numbers.step && n <= Number.MAX_SAFE_INTEGER
                                                            && (!numbers.integer || Number.isSafeInteger(n))) {
                                                        const ranges = Object.assign({}, AgentSettingsStore.sliderMaxima)
                                                        ranges[row.path] = n
                                                        AgentSettingsStore.sliderMaxima = ranges
                                                    }
                                                    text = Qt.binding(() => String(numbers.upper))
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                            Component {
                                id: editor
                                TextArea {
                                    objectName: row.path
                                    Accessible.name: row.path
                                    property bool settingsNavItem: true
                                    property string settingsNavRole: "input"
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
                                        color: Theme.hoverMuted
                                        radius: Theme.radius
                                        border.width: parent.activeFocus ? 1 : 0
                                        border.color: Theme.accent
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
