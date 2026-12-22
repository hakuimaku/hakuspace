pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Window
import Quickshell.Io
import "../../services"
import "ChatText.js" as ChatText
import "../motion" as Motion
import "../settings" as Settings

FocusScope {
    id: root
    required property bool panelActive
    signal requestClose()
    signal requestSettings()
    focus: panelActive
    readonly property bool windowActive: Window.active
    property bool promptFocusPending: false
    readonly property bool setup: AgentService.unavailable
    property bool proposeMemory: false
    readonly property bool memoryReviewVisible: AgentService.memoryProposals.length > 0 || !!AgentService.memoryProposalNotice
    readonly property bool greeting: setup || (!drawer && !AgentService.messages.count && !AgentService.asking && !memoryReviewVisible)
    readonly property bool compact: body.width < Theme.controlHeight * 14
    readonly property int chatFontSize: Theme.fontSize + 2
    readonly property color primaryText: Theme.fg
    readonly property color secondaryText: Theme.fgDescription
    readonly property color mutedText: Theme.fgMuted
    readonly property color subtleFill: Qt.tint(Theme.surface, Qt.alpha(Theme.overlayInk, 0.06))
    readonly property color composerFill: Qt.tint(Theme.surface, Qt.alpha(Theme.overlayInk, 0.08))

    function focusInput() {
        if (!panelActive) return
        promptFocusPending = true
        Qt.callLater(applyPromptFocus)
    }

    function applyPromptFocus() {
        if (!promptFocusPending || !panelActive || !windowActive
                || !promptInput.visible || !promptInput.enabled) return
        promptFocusPending = false
        promptInput.forceActiveFocus()
    }

    property string drawer: ""
    property bool runtimeCheckPending: false
    readonly property bool records: drawer === "conversation" || drawer === "memory"

    function openDrawer(name) {
        drawer = drawer === name ? "" : name
        if (records) AgentService.records(drawer, "list")
        if (drawer === "runtime") refreshRuntimeDiagnostics()
        if (!drawer) focusInput()
    }

    function refreshRuntimeDiagnostics() {
        if (!panelActive || drawer !== "runtime") {
            runtimeCheckPending = false
            return
        }
        runtimeCheckPending = AgentService.busy || AgentSettingsStore.saving
        if (!runtimeCheckPending) AgentService.verify()
    }

    function retryRuntimeDiagnostics() {
        if (runtimeCheckPending) refreshRuntimeDiagnostics()
    }

    onDrawerChanged: {
        if (drawer !== "runtime") runtimeCheckPending = false
        recordForm.dismiss(true)
        screenSlide.stop()
        screenOffset.x = 0
        if (panelActive && !background.reducedMotion) {
            screenSlide.from = drawer ? Theme.spaceMd : -Theme.spaceMd
            screenSlide.start()
        }
    }

    NumberAnimation {
        id: screenSlide
        target: screenOffset
        property: "x"
        to: 0
        duration: HAnimation.dashboardWidgetSwitchDuration
        easing.type: Easing.BezierSpline
        easing.bezierCurve: HAnimation.dashboardWidgetSwitchCurve
    }

    function submit() {
        if (AgentService.sendPrompt(promptInput.text, proposeMemory)) {
            proposeMemory = false
            promptInput.clear()
            transcript.scrollToLatest()
        }
    }

    onPanelActiveChanged: {
        if (panelActive) {
            AgentService.clearThermal()
            AgentService.refreshThermal(true)
            focusInput()
            Qt.callLater(refreshVisibleMemoryCapacity)
            if (drawer === "runtime") refreshRuntimeDiagnostics()
        } else {
            runtimeCheckPending = false
            quickSettings.close()
        }
    }
    Timer {
        interval: 1000
        repeat: true
        triggeredOnStart: true
        running: root.panelActive && !root.setup && !AgentService.stopping
            && AgentService.thermalSupport !== "unsupported" && (!AgentService.asking || !!AgentService.thermalWarning)
        onTriggered: AgentService.refreshThermal()
    }
    onWindowActiveChanged: if (windowActive) applyPromptFocus()
    function refreshVisibleMemoryCapacity() {
        if (panelActive && drawer === "memory") AgentService.refreshMemoryCapacity()
    }
    Connections {
        target: AgentService
        function onRuntimeChanged() { Qt.callLater(root.refreshVisibleMemoryCapacity) }
        function onBusyChanged() {
            if (!AgentService.busy && root.runtimeCheckPending) Qt.callLater(root.retryRuntimeDiagnostics)
        }
    }
    Connections {
        target: AgentSettingsStore
        function onSavingChanged() {
            if (AgentSettingsStore.saving) return
            Qt.callLater(root.refreshVisibleMemoryCapacity)
            if (root.runtimeCheckPending) Qt.callLater(root.retryRuntimeDiagnostics)
        }
    }
    Keys.onEscapePressed: {
        if (drawer) openDrawer("")
        else if (AgentService.asking) AgentService.cancel()
        else requestClose()
    }

    HoverHandler {
        enabled: background.canRest
        // Qt can refresh the hover point on repaints even with a stationary cursor.
        readonly property point location: point.position
        onLocationChanged: if (hovered) background.noteActivity()
    }
    TapHandler {
        enabled: background.canRest
        gesturePolicy: TapHandler.DragThreshold
        onPressedChanged: if (pressed) background.noteActivity()
    }
    Keys.onPressed: event => {
        background.noteActivity()
        event.accepted = false
    }

    TextEdit {
        id: clipboard
        visible: false
        textFormat: TextEdit.PlainText
    }

    component ChatAction: Motion.MorphButton {
        hoverScaleDelta: 0.05
        selectedOverridesHover: true
        disabledOpacity: 1
        disabledForegroundColor: root.drawer ? foregroundColor : Theme.fgMuted
        height: Theme.controlHeight
        radius: Theme.radius
        idleColor: root.subtleFill
        hoverColor: Theme.accent
        pressedColor: Theme.accent
        foregroundColor: root.primaryText
        hoverForegroundColor: Theme.onAccentColor
        focusColor: Theme.accent
        focusForegroundColor: Theme.onAccentColor
        activeFocusOnTab: true
        focused: activeFocus
        Accessible.role: Accessible.Button
        Accessible.name: text
        Accessible.onPressAction: if (enabled) clicked()
        Keys.onReturnPressed: clicked()
        Keys.onEnterPressed: clicked()
        Keys.onSpacePressed: clicked()
    }

    component CopyAction: ChatAction {
        id: copyAction
        required property string payload
        required property string description
        width: height
        enabled: payload.length > 0
        Accessible.name: feedback.running ? "Copied" : description
        onClicked: {
            clipboard.text = payload
            clipboard.selectAll()
            clipboard.copy()
            clipboard.clear()
            feedback.restart()
        }

        Text {
            anchors.centerIn: parent
            text: feedback.running ? "󰄬" : "󰆏"
            font.family: Theme.iconFontFamily
            font.pixelSize: Theme.fontSize
            color: feedback.running ? Theme.success : copyAction.foreground
        }

        Settings.SettingsTooltip {
            target: copyAction
            active: copyAction.hovered || feedback.running
            immediate: feedback.running
            text: copyAction.Accessible.name
        }

        Timer { id: feedback; interval: 1500 }
    }

    component MessageContent: Column {
        id: messageContent
        required property string message
        property bool markdown: false
        property bool streaming: false
        property string preview: ""
        readonly property var parts: ChatText.splitFences(streaming ? preview : message, markdown)
        readonly property bool hasCode: parts.some(part => part.code)
        spacing: Theme.spaceSm

        Component.onCompleted: if (streaming) preview = message
        onMessageChanged: if (streaming && !refresh.running) refresh.start()
        Timer {
            id: refresh
            interval: 60
            onTriggered: messageContent.preview = messageContent.message
        }

        // Keep existing blocks and their selection alive as the last block grows.
        Repeater {
            model: messageContent.parts.length
            delegate: Loader {
                id: part
                required property int index
                readonly property var segment: messageContent.parts[index]
                width: messageContent.width
                sourceComponent: segment?.code ? codeBlock : prose

                Component {
                    id: prose
                    TextEdit {
                        objectName: messageContent.markdown ? "agentMarkdownAnswer" : ""
                        text: part.segment?.text ?? ""
                        textFormat: messageContent.markdown ? TextEdit.MarkdownText : TextEdit.PlainText
                        clip: true
                        onLinkActivated: link => {
                            if (/^https?:\/\//i.test(link)) Qt.openUrlExternally(link)
                        }
                        wrapMode: TextEdit.Wrap
                        readOnly: true
                        selectByMouse: true
                        activeFocusOnTab: true
                        font.family: Theme.fontFamily
                        font.pixelSize: root.chatFontSize
                        color: root.primaryText
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.onAccentColor
                    }
                }

                Component {
                    id: codeBlock
                    Rectangle {
                        implicitHeight: codeColumn.implicitHeight + Theme.cardPadding * 2
                        color: root.composerFill
                        radius: Theme.radius

                        Column {
                            id: codeColumn
                            width: parent.width - Theme.cardPadding * 2
                            x: Theme.cardPadding
                            y: Theme.cardPadding
                            spacing: Theme.spaceSm

                            Item {
                                width: parent.width
                                height: copyCode.height

                                Text {
                                    anchors.left: parent.left
                                    anchors.right: copyCode.left
                                    anchors.rightMargin: Theme.spaceSm
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: part.segment?.label || "Code"
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    color: root.secondaryText
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSize - 1
                                }

                                CopyAction {
                                    id: copyCode
                                    anchors.right: parent.right
                                    objectName: "agentCopyCode"
                                    payload: part.segment?.text ?? ""
                                    description: "Copy code block"
                                }
                            }

                            TextEdit {
                                width: parent.width
                                text: (part.segment?.text ?? "").replace(/\r?\n$/, "")
                                textFormat: TextEdit.PlainText
                                wrapMode: TextEdit.Wrap
                                readOnly: true
                                selectByMouse: true
                                activeFocusOnTab: true
                                font.family: Theme.fontFamily
                                font.pixelSize: root.chatFontSize
                                color: root.primaryText
                                selectionColor: Theme.accent
                                selectedTextColor: Theme.onAccentColor
                            }
                        }
                    }
                }
            }
        }
    }

    component Caption: Text {
        color: root.drawer ? root.primaryText : root.secondaryText
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSize - 1
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
    }

    component IconAction: ChatAction {
        id: button
        idleColor: "transparent"
        objectName: label
        required property string glyph
        required property string label
        property bool tooltipEnabled: true
        width: height
        Accessible.name: label
        Text {
            anchors.centerIn: parent
            font.family: Theme.iconFontFamily
            font.pixelSize: button.fontSize || Theme.fontSize + 3
            color: button.foreground
            text: button.glyph
        }
        Settings.SettingsTooltip { target: button; active: button.tooltipEnabled && button.hovered; text: button.label }
    }

    component Editor: Controls.TextArea {
        color: root.primaryText
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSize
        placeholderTextColor: root.mutedText
        textFormat: TextEdit.PlainText
        selectByMouse: true
        wrapMode: TextEdit.Wrap
        padding: Theme.spaceSm
        selectionColor: Theme.accent
        selectedTextColor: Theme.onAccentColor
        background: Rectangle { color: root.composerFill; radius: Theme.radius }
    }

    AgentBackground {
        id: background
        anchors.fill: body
        anchors.bottomMargin: root.greeting && !root.setup ? -Theme.spaceLg : 0
        compact: greeting.stacked
        anchors.topMargin: root.greeting && greeting.stacked ? greeting.y + greeting.height + Theme.spaceMd : 0
        visible: root.setup || !root.drawer
        readonly property bool canRest: root.panelActive && active && !AgentService.busy && AgentService.messages.count > 0
        scene: root.greeting ? "welcome" : AgentService.asking ? (AgentService.content ? "responding" : "thinking")
            : AgentService.error ? "confused"
            : canRest && !restDelay.running ? "resting" : "listening"
        idle: root.panelActive && !AgentService.busy
        function noteActivity() {
            if (canRest) restDelay.restart()
            else restDelay.stop()
        }
        onCanRestChanged: noteActivity()
        Timer { id: restDelay; interval: 60000 }
    }

    Item {
        id: header
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.panelPadding }
        height: Theme.controlHeight

        Row {
            id: title
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.spaceSm
            readonly property real available: tools.x - Theme.controlHeight * 2 - Theme.spaceLg
            visible: root.setup || available >= titleIcon.width

            Text {
                id: titleIcon
                anchors.verticalCenter: parent.verticalCenter
                font.family: Theme.iconFontFamily
                font.pixelSize: Theme.fontSize + Theme.spaceMd
                color: Theme.accent
                text: "󱁷"
            }
            Caption {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.setup || title.available >= titleIcon.width + title.spacing + implicitWidth
                text: "Tensey"
                color: root.primaryText
                font.pixelSize: Theme.fontSize + 3
                font.weight: Font.DemiBold
            }
        }

        ChatAction {
            anchors.left: parent.left
            anchors.leftMargin: title.visible ? title.width + Theme.spaceMd : 0
            width: Math.max(0, Math.min(stateLabel.implicitWidth + Theme.cardPadding * 2, tools.x - x - Theme.spaceXs))
            visible: !root.setup
            enabled: !AgentService.busy || AgentService.asking || AgentService.stopping
            selected: root.drawer === "runtime"
            objectName: "agentRuntime"
            Accessible.name: "Runtime status"
            onClicked: root.openDrawer("runtime")
            Caption {
                id: stateLabel
                anchors.centerIn: parent
                width: Math.max(0, parent.width - Theme.cardPadding)
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                wrapMode: Text.NoWrap
                color: parent.foreground
                text: root.drawer === "runtime" ? "Runtime" : AgentService.stopping ? "Stopping…" : AgentService.runtime.state || "Runtime"
            }
        }

        Row {
            id: tools
            readonly property int iconSize: Theme.fontSize + Theme.spaceSm
            anchors.right: parent.right
            spacing: root.compact ? Theme.spaceXs : Theme.spaceSm
            IconAction {
                fontSize: tools.iconSize
                glyph: "󰐕"
                label: "New conversation"
                visible: !root.setup
                enabled: !AgentService.busy
                onClicked: { AgentService.newConversation(); root.openDrawer("") }
            }
            IconAction {
                fontSize: tools.iconSize
                glyph: "󰋚"
                label: "Conversations"
                visible: !root.setup
                enabled: !AgentService.busy
                selected: root.drawer === "conversation"
                onClicked: root.openDrawer("conversation")
            }
            IconAction {
                fontSize: tools.iconSize
                glyph: "󰠮"
                label: "Shared memory"
                visible: !root.setup
                enabled: !AgentService.busy
                selected: root.drawer === "memory"
                onClicked: root.openDrawer("memory")
            }
            Item {
                id: quickAnchor
                width: Theme.controlHeight
                height: width
                visible: !root.setup
                IconAction {
                    id: quickButton
                    fontSize: tools.iconSize
                    glyph: "󰒓"
                    label: "Quick settings"
                    tooltipEnabled: !quickSettings.visible
                    selected: quickSettings.visible
                    onClicked: quickSettings.visible ? quickSettings.close() : quickSettings.open()
                }
            }
            IconAction { fontSize: tools.iconSize; glyph: "󰅖"; label: "Close"; onClicked: root.requestClose() }
        }
    }

    Controls.Popup {
        id: quickSettings
        objectName: "agentQuickSettings"
        parent: quickAnchor
        popupType: Controls.Popup.Item
        // The anchor stays fixed when the button scales on hover.
        closePolicy: Controls.Popup.CloseOnEscape | Controls.Popup.CloseOnPressOutsideParent
        enter: Transition {
            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: HAnimation.fast; easing.type: Easing.OutCubic }
        }
        exit: Transition {
            NumberAnimation { property: "opacity"; to: 0; duration: 120; easing.type: Easing.OutCubic }
        }
        readonly property real anchorLeft: header.x + tools.x + quickAnchor.x
        readonly property real anchorTop: header.y + tools.y + quickAnchor.y
        x: Math.min(root.width - Theme.spaceSm - anchorLeft - width,
            Math.max(Theme.panelPadding - anchorLeft, quickAnchor.width - width + Theme.spaceMd) + Theme.spaceMd)
        y: quickAnchor.height + Theme.spaceSm
        width: Math.min(Theme.controlHeight * 20, root.width - Theme.panelPadding * 2)
        height: implicitHeight
        padding: root.compact ? Theme.cardPadding + Theme.spaceXs : Theme.panelPadding
        topPadding: shortPanel ? Theme.cardPadding : padding
        bottomPadding: topPadding
        focus: true
        readonly property bool shortPanel: root.height < Theme.controlHeight * 12
        readonly property real labelWidth: Math.ceil(Math.max(...quickSliders.model.map(field => quickLabelFont.advanceWidth(field.label))))
        FontMetrics { id: quickLabelFont; font.family: Theme.fontFamily; font.pixelSize: Theme.fontSize - 1 }
        onAboutToShow: AgentSettingsStore.reload()
        onClosed: if (root.panelActive) quickButton.forceActiveFocus()
        background: Rectangle {
            color: Theme.surfaceSubtle(1.25)
            radius: Theme.largeRadius
            border.width: 1
            border.color: Theme.hoverMuted
        }
        contentItem: Column {
            spacing: Theme.spaceSm
            readonly property bool editable: AgentSettingsStore.valid && !AgentSettingsStore.anyBusy && !AgentService.busy
            // Apply writes the shared draft. Keep changes outside this menu reviewable in Settings.
            readonly property bool hasOtherChanges: {
                const draft = AgentSettingsStore.changes
                for (const section in draft) {
                    for (const key in draft[section]) {
                        if (section === "runtime" && key === "reasoning") continue
                        if (!quickSliders.model.some(field => field.section === section && field.key === key)) return true
                    }
                }
                return false
            }

            Caption {
                id: quickTitle
                visible: !quickSettings.shortPanel
                text: "Quick settings"
                font.pixelSize: Theme.fontSize
                font.weight: Font.DemiBold
                color: Theme.fg
            }

            Flickable {
                id: quickViewport
                objectName: "quickViewport"
                width: parent.width
                height: Math.max(0, Math.min(contentHeight,
                    root.height - quickSettings.anchorTop - quickSettings.y - quickSettings.topPadding
                    - quickSettings.bottomPadding - Theme.spaceSm - quickThinking.height - quickFooter.height
                    - parent.spacing * 2 - (quickTitle.visible ? quickTitle.height + parent.spacing : 0)))
                contentWidth: width
                contentHeight: quickContent.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                clip: true
                Controls.ScrollBar.vertical: Motion.HScrollBar { id: quickScrollBar; objectName: "quickScrollBar" }

                Grid {
                    id: quickContent
                    width: Math.max(0, quickViewport.width - quickScrollBar.width - Theme.spaceXs)
                    columns: width >= Theme.controlHeight * 13 ? 2 : 1
                    readonly property bool stackedLabels: columns === 2 && width < Theme.controlHeight * 16
                    columnSpacing: Theme.spaceLg
                    rowSpacing: quickSettings.shortPanel ? Theme.spaceXs : stackedLabels ? Theme.spaceSm : Theme.spaceXs

                    Repeater {
                        id: quickSliders
                        model: [
                            {section: "runtime", key: "threads", label: "Threads"},
                            {section: "runtime", key: "gpu_layers", label: "GPU layers"},
                            {section: "runtime", key: "ctx_size", label: "Context size", unit: "tokens"},
                            {section: "runtime", key: "batch_size", label: "Batch size", unit: "tokens"},
                            {section: "inference", key: "max_tokens", label: "Output limit", unit: "tokens"},
                            {section: "runtime", key: "reasoning_budget", label: "Thinking budget", unit: "tokens"},
                            {section: "safety", key: "max_temperature", label: "Max temperature", unit: "°C"},
                            {section: "safety", key: "min_available_ram_mb", label: "Min available RAM", unit: "MiB"}
                        ]
                        delegate: quickSlider
                    }
                }
            }

            Row {
                id: quickThinking
                objectName: "quickThinking"
                width: parent.width
                spacing: Theme.spaceMd
                Caption {
                    width: quickSettings.labelWidth
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Thinking"
                    color: Theme.fg
                }
                Settings.SettingsSegmentedControl {
                    objectName: "quick-reasoning"
                    width: Math.max(0, parent.width - quickSettings.labelWidth - parent.spacing)
                    implicitHeight: Theme.controlHeight
                    enabled: quickSettings.contentItem.editable
                    options: (AgentSettingsStore.fields.runtime?.reasoning?.enum || []).map(
                        value => ({label: value[0].toUpperCase() + value.slice(1), value}))
                    value: AgentSettingsStore.read("runtime", "reasoning")
                    onChosen: value => AgentSettingsStore.edit("runtime", "reasoning", value)
                }
            }

            Column {
                id: quickFooter
                width: parent.width
                spacing: Theme.spaceXs
                Rectangle {
                    width: parent.width
                    height: 1
                    color: Theme.hoverMuted
                }
                Item {
                    width: parent.width
                    height: quickSettings.shortPanel ? Theme.controlHeight - Theme.spaceSm : Theme.controlHeight
                    Caption {
                        id: quickStatus
                        anchors.left: parent.left
                        anchors.right: applyQuick.left
                        anchors.rightMargin: Theme.spaceSm
                        anchors.verticalCenter: parent.verticalCenter
                        maximumLineCount: 1
                        elide: Text.ElideRight
                        color: AgentSettingsStore.error ? Theme.danger : Theme.fgDescription
                        text: quickSettings.contentItem.hasOtherChanges ? "Review all changes in Agent Settings."
                            : AgentSettingsStore.loading ? "Loading…"
                            : AgentSettingsStore.error || AgentSettingsStore.notice
                        HoverHandler { id: quickStatusHover }
                        Settings.SettingsTooltip {
                            target: quickStatus
                            active: quickStatus.truncated && quickStatusHover.hovered
                            text: quickStatus.text
                        }
                    }
                    Settings.SettingsActionButton {
                        id: applyQuick
                        objectName: "quickApply"
                        anchors.right: moreQuick.left
                        anchors.rightMargin: Theme.spaceSm
                        height: parent.height
                        width: reload ? Theme.controlHeight * 5 : Theme.controlHeight * 3
                        readonly property bool reload: AgentSettingsStore.conflict && !quickSettings.contentItem.hasOtherChanges
                        text: reload ? "Discard and reload" : AgentSettingsStore.saving ? "Saving…" : "Apply"
                        enabled: reload ? !AgentSettingsStore.anyBusy : quickSettings.contentItem.editable
                            && AgentSettingsStore.dirty && !quickSettings.contentItem.hasOtherChanges
                        selected: enabled
                        hoverScaleOnly: true
                        activeFocusOnTab: true
                        focused: activeFocus
                        Keys.onReturnPressed: clicked()
                        Keys.onEnterPressed: clicked()
                        Keys.onSpacePressed: clicked()
                        onClicked: {
                            if (!enabled) return
                            if (reload) AgentSettingsStore.reload(true)
                            else AgentSettingsStore.apply()
                        }
                    }
                    ChatAction {
                        id: moreQuick
                        anchors.right: parent.right
                        text: "More ›"
                        height: parent.height
                        Accessible.name: "Open Agent Settings"
                        width: root.compact ? Theme.controlHeight * 2 : Theme.controlHeight * 3
                        idleColor: "transparent"
                        onClicked: { quickSettings.close(); root.requestSettings() }
                    }
                }
            }
        }
    }

    Component {
        id: quickSlider
        Column {
            id: control
            required property var modelData
            objectName: "quick-card-" + modelData.key
            readonly property var field: AgentSettingsStore.fields[modelData.section]?.[modelData.key]
            readonly property var draftValue: AgentSettingsStore.read(modelData.section, modelData.key)
            readonly property bool editable: !!field && quickSettings.contentItem.editable
            readonly property string title: modelData.label + (modelData.unit ? " (" + modelData.unit + ")" : "")
            width: (quickContent.width - (quickContent.columns - 1) * quickContent.columnSpacing) / quickContent.columns
            readonly property bool stacked: quickContent.stackedLabels
            readonly property real controlHeight: quickSettings.shortPanel ? Theme.controlHeight - Theme.spaceSm
                : Theme.controlHeight - Theme.spaceXs
            spacing: quickSettings.shortPanel ? 0 : Theme.spaceXs

            HoverHandler { id: quickOptionHover }
            Settings.SettingsTooltip {
                objectName: "quickOptionTooltip"
                target: control
                boundsItem: root
                active: quickSettings.opened && quickOptionHover.hovered && !quickViewport.moving && !slider.pressed
                text: control.field?.description || ""
            }

            Caption {
                objectName: "quickStackedLabel"
                width: parent.width
                text: control.title
                visible: control.stacked
                color: Theme.fg
            }

            Row {
                width: parent.width
                height: control.stacked ? control.controlHeight : Math.max(control.controlHeight, inlineLabel.implicitHeight)
                spacing: Theme.spaceSm

                Column {
                    id: inlineLabel
                    objectName: "quickInlineLabel"
                    width: quickSettings.labelWidth
                    visible: !control.stacked
                    anchors.verticalCenter: parent.verticalCenter
                    Caption {
                        objectName: "quickOptionLabel"
                        width: parent.width
                        wrapMode: Text.NoWrap
                        elide: Text.ElideRight
                        text: control.modelData.label
                        color: Theme.fg
                    }
                    Caption {
                        visible: !!text
                        text: control.modelData.unit || ""
                        font.pixelSize: Theme.fontSize - 3
                    }
                }

                Settings.SettingsSlider {
                    id: slider
                    objectName: "controlSlider"
                    audioStyle: true
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(0, parent.width - number.width - parent.spacing - (control.stacked ? 0 : quickSettings.labelWidth + parent.spacing))
                    height: parent.height
                    padding: 0
                    enabled: control.editable
                    Accessible.name: control.title
                    wheelEnabled: false
                    from: control.field?.minimum ?? 0
                    to: AgentSettingsStore.quickSliderLimit(control.modelData.section, control.modelData.key)
                    markerValue: control.field?.default ?? NaN
                    value: {
                        const n = Number(control.draftValue)
                        return Number.isFinite(n) ? Math.max(from, Math.min(to, n)) : from
                    }
                    onMoved: AgentSettingsStore.edit(control.modelData.section, control.modelData.key, value)
                }

                Controls.TextField {
                    id: number
                    objectName: "quick-" + control.modelData.key
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.fontSize * 5
                    height: Theme.controlHeight - Theme.spaceSm
                    enabled: control.editable
                    text: String(control.draftValue ?? "")
                    Accessible.name: control.title
                    Accessible.description: control.field?.description || ""
                    color: Theme.fg
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 1
                    selectByMouse: true
                    horizontalAlignment: TextInput.AlignHCenter
                    background: Rectangle {
                        color: Theme.hoverMuted
                        radius: Theme.radius
                        border.color: number.activeFocus ? Theme.accent : Theme.hoverMuted
                    }
                    onTextEdited: AgentSettingsStore.edit(control.modelData.section, control.modelData.key, text)
                }
            }
        }
    }

    Rectangle {
        id: thermalBanner
        objectName: "agentThermalBanner"
        readonly property var warning: AgentService.thermalWarning
        readonly property var sensor: warning?.sensor
        readonly property var triggerSensor: warning?.critical_sensor || warning?.warning_sensor
        readonly property bool critical: !!warning?.critical_sensor
        readonly property bool showStopping: AgentService.stopping && root.drawer !== "runtime"
        readonly property color noticeColor: critical || AgentService.stopError ? Theme.danger : warning ? Theme.warning : root.primaryText
        visible: !root.setup && (!!warning || showStopping || !!AgentService.stopError)
        height: visible ? thermalContent.implicitHeight + Theme.cardPadding * 2 : 0
        anchors {
            top: header.bottom
            left: parent.left; right: parent.right
            leftMargin: Theme.panelPadding; rightMargin: Theme.panelPadding
        }
        color: root.subtleFill
        radius: Theme.largeRadius
        border.color: noticeColor

        function reading(value, unit) {
            return Number.isFinite(value) ? Number(value.toFixed(1)) + " " + unit : "—"
        }

        function sourceLabel(channel) {
            const address = [channel?.driver, channel?.device, channel?.input].filter(Boolean).join("/")
            return [channel?.label, address].filter(Boolean).join(" · ")
        }

        function sourceKey(channel) {
            return [channel?.driver, channel?.device, channel?.input].join("/")
        }

        Column {
            id: thermalContent
            x: Theme.cardPadding; y: Theme.cardPadding
            width: Math.max(0, parent.width - Theme.cardPadding * 2)
            spacing: Theme.spaceSm
            Flow {
                id: thermalHeading
                width: parent.width
                spacing: Theme.spaceSm
                Caption {
                    id: thermalTitle
                    objectName: "agentThermalTitle"
                    width: Math.min(implicitWidth, thermalHeading.width)
                    height: Math.max(implicitHeight, Theme.controlHeight)
                    verticalAlignment: Text.AlignVCenter
                    text: thermalBanner.showStopping ? "Stopping model…"
                        : thermalBanner.critical ? "Critical CPU thermal alarm"
                        : thermalBanner.warning ? "CPU thermal warning" : "Model stop unconfirmed"
                    color: thermalBanner.noticeColor
                    font.weight: Font.DemiBold
                }
                ChatAction {
                    id: thermalStop
                    objectName: "agentThermalStop"
                    width: stopLabel.advanceWidth + Theme.cardPadding * 2
                    visible: thermalBanner.showStopping || (!AgentService.stopping && (!!thermalBanner.warning || AgentService.canStopModel))
                    enabled: AgentService.canStopModel
                    idleColor: Theme.hoverMuted
                    text: "Stop model"
                    onClicked: AgentService.stopModel()
                    TextMetrics { id: stopLabel; text: thermalStop.text; font.family: Theme.fontFamily; font.pixelSize: Theme.fontSize }
                }
            }
            Caption {
                objectName: "agentThermalReadings"
                width: parent.width
                visible: !!thermalBanner.warning
                text: "CPU " + thermalBanner.reading(thermalBanner.warning?.temperature_c, "°C")
                    + " · Threshold " + thermalBanner.reading(thermalBanner.warning?.warning_threshold_c, "°C")
                    + " · Duration " + thermalBanner.reading(thermalBanner.warning?.duration_seconds, "s")
            }
            Caption {
                objectName: "agentThermalSensor"
                width: parent.width
                visible: !!text
                text: {
                    if (!thermalBanner.warning) return ""
                    const source = thermalBanner.sourceLabel(thermalBanner.sensor)
                    const trigger = thermalBanner.sourceLabel(thermalBanner.triggerSensor)
                    if (source && trigger && thermalBanner.sourceKey(thermalBanner.sensor) !== thermalBanner.sourceKey(thermalBanner.triggerSensor))
                        return "Sensor " + source + " · Warning source " + trigger
                    return "Sensor " + (source || trigger || "—")
                }
            }
            Caption {
                objectName: "agentThermalStopError"
                width: parent.width
                visible: !!text
                text: AgentService.stopError
                color: Theme.danger
            }
        }
    }

    Item {
        id: body
        transform: Translate { id: screenOffset }
        anchors {
            top: thermalBanner.bottom; bottom: footer.top; left: parent.left; right: parent.right
            leftMargin: Theme.panelPadding; rightMargin: Theme.panelPadding
            topMargin: Theme.spaceLg; bottomMargin: root.drawer ? 0 : Theme.spaceLg
        }
        Column {
            id: greeting
            readonly property bool stacked: root.compact && (body.width < Theme.controlHeight * 12 || body.height > body.width)
            anchors.left: parent.left
            anchors.leftMargin: root.compact ? Theme.cardPadding : Theme.panelPadding + Theme.cardPadding
            y: Math.max(0, (parent.height - height) * (stacked ? 0.18 : 0.5))
            width: (stacked ? parent.width : parent.width * 0.6) - anchors.leftMargin
            visible: root.greeting
            spacing: Theme.spaceSm

            Caption {
                width: parent.width
                text: !root.setup ? "How can I help?" : AgentService.sourceState === "missing"
                    ? "Set up Tensey" : "Tensey is unavailable"
                font.pixelSize: Theme.fontSize + (root.compact ? 5 : 9)
                font.weight: Font.DemiBold
                color: root.primaryText
            }
            Caption {
                width: parent.width
                font.pixelSize: root.chatFontSize
                text: !root.setup ? "Chat locally on this device." : AgentService.sourceState === "missing"
                    ? "Clone Tensey Agent to start chatting on this device."
                    : "Check your local setup in Agent settings."
            }
            ChatAction {
                id: setupButton
                objectName: "agentSetup"
                visible: root.setup
                width: setupLabel.advanceWidth + Theme.cardPadding * 2
                text: "Open Agent settings"
                selected: true
                onClicked: root.requestSettings()
                TextMetrics { id: setupLabel; text: setupButton.text; font.family: Theme.fontFamily; font.pixelSize: Theme.fontSize }
            }
        }

        ListView {
            id: transcript
            objectName: "agent-transcript"
            anchors.fill: parent
            visible: !AgentService.unavailable && !root.drawer && (count > 0 || root.memoryReviewVisible)
            model: AgentService.messages
            clip: true
            reuseItems: true
            spacing: Theme.spaceLg
            readonly property real rowWidth: Math.max(0, width - transcriptScrollbar.width - Theme.spaceXs)
            readonly property real avatarSize: Theme.controlHeight - Theme.spaceSm
            property bool followLatest: true
            Controls.ScrollBar.vertical: Motion.HScrollBar { id: transcriptScrollbar }

            function scrollToLatest() {
                followLatest = true
                scheduleScroll()
            }
            function scheduleScroll() {
                if (visible && followLatest && !moving && !scrollUpdate.running) scrollUpdate.start()
            }

            onCountChanged: scheduleScroll()
            onContentHeightChanged: scheduleScroll()
            onVisibleChanged: if (visible) scheduleScroll()
            onMovementStarted: background.noteActivity()
            onMovementEnded: followLatest = atYEnd

            Timer {
                id: scrollUpdate
                interval: 32
                onTriggered: if (transcript.visible && transcript.followLatest && !transcript.moving)
                    transcript.positionViewAtEnd()
            }

            delegate: Item {
                id: messageDelegate
                required property int index
                required property string role
                required property string text
                required property string reasoning
                required property string notice
                readonly property bool user: role === "user"
                readonly property real bodyHeight: user ? userBubble.height : Math.max(transcript.avatarSize, assistantBody.implicitHeight)
                width: transcript.rowWidth
                height: bodyHeight + (copyMessage.visible ? Theme.spaceXs + copyMessage.height : 0)
                property real promptReveal: 1
                opacity: promptReveal
                transform: Translate { y: Theme.spaceSm * (1 - messageDelegate.promptReveal) }

                function animateNewPrompt() {
                    promptReveal = 1
                    if (user && AgentService.takePromptAnimation(index) && !background.reducedMotion) {
                        promptReveal = 0
                        promptEntrance.start()
                    }
                }

                Component.onCompleted: animateNewPrompt()
                ListView.onPooled: promptEntrance.stop()
                ListView.onReused: animateNewPrompt()

                NumberAnimation {
                    id: promptEntrance
                    target: messageDelegate
                    property: "promptReveal"
                    to: 1
                    duration: HAnimation.dashboardWidgetSwitchDuration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: HAnimation.dashboardWidgetSwitchCurve
                }

                Rectangle {
                    id: userBubble
                    objectName: "agentUserBubble"
                    visible: messageDelegate.user
                    anchors.right: parent.right
                    width: Math.min(parent.width * 0.8, Math.max(
                        userContent.hasCode ? Theme.controlHeight * 3 : 0,
                        userTextMeasure.implicitWidth + Theme.cardPadding * 2))
                    height: userContent.implicitHeight + Theme.spaceMd * 2
                    radius: Theme.largeRadius
                    color: root.composerFill

                    Text {
                        id: userTextMeasure
                        visible: false
                        font.family: Theme.fontFamily
                        font.pixelSize: root.chatFontSize
                        text: messageDelegate.user ? messageDelegate.text : ""
                        textFormat: Text.PlainText
                    }

                    MessageContent {
                        id: userContent
                        x: Theme.cardPadding
                        y: Theme.spaceMd
                        width: Math.max(0, userBubble.width - Theme.cardPadding * 2)
                        message: messageDelegate.user ? messageDelegate.text : ""
                    }
                }

                Loader {
                    id: assistantAvatar
                    active: !messageDelegate.user
                    sourceComponent: transcriptAvatar
                }

                Column {
                    id: assistantBody
                    objectName: "agentAssistantBody"
                    visible: !messageDelegate.user
                    x: transcript.avatarSize + Theme.spaceMd
                    width: Math.max(0, parent.width - x)
                    spacing: Theme.spaceSm
                    Caption {
                        visible: !!messageDelegate.reasoning
                        width: parent.width
                        text: "Reasoning\n" + messageDelegate.reasoning
                    }
                    Loader {
                        width: parent.width
                        active: !messageDelegate.user && !!messageDelegate.text
                        sourceComponent: MessageContent { markdown: true; message: messageDelegate.text }
                    }
                    Caption {
                        objectName: "agentTurnNotice"
                        visible: !!text
                        width: parent.width
                        text: messageDelegate.notice
                        color: messageDelegate.role === "error" ? Theme.danger : root.secondaryText
                    }
                }

                CopyAction {
                    id: copyMessage
                    objectName: "agentCopyMessage"
                    visible: payload.length > 0
                    x: messageDelegate.user ? messageDelegate.width - width : assistantBody.x
                    y: messageDelegate.bodyHeight + Theme.spaceXs
                    payload: messageDelegate.text
                    description: "Copy message"
                }
            }

            footer: Column {
                width: transcript.rowWidth
                visible: AgentService.asking || root.memoryReviewVisible
                spacing: Theme.spaceSm
                onHeightChanged: transcript.scheduleScroll()

                Row {
                    width: parent.width
                    visible: AgentService.asking
                    height: visible ? Math.max(transcript.avatarSize, implicitHeight) : 0
                    spacing: Theme.spaceMd

                    Loader {
                        active: AgentService.asking
                        sourceComponent: transcriptAvatar
                    }

                    Column {
                        width: Math.max(0, parent.width - transcript.avatarSize - Theme.spaceMd)
                        spacing: Theme.spaceSm
                        Caption {
                            width: parent.width
                            visible: !!AgentService.reasoning
                            text: "Reasoning\n" + AgentService.reasoning
                        }
                        Loader {
                            width: parent.width
                            active: AgentService.asking && !!AgentService.content
                            sourceComponent: MessageContent {
                                markdown: true
                                message: AgentService.content
                                streaming: true
                            }
                        }
                        Caption {
                            width: parent.width
                            visible: !AgentService.content
                            text: AgentService.cancelling ? "Cancelling…" : "Thinking…"
                            color: root.primaryText
                            font.pixelSize: Theme.fontSize
                        }
                    }
                }

                Repeater {
                    model: AgentService.memoryProposals
                    delegate: Rectangle {
                        id: review
                        objectName: "agentMemoryProposal"
                        required property var modelData
                        width: transcript.rowWidth
                        height: reviewContent.implicitHeight + Theme.cardPadding * 2
                        color: root.subtleFill
                        radius: Theme.radius

                        Column {
                            id: reviewContent
                            x: Theme.cardPadding
                            y: Theme.cardPadding
                            width: Math.max(0, parent.width - Theme.cardPadding * 2)
                            spacing: Theme.spaceXs

                            Caption {
                                objectName: "agentMemoryProposalTitle"
                                width: parent.width
                                text: ({add: "Add memory", update: "Update memory", delete: "Delete memory"})[review.modelData.operation]
                                color: root.primaryText
                                font.weight: Font.DemiBold
                            }
                            Caption {
                                objectName: "agentMemoryProposalSource"
                                width: parent.width
                                text: review.modelData.source + " · Expires at "
                                    + Qt.formatTime(new Date(review.modelData.expires_at * 1000), "HH:mm:ss")
                            }
                            Repeater {
                                model: [
                                    {label: "Before", value: review.modelData.before},
                                    {label: "After", value: review.modelData.after}
                                ]
                                delegate: Column {
                                    id: preview
                                    required property var modelData
                                    width: reviewContent.width
                                    visible: modelData.value !== null
                                    spacing: Theme.spaceXs
                                    Caption { width: parent.width; text: preview.modelData.label; font.weight: Font.DemiBold }
                                    Caption {
                                        objectName: preview.modelData.label === "Before" ? "agentMemoryProposalBefore" : "agentMemoryProposalAfter"
                                        width: parent.width
                                        text: preview.modelData.value ?? ""
                                        color: root.primaryText
                                    }
                                }
                            }
                            Caption {
                                objectName: "agentMemoryProposalTokens"
                                width: parent.width
                                text: "Projected profile · " + review.modelData.projected_used_tokens
                                    + " / " + review.modelData.budget_tokens + " tokens"
                            }
                            Flow {
                                id: reviewActions
                                width: parent.width
                                spacing: Theme.spaceXs
                                ChatAction {
                                    objectName: "agentConfirmMemoryProposal"
                                    width: Math.min(reviewActions.width, confirmLabel.advanceWidth + Theme.cardPadding * 2)
                                    text: "Confirm"
                                    selected: enabled
                                    selectedColor: Theme.accent
                                    enabled: !AgentService.busy
                                    onClicked: AgentService.resolveMemoryProposal(review.modelData.proposal_id, true)
                                    TextMetrics { id: confirmLabel; text: "Confirm"; font.family: Theme.fontFamily; font.pixelSize: Theme.fontSize }
                                }
                                ChatAction {
                                    objectName: "agentRejectMemoryProposal"
                                    width: Math.min(reviewActions.width, rejectLabel.advanceWidth + Theme.cardPadding * 2)
                                    text: "Reject"
                                    enabled: !AgentService.busy
                                    onClicked: AgentService.resolveMemoryProposal(review.modelData.proposal_id, false)
                                    TextMetrics { id: rejectLabel; text: "Reject"; font.family: Theme.fontFamily; font.pixelSize: Theme.fontSize }
                                }
                            }
                        }
                    }
                }
                Caption {
                    objectName: "agentMemoryProposalNotice"
                    width: parent.width
                    visible: !!text
                    text: AgentService.memoryProposalNotice
                }
            }
        }

        Component {
            id: transcriptAvatar
            Rectangle {
                objectName: "agentTranscriptAvatar"
                width: transcript.avatarSize
                height: width
                radius: width / 2
                color: root.subtleFill
                Text {
                    anchors.centerIn: parent
                    text: "󱁷"
                    font.family: Theme.iconFontFamily
                    font.pixelSize: Theme.fontSize
                    color: Theme.accent
                }
            }
        }

        Flickable {
            id: runtimeView
            objectName: "runtimePerformanceView"
            anchors.fill: parent
            visible: !root.setup && root.drawer === "runtime"
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            contentWidth: width
            contentHeight: runtimeContent.implicitHeight + Theme.spaceSm
            Controls.ScrollBar.vertical: Motion.HScrollBar {}
            readonly property var info: AgentService.runtime
            readonly property string stateName: AgentService.stopping ? "stopping" : info.state || ""
            readonly property bool running: stateName === "ready" || stateName === "restart required"
            readonly property string modelName: (info.model_path || "").split("/").pop()
            readonly property int runtimePid: info.pid || 0
            readonly property bool sampling: visible && root.panelActive
            property var samples: []
            property var previousSnapshot: null
            property var processStart: null

            function resetSamples() {
                samples = []
                previousSnapshot = null
                processStart = null
            }

            function sample() {
                if (!sampling || performanceSnapshot.running) return
                performanceSnapshot.sampledPid = runtimePid
                performanceSnapshot.running = true
            }

            onRuntimePidChanged: resetSamples()
            onSamplingChanged: {
                if (sampling) sample()
                else {
                    performanceSnapshot.running = false
                    resetSamples()
                }
            }

            Timer {
                interval: 2000
                repeat: true
                running: runtimeView.sampling
                onTriggered: runtimeView.sample()
            }

            Process {
                id: performanceSnapshot
                property int sampledPid: 0
                command: ["env", "--", Env.binDir + "/sysstats_snapshot.sh", "--pid", String(sampledPid)]
                stdout: StdioCollector { id: performanceOutput }
                onExited: (code, status) => {
                    if (!runtimeView.sampling || sampledPid !== runtimeView.runtimePid) return
                    const data = {}
                    if (code === 0 && status === 0) {
                        for (const line of performanceOutput.text.trim().split("\n")) {
                            const [key, value] = line.split("=")
                            if (value && Number.isFinite(Number(value))) data[key] = Number(value)
                        }
                    }
                    if (data.PROCESS_START !== undefined) {
                        if (runtimeView.processStart === null) runtimeView.processStart = data.PROCESS_START
                        if (runtimeView.processStart !== data.PROCESS_START) {
                            delete data.PROCESS_START
                            delete data.PROCESS_TICKS
                            delete data.PROCESS_RSS_KIB
                        }
                    }
                    const previous = runtimeView.previousSnapshot
                    const totalDelta = data.CPU_TOTAL - previous?.CPU_TOTAL
                    const processDelta = data.PROCESS_TICKS - previous?.PROCESS_TICKS
                    const validCpu = data.PROCESS_START !== undefined && data.PROCESS_START === previous?.PROCESS_START
                        && totalDelta > 0 && processDelta >= 0
                    runtimeView.samples = runtimeView.samples.concat([{
                        cpu: validCpu ? Math.min(100, 100 * processDelta / totalDelta) : null,
                        ram: data.PROCESS_RSS_KIB === undefined ? null : data.PROCESS_RSS_KIB / 1024,
                        temperature: data.TEMP_MILLIC === undefined ? null : data.TEMP_MILLIC / 1000,
                        totalRam: data.MEM_TOTAL_KB ? data.MEM_TOTAL_KB / 1024 : null
                    }]).slice(-30)
                    runtimeView.previousSnapshot = data
                }
            }

            onVisibleChanged: if (visible) contentY = 0

            Column {
                id: runtimeContent
                width: runtimeView.width
                spacing: Theme.sectionGap
                Caption {
                    width: parent.width
                    visible: !!text
                    text: AgentService.error
                    color: Theme.danger
                }

                Rectangle {
                    width: parent.width
                    height: summary.implicitHeight + Theme.cardPadding * 2
                    color: root.subtleFill
                    radius: Theme.largeRadius

                    Flow {
                        id: summary
                        x: Theme.cardPadding
                        y: Theme.cardPadding
                        width: parent.width - Theme.cardPadding * 2
                        spacing: Theme.spaceLg
                        readonly property bool stacked: root.compact || width < actions.implicitWidth + Theme.fontSize * 24
                        Column {
                            width: summary.stacked ? summary.width : Math.max(0, summary.width - actions.width - summary.spacing)
                            spacing: Theme.spaceSm
                            Row {
                                spacing: Theme.spaceSm
                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Theme.spaceSm
                                    height: width
                                    radius: width / 2
                                    color: runtimeView.stateName === "ready" ? Theme.success : Theme.fgMuted
                                }
                                Caption {
                                    objectName: "agentRuntimeStatus"
                                    text: AgentService.stopping ? "Stopping model…"
                                        : runtimeView.stateName ? runtimeView.stateName[0].toUpperCase() + runtimeView.stateName.slice(1)
                                        : AgentService.busy ? "Checking…" : "Status unavailable"
                                    font.pixelSize: Theme.fontSize + 3
                                    font.weight: Font.DemiBold
                                }
                            }
                            Caption {
                                width: parent.width
                                color: root.secondaryText
                                font.pixelSize: Theme.fontSize
                                text: runtimeView.modelName || (runtimeView.stateName === "stopped"
                                    ? "Start the runtime to chat locally." : "")
                                visible: !!text
                            }
                        }
                        Grid {
                            id: actions
                            readonly property real buttonWidth: Math.max(Theme.controlHeight * 3, actionLabel.advanceWidth + Theme.cardPadding * 2)
                            columns: summary.width >= 2 * buttonWidth + spacing ? 2 : 1
                            TextMetrics { id: actionLabel; text: "Restart"; font.family: Theme.fontFamily; font.pixelSize: Theme.fontSize }
                            topPadding: summary.stacked ? 0 : Theme.spaceXs
                            spacing: Theme.spaceMd
                            Repeater {
                                model: AgentService.asking || AgentService.stopping ? ["Stop"]
                                    : runtimeView.running ? ["Stop", "Restart"] : runtimeView.stateName === "stopped" ? ["Start"] : []
                                delegate: ChatAction {
                                    required property string modelData
                                    objectName: "runtime" + modelData
                                    width: actions.buttonWidth
                                    text: modelData === "Stop" ? "Stop model" : modelData
                                    idleColor: Theme.hoverMuted
                                    selected: modelData === "Start" || modelData === "Restart"
                                    enabled: modelData === "Stop" ? AgentService.canStopModel : !AgentService.busy
                                    onClicked: AgentService.manage(modelData.toLowerCase())
                                }
                            }
                        }
                    }
                }

                Flow {
                    width: parent.width
                    spacing: Theme.spaceSm
                    Caption {
                        height: Theme.controlHeight
                        width: root.compact ? parent.width : parent.width - refresh.width - parent.spacing
                        verticalAlignment: Text.AlignVCenter
                        text: runtimeView.info.model_path ? "Runtime details" : "Diagnostics"
                        font.pixelSize: Theme.fontSize + 2
                        font.weight: Font.DemiBold
                    }
                    ChatAction {
                        id: refresh
                        objectName: "runtimeRefresh"
                        text: "Refresh"
                        width: Theme.controlHeight * 3
                        enabled: !AgentService.busy && !AgentSettingsStore.saving
                        onClicked: root.refreshRuntimeDiagnostics()
                    }
                }

                Column {
                    width: parent.width
                    spacing: Theme.spaceMd
                    Repeater {
                        model: {
                            const data = runtimeView.info
                            return [
                                ["Address", data.host && data.port ? data.host + ":" + data.port : ""],
                                ["Process ID", data.pid],
                                ["Model file", data.model_path],
                                ["Server", data.server_bin],
                                ["Available RAM", data.available_ram_mb === undefined ? "" : data.available_ram_mb + " MiB"],
                                ["CPU temperature", data.cpu_temperature_c === undefined ? "" : data.cpu_temperature_c + " °C"]
                            ].filter(pair => !!pair[1])
                        }
                        delegate: Grid {
                            id: detail
                            required property var modelData
                            width: parent.width
                            columns: root.compact ? 1 : 2
                            columnSpacing: Theme.spaceMd
                            rowSpacing: Theme.spaceXs
                            Caption {
                                id: key
                                width: root.compact ? detail.width : detail.width * 0.23
                                text: detail.modelData[0]
                                font.pixelSize: Theme.fontSize
                            }
                            Caption {
                                width: root.compact ? detail.width : detail.width - key.width - detail.columnSpacing
                                text: String(detail.modelData[1])
                                font.pixelSize: Theme.fontSize
                                color: root.secondaryText
                            }
                        }
                    }
                }
                Column {
                    width: parent.width
                    spacing: Theme.spaceSm

                    Caption {
                        text: "Performance"
                        font.pixelSize: Theme.fontSize + 2
                        font.weight: Font.DemiBold
                    }
                    Caption {
                        width: parent.width
                        text: "Last minute · llama-server CPU and RAM · system CPU temperature"
                        color: root.secondaryText
                    }
                    Grid {
                        id: performanceGrid
                        width: parent.width
                        columns: width >= Theme.controlHeight * 16 ? 3 : width >= Theme.controlHeight * 10 ? 2 : 1
                        columnSpacing: Theme.spaceMd
                        rowSpacing: Theme.spaceMd

                        Repeater {
                            model: [
                                {key: "cpu", label: "CPU (total capacity)", unit: "%"},
                                {key: "ram", label: "RAM (RSS)", unit: " MiB"},
                                {key: "temperature", label: "CPU temperature", unit: " °C"}
                            ]
                            delegate: Rectangle {
                                id: metric
                                required property var modelData
                                readonly property var samples: runtimeView.samples
                                readonly property var latest: samples[samples.length - 1]
                                readonly property var value: latest?.[modelData.key]
                                readonly property real ceiling: modelData.key === "ram" ? latest?.totalRam || 1 : 100
                                width: (performanceGrid.width - (performanceGrid.columns - 1) * performanceGrid.columnSpacing) / performanceGrid.columns
                                height: metricContent.implicitHeight + Theme.cardPadding * 2
                                radius: Theme.largeRadius
                                color: root.subtleFill

                                Column {
                                    id: metricContent
                                    x: Theme.cardPadding
                                    y: Theme.cardPadding
                                    width: parent.width - Theme.cardPadding * 2
                                    spacing: Theme.spaceXs
                                    Caption {
                                        width: parent.width
                                        text: metric.modelData.label
                                        font.weight: Font.DemiBold
                                    }
                                    Caption {
                                        text: typeof metric.value !== "number" ? "—"
                                            : (metric.modelData.key === "cpu" ? metric.value.toFixed(1) : Math.round(metric.value))
                                                + metric.modelData.unit
                                        color: root.primaryText
                                        font.pixelSize: Theme.fontSize + 3
                                        font.weight: Font.DemiBold
                                    }
                                    Canvas {
                                        id: chart
                                        width: parent.width
                                        height: Theme.controlHeight * 1.5
                                        onWidthChanged: requestPaint()
                                        onHeightChanged: requestPaint()
                                        onAvailableChanged: if (available) requestPaint()
                                        Connections {
                                            target: metric
                                            function onSamplesChanged() { chart.requestPaint() }
                                        }
                                        Connections {
                                            target: Theme
                                            function onAccentChanged() { chart.requestPaint() }
                                        }
                                        onPaint: {
                                            const ctx = getContext("2d")
                                            ctx.reset()
                                            ctx.strokeStyle = Theme.hoverMuted
                                            ctx.beginPath()
                                            for (const y of [1, height / 2, height - 1]) {
                                                ctx.moveTo(0, y)
                                                ctx.lineTo(width, y)
                                            }
                                            ctx.stroke()
                                            ctx.strokeStyle = Theme.accent
                                            ctx.lineWidth = 2
                                            ctx.lineCap = "round"
                                            ctx.beginPath()
                                            const series = metric.samples
                                            let connected = false
                                            for (let i = 0; i < series.length; i++) {
                                                const value = series[i][metric.modelData.key]
                                                if (typeof value !== "number") { connected = false; continue }
                                                const x = 1 + (width - 2) * (30 - series.length + i) / 29
                                                const ratio = Math.max(0, Math.min(1, value / metric.ceiling))
                                                const y = height - 2 - (height - 4) * ratio
                                                if (connected) ctx.lineTo(x, y)
                                                else { ctx.moveTo(x - 0.5, y); ctx.lineTo(x, y) }
                                                connected = true
                                            }
                                            ctx.stroke()
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        Column {
            id: library
            visible: !AgentService.unavailable && root.records
            anchors.fill: parent
            spacing: Theme.spaceSm
            readonly property bool notes: root.drawer === "memory"
            Caption {
                width: parent.width
                visible: !!text
                text: AgentService.error
                color: Theme.danger
            }
            Row {
                spacing: Theme.spaceXs
                Caption {
                    width: library.width - Theme.controlHeight - parent.spacing
                    text: library.notes ? "Shared memory" : "Conversations"
                    font.weight: Font.DemiBold
                    anchors.verticalCenter: parent.verticalCenter
                }
                IconAction {
                    glyph: "󰐕"
                    label: library.notes ? "Add memory" : "New conversation"
                    enabled: !AgentService.busy
                    onClicked: {
                        if (!library.notes) { AgentService.newConversation(); root.openDrawer(""); return }
                        recordForm.show({id: null}, false, "")
                    }
                }
            }
            Column {
                id: capacityPanel
                width: parent.width
                spacing: Theme.spaceXs
                visible: library.notes
                readonly property var capacity: AgentService.memoryCapacity
                readonly property bool measured: capacity !== null && capacity.used_tokens !== null
                readonly property bool overBudget: capacity?.status === "over_budget"

                Caption {
                    id: capacityCaption
                    objectName: "agentMemoryCapacity"
                    width: parent.width
                    color: capacityPanel.overBudget ? Theme.danger : root.secondaryText
                    text: {
                        const data = capacityPanel.capacity
                        if (!data) return AgentService.memoryCapacityError
                            || (AgentService.busy ? "Checking token capacity…" : "")
                        const disabled = data.enabled ? "" : "Memory disabled · "
                        if (capacityPanel.measured) {
                            const balance = capacityPanel.overBudget
                                ? data.over_budget_tokens + " over budget"
                                : data.remaining_tokens + " remaining"
                            return disabled + data.used_tokens + " / " + data.budget_tokens + " tokens · " + balance
                        }
                        const reason = data.reason === "runtime_stopped" ? "model stopped"
                            : data.reason === "restart_required" ? "model restart required"
                            : data.reason === "busy" ? "model busy" : "tokenizer unavailable"
                        return disabled + "Token count unavailable · " + reason + " · " + data.budget_tokens + " token budget"
                    }
                }

                Controls.ProgressBar {
                    id: capacityBar
                    objectName: "agentMemoryCapacityBar"
                    width: parent.width
                    visible: capacityPanel.measured
                    to: Number(capacityPanel.capacity?.budget_tokens || 1)
                    value: Math.min(to, capacityPanel.capacity?.used_tokens || 0)
                    Accessible.name: capacityCaption.text
                    background: Rectangle {
                        implicitHeight: Theme.spaceXs
                        radius: Math.min(Theme.radius, height / 2)
                        color: Theme.hoverMuted
                    }
                    contentItem: Item {
                        Rectangle {
                            width: parent.width * capacityBar.visualPosition
                            height: parent.height
                            radius: Math.min(Theme.radius, height / 2)
                            color: capacityPanel.overBudget ? Theme.danger : Theme.accent
                        }
                    }
                }
            }
            Item {
                id: recordForm
                width: parent.width
                height: card.implicitHeight * reveal
                visible: expanded || reveal > 0
                enabled: expanded
                clip: true

                property var record: null
                property bool deleting: false
                property bool expanded: false
                property real reveal: 0

                function show(item, remove, text) {
                    record = item
                    deleting = remove
                    entry.text = text
                    expanded = true
                    animateTo(1, false)
                    if (!remove) entry.forceActiveFocus()
                }

                function dismiss(immediate) {
                    expanded = false
                    animateTo(0, immediate)
                }

                function animateTo(target, immediate) {
                    formSlide.stop()
                    if (immediate || background.reducedMotion) {
                        reveal = target
                    } else if (reveal !== target) {
                        formSlide.to = target
                        formSlide.start()
                    }
                }

                NumberAnimation {
                    id: formSlide
                    target: recordForm
                    property: "reveal"
                    duration: HAnimation.fast
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: HAnimation.dashboardWidgetSwitchCurve
                }

                Rectangle {
                    id: card
                    width: parent.width
                    implicitHeight: formContent.implicitHeight + 2 * Theme.spaceMd
                    y: parent.height - height
                    radius: Theme.radius
                    color: Qt.tint(Theme.surface, Qt.alpha(Theme.hoverMuted, 0.4))

                    Column {
                        id: formContent
                        x: Theme.spaceMd
                        y: Theme.spaceMd
                        width: Math.max(0, parent.width - 2 * Theme.spaceMd)
                        spacing: Theme.spaceSm
                        Caption {
                            width: parent.width
                            visible: recordForm.deleting
                            text: library.notes ? "Delete this memory?" : "Delete this conversation and all its turns?"
                        }
                        Caption {
                            width: parent.width
                            visible: recordForm.deleting && !!text
                            text: entry.text
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }
                        Editor {
                            id: entry
                            width: parent.width
                            visible: !recordForm.deleting
                            placeholderText: library.notes ? "Memory" : "Conversation name"
                            height: Math.min(library.height / 3, implicitHeight)
                            clip: true
                        }
                        Row {
                            anchors.right: parent.right
                            spacing: Theme.spaceSm
                            ChatAction {
                                text: recordForm.deleting ? "Delete" : "Save"
                                idleColor: recordForm.deleting ? Theme.dangerFill : Theme.accent
                                foregroundColor: Theme.onAccentColor
                                disabledColor: root.subtleFill
                                disabledForegroundColor: Theme.fgMuted
                                width: Theme.controlHeight * 2.5
                                enabled: !AgentService.busy && (recordForm.deleting || !!entry.text.trim())
                                onClicked: {
                                    const id = recordForm.record.id
                                    const action = recordForm.deleting ? "delete" : !library.notes ? "rename" : id === null ? "add" : "edit"
                                    AgentService.records(root.drawer, action, id, recordForm.deleting ? undefined : entry.text)
                                    recordForm.dismiss(false)
                                }
                            }
                            ChatAction { text: "Cancel"; width: Theme.controlHeight * 2.5; onClicked: recordForm.dismiss(false) }
                        }
                    }
                }
            }
            ListView {
                id: items
                width: parent.width
                height: Math.max(0, parent.height - y)
                spacing: Theme.spaceSm
                clip: true
                model: library.notes ? AgentService.memories : AgentService.conversations
                Controls.ScrollBar.vertical: Motion.HScrollBar {}
                Caption {
                    visible: !items.count && !AgentService.busy
                    text: library.notes ? "No saved memories." : "No saved conversations."
                }
                delegate: Row {
                    id: record
                    required property var modelData
                    width: items.width - Theme.spaceSm
                    spacing: Theme.spaceXs
                    enabled: !AgentService.busy
                    readonly property string value: library.notes ? (modelData.content || "") : (modelData.name || "")
                    Caption {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - (Theme.controlHeight + parent.spacing) * (library.notes ? 2 : 3)
                        text: record.value
                    }
                    IconAction {
                        visible: !library.notes
                        glyph: "󰍡"
                        label: "Open conversation"
                        onClicked: {
                            AgentService.records("conversation", "show", record.modelData.id)
                            root.openDrawer("")
                            transcript.scrollToLatest()
                        }
                    }
                    IconAction {
                        glyph: "󰏫"
                        label: library.notes ? "Edit memory" : "Rename"
                        onClicked: {
                            recordForm.show(record.modelData, false, record.value)
                        }
                    }
                    IconAction {
                        glyph: "󰆴"
                        label: "Delete"
                        onClicked: recordForm.show(record.modelData, true, record.value)
                    }
                }
            }
        }
    }

    Rectangle {
        id: footer
        transform: Translate { x: screenOffset.x }
        objectName: "agentComposer"
        visible: !root.setup && !root.drawer
        height: visible ? Theme.controlHeight * 2 + Theme.spaceMd * 3 : 0
        anchors { bottom: parent.bottom; left: parent.left; right: parent.right; margins: Theme.panelPadding }
        radius: Theme.largeRadius
        color: root.composerFill

        MouseArea {
            anchors.fill: parent
            onClicked: promptInput.forceActiveFocus()
        }

        Controls.ScrollView {
            objectName: "agentPromptScroll"
            anchors {
                top: parent.top; left: parent.left; right: parent.right
                margins: Theme.spaceMd
            }
            height: Theme.controlHeight
            clip: true
            Controls.ScrollBar.vertical: Motion.HScrollBar {}

            Editor {
                id: promptInput
                objectName: "agentPrompt"
                Accessible.name: "Message Tensey"
                font.pixelSize: root.chatFontSize
                background: null
                rightPadding: Theme.cardPadding
                Keys.onPressed: event => {
                    if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && !(event.modifiers & Qt.ShiftModifier)) {
                        event.accepted = true
                        if (!event.isAutoRepeat) root.submit()
                    }
                }
            }
        }

        ChatAction {
            id: proposeMemoryAction
            objectName: "agentProposeMemory"
            anchors { bottom: parent.bottom; left: parent.left; margins: Theme.spaceMd }
            width: proposeLabel.advanceWidth + Theme.cardPadding * 2
            text: "Propose memory"
            selected: root.proposeMemory
            selectedColor: Theme.accent
            enabled: !AgentService.busy
            Accessible.role: Accessible.CheckBox
            Accessible.checked: selected
            onClicked: root.proposeMemory = !root.proposeMemory
            TextMetrics { id: proposeLabel; text: proposeMemoryAction.text; font.family: Theme.fontFamily; font.pixelSize: Theme.fontSize }
            Settings.SettingsTooltip {
                target: proposeMemoryAction
                active: proposeMemoryAction.hovered
                text: "Ask for a shared memory proposal on this turn"
            }
        }

        ChatAction {
            id: send
            objectName: "agentSend"
            anchors { bottom: parent.bottom; right: parent.right; margins: Theme.spaceMd }
            width: height
            Accessible.name: AgentService.asking ? "Cancel request" : "Send"
            selected: enabled
            selectedColor: AgentService.asking ? Theme.dangerFill : Theme.accent
            pressedColor: selectedColor
            enabled: !AgentService.stopping && (AgentService.asking ? !AgentService.cancelling
                : !AgentService.busy && !AgentSettingsStore.saving && !!promptInput.text.trim())
            onClicked: AgentService.asking ? AgentService.cancel() : root.submit()

            Text {
                anchors.centerIn: parent
                text: AgentService.asking ? "■" : "▲"
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize + Theme.spaceXs
                font.bold: true
                color: send.foreground
            }
            Settings.SettingsTooltip { target: send; active: send.hovered; text: send.Accessible.name }
        }
    }
}
