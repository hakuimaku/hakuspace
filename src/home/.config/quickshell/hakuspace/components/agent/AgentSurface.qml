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
    readonly property bool greeting: setup || (!drawer && !AgentService.messages.count && !AgentService.asking)
    readonly property bool compact: body.width < Theme.controlHeight * 14
    readonly property real panelInset: width >= Theme.controlHeight * 18 && height >= Theme.controlHeight * 12
        ? Theme.panelPadding + Theme.cardPadding : Theme.panelPadding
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
    property var editing: null
    property bool deleting: false
    readonly property bool records: drawer === "conversation" || drawer === "memory"

    function openDrawer(name) {
        editing = null
        deleting = false
        drawer = drawer === name ? "" : name
        if (records) AgentService.records(drawer, "list")
        if (drawer === "runtime") AgentService.manage("status")
        if (!drawer) focusInput()
    }

    function submit() {
        if (AgentService.sendPrompt(promptInput.text)) {
            promptInput.clear()
            transcript.followLatest = true
        }
    }

    onPanelActiveChanged: {
        if (panelActive) focusInput()
        else quickSettings.close()
    }
    onWindowActiveChanged: if (windowActive) applyPromptFocus()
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
        readonly property var parts: ChatText.splitFences(message)
        readonly property bool hasCode: parts.some(part => part.code)
        spacing: Theme.spaceSm

        Repeater {
            model: messageContent.parts
            delegate: Loader {
                id: part
                required property var modelData
                width: messageContent.width
                sourceComponent: modelData.code ? codeBlock : prose

                Component {
                    id: prose
                    TextEdit {
                        text: part.modelData.text
                        textFormat: TextEdit.PlainText
                        wrapMode: TextEdit.Wrap
                        readOnly: true
                        selectByMouse: true
                        activeFocusOnTab: true
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize
                        color: root.primaryText
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.onAccentColor
                    }
                }

                Component {
                    id: codeBlock
                    Rectangle {
                        implicitHeight: codeColumn.implicitHeight + Theme.spaceSm * 2
                        color: root.composerFill
                        radius: Theme.radius

                        Column {
                            id: codeColumn
                            width: parent.width - Theme.spaceSm * 2
                            x: Theme.spaceSm
                            y: Theme.spaceSm
                            spacing: Theme.spaceXs

                            Item {
                                width: parent.width
                                height: copyCode.height

                                Text {
                                    anchors.left: parent.left
                                    anchors.right: copyCode.left
                                    anchors.rightMargin: Theme.spaceSm
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: part.modelData.label || "Code"
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    color: root.secondaryText
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSize - 2
                                }

                                CopyAction {
                                    id: copyCode
                                    anchors.right: parent.right
                                    payload: part.modelData.text
                                    description: "Copy code block"
                                }
                            }

                            TextEdit {
                                width: parent.width
                                text: part.modelData.text.replace(/\r?\n$/, "")
                                textFormat: TextEdit.PlainText
                                wrapMode: TextEdit.Wrap
                                readOnly: true
                                selectByMouse: true
                                activeFocusOnTab: true
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize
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
        width: height
        Accessible.name: label
        Text {
            anchors.centerIn: parent
            font.family: Theme.iconFontFamily
            font.pixelSize: Theme.fontSize + 3
            color: button.foreground
            text: button.glyph
        }
        Settings.SettingsTooltip { target: button; active: button.hovered; text: button.label }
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
        compact: root.compact
        anchors.topMargin: root.greeting && root.compact ? greeting.y + greeting.height + Theme.spaceMd : 0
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
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: root.panelInset }
        height: Theme.controlHeight

        Caption {
            id: title
            anchors.verticalCenter: parent.verticalCenter
            visible: !root.compact || root.setup
            text: "Tensey"
            color: root.primaryText
            font.pixelSize: Theme.fontSize + 3
            font.weight: Font.DemiBold
        }

        ChatAction {
            anchors.left: parent.left
            anchors.leftMargin: title.visible ? title.width + Theme.spaceMd : 0
            width: Math.max(0, Math.min(stateLabel.implicitWidth + Theme.cardPadding * 2, tools.x - x - Theme.spaceXs))
            visible: !root.setup
            enabled: !AgentService.busy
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
                text: root.drawer === "runtime" ? "Runtime" : AgentService.runtime.state || "Runtime"
            }
        }

        Row {
            id: tools
            anchors.right: parent.right
            spacing: root.compact ? Theme.spaceXs : Theme.spaceSm
            IconAction {
                glyph: "󰐕"
                label: "New conversation"
                visible: !root.setup
                enabled: !AgentService.busy
                onClicked: { AgentService.newConversation(); root.openDrawer("") }
            }
            IconAction {
                glyph: "󰋚"
                label: "Conversations"
                visible: !root.setup
                enabled: !AgentService.busy
                selected: root.drawer === "conversation"
                onClicked: root.openDrawer("conversation")
            }
            IconAction {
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
                    glyph: "󰒓"
                    label: "Quick settings"
                    selected: quickSettings.visible
                    onClicked: quickSettings.visible ? quickSettings.close() : quickSettings.open()
                }
            }
            IconAction { glyph: "󰅖"; label: "Close"; onClicked: root.requestClose() }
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
        x: Math.min(root.width - Theme.spaceSm - anchorLeft - width,
            Math.max(root.panelInset - anchorLeft, quickAnchor.width - width + Theme.spaceMd) + Theme.spaceMd)
        y: quickAnchor.height + Theme.spaceSm
        width: Math.min(Theme.controlHeight * 20, root.width - root.panelInset * 2)
        height: implicitHeight
        padding: root.compact ? Theme.cardPadding + Theme.spaceXs : Theme.panelPadding
        topPadding: shortPanel ? Theme.cardPadding : padding
        bottomPadding: topPadding
        focus: true
        readonly property bool shortPanel: root.height < Theme.controlHeight * 12
        readonly property real labelWidth: Math.ceil(longestLabel.advanceWidth)
        TextMetrics { id: longestLabel; text: "Thinking budget"; font.family: Theme.fontFamily; font.pixelSize: Theme.fontSize - 1 }
        onAboutToShow: AgentSettingsStore.reload()
        onClosed: if (root.panelActive) quickButton.forceActiveFocus()
        background: Rectangle {
            color: Theme.surfaceSubtle(1.25)
            radius: Theme.largeRadius
            border.width: 1
            border.color: Theme.hoverMuted
        }
        contentItem: Column {
            spacing: quickSettings.shortPanel ? Theme.spaceXs : Theme.spaceSm
            readonly property bool editable: AgentSettingsStore.valid && !AgentSettingsStore.anyBusy
                && !AgentSettingsStore.dirty && !AgentService.busy

            Caption {
                visible: !quickSettings.shortPanel
                text: "Quick settings"
                font.pixelSize: Theme.fontSize
                font.weight: Font.DemiBold
                color: Theme.fg
            }

            Grid {
                id: quickContent
                width: parent.width
                columns: width >= Theme.controlHeight * 13 ? 2 : 1
                readonly property bool stackedLabels: columns === 2 && width < Theme.controlHeight * 16
                columnSpacing: Theme.spaceLg
                rowSpacing: stackedLabels ? Theme.spaceSm : Theme.spaceXs

                Repeater {
                    model: [
                        {section: "runtime", key: "threads", label: "Threads"},
                        {section: "runtime", key: "gpu_layers", label: "GPU layers"},
                        {section: "runtime", key: "ctx_size", label: "Context size", unit: "tokens"},
                        {section: "runtime", key: "batch_size", label: "Batch size", unit: "tokens"},
                        {section: "inference", key: "max_tokens", label: "Output limit", unit: "tokens"},
                        {section: "runtime", key: "reasoning_budget", label: "Thinking budget", unit: "tokens"}
                    ]
                    delegate: quickSlider
                }
            }

            Row {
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
                    value: AgentSettingsStore.values.runtime?.reasoning
                    onChosen: value => AgentSettingsStore.saveQuick("runtime", "reasoning", value)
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
                        anchors.right: reloadQuick.visible ? reloadQuick.left : moreQuick.left
                        anchors.rightMargin: Theme.spaceSm
                        anchors.verticalCenter: parent.verticalCenter
                        maximumLineCount: 1
                        elide: Text.ElideRight
                        color: AgentSettingsStore.error ? Theme.danger : Theme.fgDescription
                        text: AgentSettingsStore.saving ? "Saving…"
                            : AgentSettingsStore.loading ? "Loading…"
                            : AgentSettingsStore.dirty ? "Finish your draft in Agent Settings to edit here."
                            : AgentSettingsStore.error || AgentSettingsStore.notice
                        HoverHandler { id: quickStatusHover }
                        Settings.SettingsTooltip {
                            target: quickStatus
                            active: quickStatus.truncated && quickStatusHover.hovered
                            text: quickStatus.text
                        }
                    }
                    ChatAction {
                        id: reloadQuick
                        anchors.right: moreQuick.left
                        text: "Reload"
                        height: parent.height
                        visible: AgentSettingsStore.conflict && !AgentSettingsStore.dirty
                        width: Theme.controlHeight * 3
                        enabled: !AgentSettingsStore.anyBusy
                        onClicked: AgentSettingsStore.reload()
                    }
                    ChatAction {
                        id: moreQuick
                        anchors.right: parent.right
                        text: "More ›"
                        height: parent.height
                        Accessible.name: "Open Agent Settings"
                        width: Theme.controlHeight * 3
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
            readonly property var saved: AgentSettingsStore.values[modelData.section]?.[modelData.key]
            readonly property bool editable: !!field && quickSettings.contentItem.editable
            readonly property string title: modelData.label + (modelData.unit ? " (" + modelData.unit + ")" : "")
            width: (quickContent.width - (quickContent.columns - 1) * quickContent.columnSpacing) / quickContent.columns
            readonly property bool stacked: quickContent.stackedLabels
            readonly property real controlHeight: quickSettings.shortPanel && !stacked ? Theme.controlHeight - Theme.spaceSm
                : Theme.controlHeight - Theme.spaceXs
            spacing: Theme.spaceXs

            Caption {
                width: parent.width
                text: control.title
                visible: control.stacked
                color: Theme.fg
            }

            Row {
                width: parent.width
                height: control.controlHeight
                spacing: Theme.spaceSm

                Column {
                    width: quickSettings.labelWidth
                    visible: !control.stacked
                    anchors.verticalCenter: parent.verticalCenter
                    Caption {
                        width: parent.width
                        wrapMode: Text.NoWrap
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
                    value: Number(control.saved ?? from)
                    property bool changedDuringDrag: false

                    function commitValue() {
                        AgentSettingsStore.saveQuick(control.modelData.section, control.modelData.key, value)
                        value = Qt.binding(() => Number(control.saved ?? from))
                    }

                    onMoved: {
                        if (pressed) changedDuringDrag = true
                        else commitValue()
                    }
                    onPressedChanged: {
                        if (!pressed && changedDuringDrag) {
                            changedDuringDrag = false
                            commitValue()
                        }
                    }
                }

                Controls.TextField {
                    id: number
                    objectName: "quick-" + control.modelData.key
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.fontSize * 5
                    height: Theme.controlHeight - Theme.spaceSm
                    enabled: control.editable
                    text: String(slider.pressed ? slider.value : control.saved ?? "")
                    Accessible.name: control.title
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
                    onEditingFinished: {
                        AgentSettingsStore.saveQuick(control.modelData.section, control.modelData.key, text)
                        text = Qt.binding(() => String(slider.pressed ? slider.value : control.saved ?? ""))
                    }
                }
            }
        }
    }

    Item {
        id: body
        anchors {
            top: header.bottom; bottom: footer.top; left: parent.left; right: parent.right
            leftMargin: root.panelInset; rightMargin: root.panelInset
            topMargin: Theme.sectionGap; bottomMargin: root.drawer ? 0 : Theme.sectionGap
        }
        Column {
            id: greeting
            anchors.left: parent.left
            y: Math.max(0, (parent.height - height) * (root.compact ? 0.18 : 0.5))
            width: root.compact ? parent.width : parent.width * 0.48
            visible: root.greeting
            spacing: Theme.spaceMd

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
                font.pixelSize: Theme.fontSize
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
            anchors.fill: parent
            visible: !AgentService.unavailable && !root.drawer
            model: AgentService.messages
            clip: true
            reuseItems: true
            spacing: Theme.spaceMd
            Controls.ScrollBar.vertical: Motion.HScrollBar {}
            property bool followLatest: true
            onMovementEnded: followLatest = atYEnd
            onContentHeightChanged: if (followLatest && !moving && !scroll.running) scroll.start()
            onVisibleChanged: if (visible) scroll.start()
            Timer {
                id: scroll
                interval: 32
                onTriggered: if (transcript.followLatest && !transcript.moving) transcript.positionViewAtEnd()
            }
            delegate: Item {
                id: bubble
                required property string role
                required property string text
                required property string reasoning
                readonly property bool user: role === "user"
                width: transcript.width - Theme.spaceMd
                height: bubbleBody.implicitHeight + Theme.spaceMd
                Rectangle {
                    anchors.fill: bubbleBody
                    anchors.margins: -Theme.spaceSm
                    visible: bubble.user
                    color: root.composerFill
                    radius: Theme.largeRadius
                }
                Column {
                    id: bubbleBody
                    width: bubble.width * (bubble.user ? 0.82 : 1) - Theme.spaceMd
                    x: bubble.user ? bubble.width - width - Theme.spaceSm : Theme.spaceSm
                    y: Theme.spaceSm
                    spacing: Theme.spaceXs
                    Row {
                        spacing: Theme.spaceSm
                        Caption {
                            anchors.verticalCenter: parent.verticalCenter
                            text: bubble.user ? "You" : "Tensey"
                            color: Theme.accent
                        }
                        CopyAction { payload: bubble.text; description: "Copy message" }
                    }
                    Caption {
                        visible: !!bubble.reasoning
                        width: parent.width
                        text: "Reasoning\n" + bubble.reasoning
                    }
                    MessageContent { width: parent.width; message: bubble.text }
                }
            }
            footer: Column {
                width: transcript.width - Theme.spaceMd
                spacing: Theme.spaceXs
                Caption {
                    width: parent.width
                    visible: !!AgentService.reasoning
                    text: "Reasoning\n" + AgentService.reasoning
                }
                Caption {
                    width: parent.width
                    visible: AgentService.asking
                    text: AgentService.content || (AgentService.cancelling ? "Cancelling…" : "Thinking…")
                    color: root.primaryText
                    font.pixelSize: Theme.fontSize
                }
                onHeightChanged: if (!scroll.running) scroll.start()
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
            readonly property string stateName: info.state || ""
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
                                    text: runtimeView.stateName ? runtimeView.stateName[0].toUpperCase() + runtimeView.stateName.slice(1)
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
                                    ? "Start the runtime or run Doctor to check your setup." : "")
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
                                model: runtimeView.running ? ["Stop", "Restart"] : runtimeView.stateName === "stopped" ? ["Start"] : []
                                delegate: ChatAction {
                                    required property string modelData
                                    objectName: "runtime" + modelData
                                    width: actions.buttonWidth
                                    text: modelData
                                    idleColor: Theme.hoverMuted
                                    selected: modelData === "Start" || modelData === "Restart"
                                    enabled: !AgentService.busy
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
                        width: root.compact ? parent.width : parent.width - refresh.width - doctor.width - parent.spacing * 2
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
                        enabled: !AgentService.busy
                        onClicked: AgentService.manage("status")
                    }
                    ChatAction {
                        id: doctor
                        objectName: "runtimeDoctor"
                        text: "Doctor"
                        width: Theme.controlHeight * 3
                        enabled: !AgentService.busy
                        onClicked: AgentService.manage("doctor")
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
                        root.editing = {id: null}
                        root.deleting = false
                        entry.text = ""
                        entry.forceActiveFocus()
                    }
                }
            }
            Column {
                width: parent.width
                visible: root.editing !== null
                spacing: Theme.spaceSm
                Caption {
                    width: parent.width
                    visible: root.deleting
                    text: "Delete " + (library.notes ? "memory" : "conversation and all turns") + " #" + root.editing?.id + "?"
                }
                Editor {
                    id: entry
                    width: parent.width
                    visible: !root.deleting
                    placeholderText: library.notes ? "Memory" : "Conversation name"
                    height: Math.min(library.height / 3, implicitHeight)
                    clip: true
                }
                Row {
                    spacing: Theme.spaceSm
                    ChatAction {
                        text: root.deleting ? "Delete" : "Save"
                        width: Theme.controlHeight * 2.5
                        enabled: !AgentService.busy && (root.deleting || !!entry.text.trim())
                        onClicked: {
                            const id = root.editing.id
                            const action = root.deleting ? "delete" : !library.notes ? "rename" : id === null ? "add" : "edit"
                            AgentService.records(root.drawer, action, id, root.deleting ? undefined : entry.text)
                            root.editing = null
                        }
                    }
                    ChatAction { text: "Cancel"; width: Theme.controlHeight * 2.5; onClicked: root.editing = null }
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
                        text: "#" + record.modelData.id + "   " + record.value
                    }
                    IconAction {
                        visible: !library.notes
                        glyph: "󰍡"
                        label: "Open conversation"
                        onClicked: {
                            AgentService.records("conversation", "show", record.modelData.id)
                            root.openDrawer("")
                            transcript.followLatest = true
                        }
                    }
                    IconAction {
                        glyph: "󰏫"
                        label: library.notes ? "Edit memory" : "Rename"
                        onClicked: {
                            root.editing = record.modelData
                            root.deleting = false
                            entry.text = record.value
                            entry.forceActiveFocus()
                        }
                    }
                    IconAction {
                        glyph: "󰆴"
                        label: "Delete"
                        onClicked: { root.editing = record.modelData; root.deleting = true }
                    }
                }
            }
        }
    }

    Column {
        id: footer
        visible: !root.setup
        height: visible ? implicitHeight : 0
        anchors { bottom: parent.bottom; left: parent.left; right: parent.right; margins: root.panelInset }
        spacing: Theme.spaceSm
        Caption {
            width: parent.width
            visible: !!text
            maximumLineCount: 4
            elide: Text.ElideRight
            color: AgentService.error ? Theme.danger : root.secondaryText
            text: {
                if (AgentService.error) return AgentService.error
                if (AgentService.busy) return AgentService.cancelling ? "Cancelling…" : AgentService.operation + "…"
                if (root.drawer) return ""
                const counts = AgentService.usage
                return [AgentService.conversationId ? "#" + AgentService.conversationId + " " + AgentService.conversationName : "",
                    counts ? (counts.input_tokens ?? "–") + " in  ·  " + (counts.output_tokens ?? "–") + " out  ·  " + (counts.total_tokens ?? "–") + " total" : "",
                    AgentService.finishReason === "length" ? "Output limit reached" : "",
                    AgentService.finishReason ? (AgentService.historySaved ? "Saved" : "Not saved") : ""].filter(Boolean).join("  ·  ")
            }
        }
        Row {
            visible: !root.drawer
            width: parent.width
            spacing: Theme.spaceSm
            Controls.ScrollView {
                width: parent.width - send.width - parent.spacing
                height: Math.min(Math.max(Theme.controlHeight, promptInput.implicitHeight), root.height / 4)
                clip: true
                Editor {
                    id: promptInput
                    objectName: "agentPrompt"
                    placeholderText: "Ask Tensey…"
                    Keys.onPressed: event => {
                        if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && !(event.modifiers & Qt.ShiftModifier)) {
                            event.accepted = true
                            if (!event.isAutoRepeat) root.submit()
                        }
                    }
                }
            }
            IconAction {
                id: send
                objectName: "agentSend"
                glyph: AgentService.asking ? "󰓛" : "󰒊"
                label: AgentService.asking ? "Cancel request" : "Send"
                selected: enabled
                enabled: AgentService.asking ? !AgentService.cancelling : !AgentService.busy && !AgentSettingsStore.saving && !!promptInput.text.trim()
                onClicked: AgentService.asking ? AgentService.cancel() : root.submit()
            }
        }
    }
}
