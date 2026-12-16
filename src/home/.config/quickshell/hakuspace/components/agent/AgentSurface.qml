pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Dialogs
import QtQuick.Shapes
import QtQuick.Window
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
    property string openingConversationId: ""

    readonly property color primaryText: Theme.overlayInk
    readonly property color secondaryText: Qt.alpha(Theme.overlayInk, 0.72)
    readonly property color mutedText: Qt.alpha(Theme.overlayInk, 0.48)
    readonly property color subtleFill: Qt.tint(Theme.surface, Qt.alpha(Theme.overlayInk, 0.06))
    readonly property color composerFill: Qt.tint(Theme.surface, Qt.alpha(Theme.overlayInk, 0.08))
    readonly property color errorFill: Qt.tint(Theme.surface, Qt.alpha(Theme.danger, 0.16))

    readonly property bool chatMode: AgentService.mode === "chat"
    readonly property bool showConversation: AgentService.ready
        || (AgentService.phase === "checking" && AgentService.doctorData?.ready === true)
    property bool conversationDrawerOpen: false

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

    function selectConversation(conversationId) {
        if (AgentService.conversationId === conversationId) {
            conversationDrawerOpen = false
            focusInput()
        } else if (AgentService.openConversation(conversationId)) {
            openingConversationId = conversationId
        }
    }

    onPanelActiveChanged: {
        if (panelActive) focusInput()
        else {
            promptFocusPending = false
            levelPopup.close()
            AgentService.cancelSettings()
            settingsConfirmation.close()
        }
    }
    onWindowActiveChanged: if (windowActive) applyPromptFocus()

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

    Connections {
        target: AgentService
        function onModeChanged() { background.noteActivity() }
        function onConversationIdChanged() {
            background.noteActivity()
            AgentService.cancelSettings()
            chatTranscriptView.scrollToLatest()
            if (!root.openingConversationId || AgentService.conversationId !== root.openingConversationId) return
            root.openingConversationId = ""
            root.conversationDrawerOpen = false
            root.focusInput()
        }
        function onChatHistoryErrorChanged() {
            if (AgentService.chatHistoryError) root.openingConversationId = ""
        }
        function onSettingsPreviewChanged() {
            if (AgentService.settingsPreview && root.panelActive && !root.chatMode) settingsConfirmation.open()
            else settingsConfirmation.close()
        }
    }

    function _submitPrompt() {
        if (!actionBtn.canSend) return
        if (AgentService.sendPrompt(promptInput.text.trim())) {
            promptInput.clear()
            if (chatMode) chatTranscriptView.scrollToLatest()
            else agentTranscriptView.scrollToLatest()
        }
    }

    function openPathDialog(dialog) {
        dialog.lease = UiState.beginNativeDialog("agent")
        if (dialog.lease) dialog.open()
    }

    function finishPathDialog(lease, urls) {
        if (!lease || UiState.nativeDialogOwner !== "agent" || UiState.nativeDialogSerial !== lease) return
        if (UiState.activePanel === "agent" && !UiState.agentCloseRequested) {
            const paths = Array.from(urls, ChatText.pathReference).filter(path => path.length > 0)
            if (paths.length) {
                const draft = promptInput.text
                promptInput.text = draft + (draft && !/\s$/.test(draft) ? " " : "") + paths.join(" ")
                promptInput.cursorPosition = promptInput.length
            }
            Qt.callLater(root.focusInput)
        }
        UiState.endNativeDialog(lease)
    }

    Keys.onEscapePressed: event => {
        root.requestClose()
        event.accepted = true
    }
    onVisibleChanged: if (!visible) pathMenu.close()

    TextEdit {
        id: clipboard
        visible: false
        textFormat: TextEdit.PlainText
    }

    FileDialog {
        id: fileDialog
        property int lease: 0
        title: "Select files to reference"
        fileMode: FileDialog.OpenFiles
        onAccepted: root.finishPathDialog(lease, selectedFiles)
        onRejected: root.finishPathDialog(lease, [])
        Component.onDestruction: UiState.endNativeDialog(lease)
    }

    FolderDialog {
        id: folderDialog
        property int lease: 0
        title: "Select a folder to reference"
        onAccepted: root.finishPathDialog(lease, [selectedFolder])
        onRejected: root.finishPathDialog(lease, [])
        Component.onDestruction: UiState.endNativeDialog(lease)
    }

    component ChatAction: Motion.MorphButton {
        hoverScaleOnly: true
        height: Theme.controlHeight
        radius: Theme.radius
        idleColor: root.subtleFill
        hoverColor: Theme.hoverMuted
        pressedColor: Theme.hoverMuted
        foregroundColor: root.primaryText
        hoverForegroundColor: foregroundColor
        activeFocusOnTab: true
        focused: activeFocus
        Accessible.role: Accessible.Button
        Accessible.name: text
        Accessible.onPressAction: if (enabled) clicked()
        Keys.onReturnPressed: clicked()
        Keys.onEnterPressed: clicked()
        Keys.onSpacePressed: clicked()
    }

    Controls.Popup {
        id: settingsConfirmation
        objectName: "agent-settings-confirmation"
        parent: root
        anchors.centerIn: parent
        width: Math.min(root.width - Theme.panelPadding * 2, Theme.controlHeight * 12)
        padding: Theme.panelPadding
        modal: true
        focus: true
        closePolicy: Controls.Popup.CloseOnEscape
        readonly property var preview: AgentService.settingsPreview
        onOpened: cancelSettingsButton.forceActiveFocus()
        onClosed: {
            if (preview) AgentService.respondToSettings(preview.operation, false)
            root.focusInput()
        }
        background: Rectangle {
            radius: Theme.largeRadius
            color: Theme.surface
            border.color: Theme.hoverMuted
        }
        contentItem: Column {
            spacing: Theme.spaceMd
            Text {
                width: parent.width
                text: settingsConfirmation.preview?.label || ""
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize
                font.weight: Font.DemiBold
                color: root.primaryText
            }
            Text {
                width: parent.width
                text: settingsConfirmation.preview?.setting || ""
                textFormat: Text.PlainText
                wrapMode: Text.WrapAnywhere
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize
                color: root.secondaryText
            }
            Text {
                width: parent.width
                text: {
                    const preview = settingsConfirmation.preview
                    if (!preview) return ""
                    const value = data => preview.unit ? data + preview.unit : typeof data === "string" ? data : data ? "On" : "Off"
                    return "Current " + value(preview.current) + " → Target " + value(preview.target)
                }
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize
                color: root.primaryText
            }
            Text {
                width: parent.width
                text: {
                    const preview = settingsConfirmation.preview
                    if (!preview) return ""
                    const choices = preview.constraints?.values
                    return preview.dependency + (choices ? "\nAllowed values: " + choices.join(", ") : "")
                        + "\nEligible · No conflict · " + AgentService.settingsSeconds + "s left"
                        + (preview.unrelated_draft ? "\nOther Settings drafts will be kept." : "")
                }
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize
                color: root.secondaryText
            }
            Row {
                spacing: Theme.spaceSm
                ChatAction {
                    id: cancelSettingsButton
                    objectName: "agent-settings-cancel"
                    width: Theme.controlHeight * 3
                    text: "Cancel"
                    KeyNavigation.right: applySettingsButton
                    onClicked: if (settingsConfirmation.preview)
                        AgentService.respondToSettings(settingsConfirmation.preview.operation, false)
                }
                ChatAction {
                    id: applySettingsButton
                    objectName: "agent-settings-apply"
                    width: Theme.controlHeight * 3
                    text: "Apply"
                    KeyNavigation.left: cancelSettingsButton
                    enabled: !!settingsConfirmation.preview && AgentService.settingsSeconds > 0
                    onClicked: if (settingsConfirmation.preview)
                        AgentService.respondToSettings(settingsConfirmation.preview.operation, true)
                }
            }
        }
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

    readonly property var modelOptions: AgentService.models.map(model => {
        const names = String(model.checkpoint || "").split("/")
        const tip = {
            fast: "Quick lookups",
            balanced: "Everyday tasks",
            power: "More involved tasks"
        }[model.id]
        return { value: model.id, label: model.id, icon: "󰍛", subtitle: [
            names[names.length - 1], model.installed ? tip : "Download required"
        ].filter(Boolean).join(" · ") }
    })
    readonly property var levelOptions: AgentService.levels.map(level => ({
        value: level, subtitle: {
            low: "Use when RAM is tight",
            medium: "Start here for everyday tasks",
            high: "Larger tasks with RAM to spare"
        }[level] || ""
    }))

    readonly property string hwSummary: {
        var metrics = AgentService.liveMetrics
        const cpu = SysStats.hasCpu ? SysStats.cpu + "%" : "—"
        var temp = metrics && Number.isFinite(metrics.cpu_temp_c)
            ? metrics.cpu_temp_c.toFixed(0) + "°C" : "—"
        var memory = "—"
        if (metrics && metrics.llm_running === false) memory = "off"
        else if (metrics && Number.isFinite(metrics.llm_pss_kib)) {
            const mib = metrics.llm_pss_kib / 1024
            memory = mib < 1024 ? mib.toFixed(0) + " MiB" : (mib / 1024).toFixed(1) + " GiB"
        }
        return "CPU " + cpu + " · " + temp + " · LLM " + memory
    }

    AgentBackground {
        id: background
        // Keep the artwork in panel coordinates even when the history drawer moves the text.
        x: mainLayout.x + bodyArea.x
        y: mainLayout.y + bodyArea.y
        width: bodyArea.width
        height: bodyArea.height + mainLayout.spacing
        greetingWidth: Math.max(welcomeTitle.implicitWidth, Math.min(greeting.maxWidth, detailMetrics.advanceWidth))
        greetingOffset: conversationArea.x / 2
        visible: root.showConversation
        readonly property string requestScene: {
            const count = AgentService.messageCount
            const messages = root.chatMode ? AgentService.chatMessages : AgentService.agentMessages
            const tail = count === 0 ? null : messages.get(count - 1)?.modelData
            if (AgentService.phase === "running")
                return root.chatMode && tail?.streaming ? "responding" : "thinking"
            if (!tail) return "welcome"
            if (tail.outcome === "failed" || tail.outcome === "interrupted"
                    || (tail.outcome === "partial" && !tail.text.trim()))
                return "confused"
            return "listening"
        }
        readonly property bool waiting: root.panelActive && active && AgentService.phase === "ready"
        readonly property bool canRest: waiting && requestScene === "listening"
        property bool resting: false
        scene: canRest && resting ? "resting" : requestScene
        idle: waiting && (scene === "welcome" || scene === "listening")
        onCanRestChanged: noteActivity()

        function noteActivity() {
            resting = false
            if (canRest) restDelay.restart()
            else restDelay.stop()
        }

        Timer {
            id: restDelay
            interval: 60000
            onTriggered: background.resting = true
        }
    }

    Column {
        id: mainLayout
        anchors.fill: parent
        anchors.margins: Theme.panelPadding
        spacing: Theme.spaceLg

        // 1. Minimal header bar (brand + clickable status pill on left, compact actions on right)
        Item {
            id: headerBar
            width: parent.width
            height: Theme.controlHeight

            Row {
                id: headerIdentity
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, headerActions.x - Theme.spaceSm)
                spacing: Theme.spaceMd

                Item {
                    id: modeSlot
                    width: Math.min(headerIdentity.width, Math.ceil(modeTitleMetrics.advanceWidth) + Theme.controlHeight * 3)
                    height: Theme.controlHeight
                    anchors.verticalCenter: parent.verticalCenter

                    Settings.SettingsChoiceRow {
                        hoverScaleOnly: true
                        id: modeChoice
                        objectName: "agent-mode-choice"
                        anchors.fill: parent
                        popupParent: modeSlot
                        idleColor: Theme.surface
                        hoverScaleDelta: 0.05
                        foregroundColor: root.primaryText
                        hoverForegroundColor: foregroundColor
                        disabledForegroundColor: foregroundColor
                        showFocusUnderline: false
                        focusColor: idleColor
                        triggerIconColor: Theme.accent
                        triggerIconPixelSize: Theme.fontSize + Theme.spaceMd
                        triggerTitlePixelSize: Theme.fontSize + 2
                        triggerArrowColor: activeFocus ? Theme.accent : root.secondaryText
                        triggerArrowText: modelChoice.triggerArrowText
                        triggerArrowFontFamily: modelChoice.triggerArrowFontFamily
                        triggerArrowPixelSize: modelChoice.triggerArrowPixelSize
                        triggerArrowRotation: 180
                        popupBackgroundColor: root.composerFill
                        enabled: AgentService.canSwitchMode && !UiState.nativeDialogOpen
                        value: AgentService.mode
                        options: [
                            { value: "chat", label: "Tensey - Chatbot", icon: "󱁷" },
                            { value: "agent", label: "Tensey - Agent", icon: "󰙃" }
                        ]
                        onChosen: value => AgentService.selectMode(value)
                    }
                }

                TextMetrics {
                    id: modeTitleMetrics
                    font.family: Theme.fontFamily
                    font.pixelSize: modeChoice.triggerTitlePixelSize
                    text: "Tensey - Chatbot"
                }

                // Clickable hardware/health status pill (triggers verify)
                Motion.MorphButton {
                    hoverScaleOnly: true
                    id: statusButton
                    height: Theme.controlHeight - Theme.spaceSm
                    width: Math.min(statusText.implicitWidth + statusIndicator.width + statusRow.spacing + Theme.spaceLg,
                        Math.max(0, headerIdentity.width - modeChoice.width - headerIdentity.spacing))
                    visible: width >= Theme.controlHeight * 2
                    radius: Theme.radius
                    border.width: 0
                    enabled: !AgentService.busy
                    idleColor: root.subtleFill
                    hoverColor: root.subtleFill
                    pressedColor: root.subtleFill
                    disabledColor: root.subtleFill
                    disabledOpacity: 0.7
                    hoverScaleDelta: 0.05
                    hoverXScaleDelta: 0
                    anchors.verticalCenter: parent.verticalCenter
                    onClicked: AgentService.verify()

                    Row {
                        id: statusRow
                        anchors.centerIn: parent
                        spacing: Theme.spaceSm

                        Rectangle {
                            id: statusIndicator
                            width: 7
                            height: 7
                            radius: 4
                            anchors.verticalCenter: parent.verticalCenter
                            color: AgentService.phase === "error" || AgentService.phase === "missing_cli"
                                ? Theme.danger
                                : AgentService.phase === "needs_setup" ? Theme.warning
                                : AgentService.busy ? Theme.accent
                                : Theme.success
                        }

                        Text {
                            id: statusText
                            width: Math.max(0, statusButton.width - statusIndicator.width - statusRow.spacing - Theme.spaceLg)
                            text: AgentService.cliInstalled ? root.hwSummary : "Verify"
                            elide: Text.ElideRight
                            font.family: Theme.fontFamily
                            font.pixelSize: Math.max(10, Theme.fontSize - 2)
                            color: (AgentService.liveMetrics || AgentService.hardwareInfo)?.can_run_local === false
                                ? Theme.danger : root.secondaryText
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                }
            }

            Row {
                id: headerActions
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.spaceSm

                Motion.MorphButton {
                    id: headerNewChat
                    objectName: "agent-new-chat"
                    hoverScaleOnly: true
                    visible: root.chatMode
                    enabled: AgentService.canSwitchMode && (AgentService.messageCount > 0
                        || (AgentService.chatHistoryAvailable && (!AgentService.conversationId
                            || AgentService.chatHistory.some(row => row.conversation_id === AgentService.conversationId && row.title))))
                    height: Theme.controlHeight
                    width: newChatLabel.implicitWidth + Theme.spaceLg * 1.5
                    radius: Theme.radius
                    border.width: 0
                    idleColor: root.subtleFill
                    hoverColor: root.subtleFill
                    pressedColor: root.subtleFill
                    hoverScaleDelta: 0.05
                    hoverXScaleDelta: 0
                    Accessible.name: "New chat"
                    onClicked: {
                        AgentService.clearMessages()
                        root.focusInput()
                    }

                    Text {
                        id: newChatLabel
                        anchors.centerIn: parent
                        text: "New chat"
                        font.family: Theme.fontFamily
                        font.pixelSize: Math.max(11, Theme.fontSize - 2)
                        color: root.secondaryText
                    }
                }

                Motion.MorphButton {
                    hoverScaleOnly: true
                    visible: AgentService.serverHealthy
                    height: Theme.controlHeight
                    width: stopLlmLabel.implicitWidth + Theme.spaceLg * 1.5
                    radius: Theme.radius
                    border.width: 0
                    idleColor: root.subtleFill
                    hoverColor: root.subtleFill
                    pressedColor: root.subtleFill
                    hoverScaleDelta: 0.05
                    hoverXScaleDelta: 0
                    onClicked: AgentService.stopServer()

                    Text {
                        id: stopLlmLabel
                        anchors.centerIn: parent
                        text: "Stop LLM"
                        font.family: Theme.fontFamily
                        font.pixelSize: Math.max(11, Theme.fontSize - 2)
                        color: root.secondaryText
                    }
                }

                ChatAction {
                    id: clearAgentChat
                    objectName: "agent-clear-transcript"
                    visible: !root.chatMode
                    enabled: AgentService.canSwitchMode && AgentService.agentMessages.count > 0
                    width: height
                    hoverScaleDelta: 0.05
                    Accessible.name: "Clear agent chat"
                    onClicked: {
                        AgentService.clearMessages()
                        root.focusInput()
                    }

                    Text {
                        anchors.centerIn: parent
                        text: "󰃢"
                        font.family: Theme.iconFontFamily
                        font.pixelSize: Theme.fontSize + Theme.spaceXs
                        color: clearAgentChat.foreground
                    }

                    Settings.SettingsTooltip {
                        target: clearAgentChat
                        active: clearAgentChat.hovered || clearAgentChat.activeFocus
                        text: clearAgentChat.Accessible.name
                    }
                }

                ChatAction {
                    id: headerSettings
                    objectName: "agent-settings"
                    width: height
                    enabled: root.panelActive && !UiState.nativeDialogOpen
                    Accessible.name: "Agent settings"
                    onClicked: root.requestSettings()

                    Text {
                        anchors.centerIn: parent
                        text: "󰒓"
                        font.family: Theme.iconFontFamily
                        font.pixelSize: Theme.fontSize + Theme.spaceXs
                        color: headerSettings.foreground
                    }

                    Settings.SettingsTooltip {
                        target: headerSettings
                        active: headerSettings.hovered || headerSettings.activeFocus
                        text: headerSettings.Accessible.name
                    }
                }

                Motion.MorphButton {
                    hoverScaleOnly: true
                    height: Theme.controlHeight
                    width: Theme.controlHeight
                    radius: Theme.radius
                    border.width: 0
                    idleColor: root.subtleFill
                    hoverColor: root.subtleFill
                    pressedColor: root.subtleFill
                    hoverScaleDelta: 0.05
                    hoverXScaleDelta: 0
                    onClicked: root.requestClose()

                    Text {
                        anchors.centerIn: parent
                        text: "×"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize + 3
                        color: root.secondaryText
                    }
                }
            }

        }

        // 2. Main conversation / setup area
        Item {
            id: bodyArea
            width: parent.width
            clip: true
            height: Math.max(Theme.comfortableControlHeight * 2, mainLayout.height
                - headerBar.height
                - (composerBox.visible ? composerBox.height + Theme.spaceLg : 0)
                - Theme.spaceLg)

            // 2a. Missing CLI / Setup / Verify card
            Rectangle {
                id: setupCard
                anchors.fill: parent
                radius: Theme.largeRadius
                color: root.subtleFill
                border.width: 0
                visible: AgentService.phase === "missing_cli"
                    || AgentService.phase === "installing_cli"
                    || AgentService.phase === "needs_setup"
                    || AgentService.phase === "setting_up"
                    || (AgentService.phase === "checking" && !root.showConversation)
                    || (AgentService.phase === "error" && !AgentService.ready)

                Flickable {
                    id: setupScroll
                    width: Math.min(Math.max(0, setupCard.width - Theme.cardPadding * 2), 540 + Theme.spaceSm * 2)
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: parent.top
                    anchors.topMargin: Theme.spaceSm
                    anchors.bottom: setupActions.visible ? setupActions.top : parent.bottom
                    anchors.bottomMargin: Theme.spaceSm
                    contentWidth: width
                    contentHeight: setupDetails.implicitHeight
                    flickableDirection: Flickable.VerticalFlick
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true

                    readonly property bool receivingLogs: AgentService.phase === "installing_cli"
                        || AgentService.phase === "setting_up"
                    property bool followLog: true
                    onMovementEnded: followLog = atYEnd
                    onContentHeightChanged: {
                        if (receivingLogs && followLog) Qt.callLater(followLatestLog)
                    }

                    function followLatestLog() {
                        if (receivingLogs && followLog && !moving && !setupScrollbar.pressed)
                            contentY = Math.max(0, contentHeight - height)
                    }

                    Connections {
                        target: AgentService
                        function onPhaseChanged() {
                            setupScroll.contentY = 0
                            setupScroll.followLog = true
                        }
                    }

                    Controls.ScrollBar.vertical: Motion.HScrollBar {
                        id: setupScrollbar
                        onPressedChanged: if (!pressed) setupScroll.followLog = setupScroll.atYEnd
                    }

                    Column {
                        id: setupDetails
                        width: Math.max(0, setupScroll.width - Theme.spaceSm * 2)
                        x: Theme.spaceSm
                        y: Math.max(0, (setupScroll.height - implicitHeight) / 2)
                        spacing: Theme.spaceSm

                        Text {
                            width: parent.width
                            wrapMode: Text.Wrap
                            horizontalAlignment: Text.AlignHCenter
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize + 3
                            font.weight: Font.DemiBold
                            color: root.primaryText
                            text: AgentService.phase === "missing_cli" ? "Tensey not installed"
                                : AgentService.phase === "installing_cli" ? "Cloning Tensey repository…"
                                : AgentService.phase === "needs_setup" ? "Tensey Setup Required"
                                : AgentService.phase === "setting_up" ? "Setting up Tensey…"
                                : AgentService.phase === "checking" ? "Verifying Tensey…"
                                : "Tensey Error"
                        }

                        Text {
                            width: parent.width
                            wrapMode: Text.Wrap
                            horizontalAlignment: Text.AlignHCenter
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 1
                            color: AgentService.errorMessage ? Theme.danger : root.secondaryText
                            text: AgentService.errorMessage || AgentService.statusMessage || "Checking environment…"
                        }

                        Column {
                            width: parent.width
                            spacing: Theme.spaceSm
                            visible: AgentService.issues.length > 0

                            Repeater {
                                model: AgentService.issues
                                delegate: Text {
                                    required property var modelData
                                    width: parent.width
                                    wrapMode: Text.Wrap
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Math.max(11, Theme.fontSize - 2)
                                    color: modelData.severity === "error" ? Theme.danger : Theme.warning
                                    text: "• [" + modelData.code + "] " + modelData.message
                                }
                            }
                        }

                        // Show determinate progress bar only when real percentage telemetry is reported.
                        Column {
                            width: parent.width
                            spacing: Theme.spaceXs
                            visible: (AgentService.phase === "setting_up" || AgentService.phase === "installing_cli")
                                && AgentService.setupProgress >= 0

                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                elide: Text.ElideMiddle
                                font.family: Theme.fontFamily
                                font.pixelSize: Math.max(11, Theme.fontSize - 2)
                                color: root.secondaryText
                                text: AgentService.setupProgressLabel || (Math.round(AgentService.setupProgress * 100) + "%")
                            }

                            Rectangle {
                                width: parent.width
                                height: Theme.spaceXs + 2
                                radius: height / 2
                                color: root.composerFill
                                clip: true

                                Rectangle {
                                    height: parent.height
                                    radius: parent.radius
                                    color: Theme.accent
                                    width: parent.width * Math.max(0, Math.min(1, AgentService.setupProgress))
                                    Behavior on width {
                                        NumberAnimation { duration: HAnimation.fast; easing.type: Easing.OutCubic }
                                    }
                                }
                            }
                        }

                        Rectangle {
                            width: parent.width
                            height: setupLogLines.implicitHeight + Theme.spaceSm * 2
                            radius: Theme.radius
                            color: root.composerFill
                            border.width: 1
                            border.color: Theme.hoverMuted
                            visible: AgentService.setupLogs.length > 0

                            Column {
                                id: setupLogLines
                                width: Math.max(0, parent.width - Theme.spaceSm * 2)
                                x: Theme.spaceSm
                                y: Theme.spaceSm
                                spacing: 2

                                Repeater {
                                    model: AgentService.setupLogs
                                    delegate: Text {
                                        required property string modelData
                                        width: setupLogLines.width
                                        wrapMode: Text.WrapAnywhere
                                        textFormat: Text.PlainText
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Math.max(10, Theme.fontSize - 3)
                                        color: modelData.indexOf("[error]") === 0 || modelData.indexOf("[stderr]") === 0
                                            ? Theme.danger
                                            : modelData.indexOf("[done]") === 0
                                                ? Theme.accent
                                                : root.secondaryText
                                        text: modelData
                                    }
                                }
                            }
                        }
                    }
                }

                Row {
                    id: setupActions
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: Theme.spaceSm
                    visible: AgentService.phase !== "checking"

                    Motion.MorphButton {
                        hoverScaleOnly: true
                        visible: AgentService.phase === "missing_cli"
                        height: Theme.comfortableControlHeight
                        width: installBtnText.implicitWidth + Theme.panelPadding * 1.5
                        radius: Theme.radius
                        border.width: 0
                        idleColor: Theme.accent
                        hoverColor: Theme.accent
                        pressedColor: Theme.accent
                        hoverScaleDelta: 0.05
                        hoverXScaleDelta: 0
                        onClicked: AgentService.installCli()

                        Text {
                            id: installBtnText
                            anchors.centerIn: parent
                            text: "Clone Tensey Repository"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize
                            font.weight: Font.DemiBold
                            color: Theme.onAccentColor
                        }
                    }

                    Motion.MorphButton {
                        hoverScaleOnly: true
                        visible: (AgentService.phase === "needs_setup" || AgentService.phase === "error") && AgentService.cliInstalled
                        height: Theme.comfortableControlHeight
                        width: setupBtnText.implicitWidth + Theme.panelPadding * 1.5
                        radius: Theme.radius
                        border.width: 0
                        idleColor: Theme.accent
                        hoverColor: Theme.accent
                        pressedColor: Theme.accent
                        hoverScaleDelta: 0.05
                        hoverXScaleDelta: 0
                        onClicked: AgentService.runSetup([AgentService.selectedModel])

                        Text {
                            id: setupBtnText
                            anchors.centerIn: parent
                            text: "Run Setup (download " + AgentService.selectedModel + ")"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize
                            font.weight: Font.DemiBold
                            color: Theme.onAccentColor
                        }
                    }

                    Motion.MorphButton {
                        hoverScaleOnly: true
                        visible: AgentService.phase === "error" && !AgentService.cliInstalled
                        height: Theme.comfortableControlHeight
                        width: retryBtnText.implicitWidth + Theme.panelPadding * 1.5
                        radius: Theme.radius
                        border.width: 0
                        idleColor: Theme.accent
                        hoverColor: Theme.accent
                        pressedColor: Theme.accent
                        hoverScaleDelta: 0.05
                        hoverXScaleDelta: 0
                        onClicked: AgentService.verify()

                        Text {
                            id: retryBtnText
                            anchors.centerIn: parent
                            text: "Retry Verify"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize
                            font.weight: Font.DemiBold
                            color: Theme.onAccentColor
                        }
                    }

                    Motion.MorphButton {
                        hoverScaleOnly: true
                        visible: AgentService.phase === "setting_up" || AgentService.phase === "installing_cli"
                        height: Theme.comfortableControlHeight
                        width: cancelSetupText.implicitWidth + Theme.panelPadding * 1.5
                        radius: Theme.radius
                        border.width: 0
                        idleColor: root.composerFill
                        hoverColor: root.composerFill
                        pressedColor: root.composerFill
                        hoverScaleDelta: 0.05
                        hoverXScaleDelta: 0
                        onClicked: AgentService.cancel()

                        Text {
                            id: cancelSetupText
                            anchors.centerIn: parent
                            text: "Cancel"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize
                            color: Theme.danger
                        }
                    }
                }
            }

            ChatAction {
                id: drawerToggle
                objectName: "agent-conversation-drawer-toggle"
                z: 3
                visible: root.chatMode && AgentService.chatHistoryAvailable && root.showConversation
                enabled: AgentService.ready
                width: height
                radius: width / 2
                idleColor: Theme.surface
                selectedColor: Theme.surface
                selectedForegroundColor: Theme.accent
                selected: root.conversationDrawerOpen
                hoverScaleDelta: 0.05
                Accessible.name: selected ? "Hide conversations" : "Show conversations"
                onClicked: {
                    root.conversationDrawerOpen = !root.conversationDrawerOpen
                    if (root.conversationDrawerOpen && AgentService.chatHistoryError) {
                        AgentService.chatHistoryNeedsRefresh = true
                    }
                }

                Text {
                    anchors.centerIn: parent
                    text: "󰍜"
                    font.family: Theme.iconFontFamily
                    font.pixelSize: Theme.fontSize + Theme.spaceXs
                    color: drawerToggle.foreground
                }

                Settings.SettingsTooltip {
                    target: drawerToggle
                    active: drawerToggle.hovered || drawerToggle.activeFocus
                    text: drawerToggle.Accessible.name
                }
            }

            Loader {
                id: conversationSidebar
                z: 2
                readonly property bool requested: root.conversationDrawerOpen && drawerToggle.visible
                property real reveal: requested ? 1 : 0
                active: false
                visible: drawerToggle.visible && (requested || reveal > 0.001)
                enabled: requested
                opacity: reveal
                onRequestedChanged: if (requested) active = true
                Component.onCompleted: if (requested) active = true
                width: Math.min(bodyArea.width / 3, Theme.controlHeight * 6)
                anchors.top: drawerToggle.bottom
                anchors.topMargin: Theme.spaceSm
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                transform: Translate { x: -conversationSidebar.width * (1 - conversationSidebar.reveal) }

                Behavior on reveal {
                    NumberAnimation {
                        duration: conversationSidebar.requested ? HAnimation.sidebarToolOpenDuration : HAnimation.sidebarToolCloseDuration
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: conversationSidebar.requested ? HAnimation.sidebarToolOpenCurve : HAnimation.sidebarToolCloseCurve
                    }
                }

                sourceComponent: Rectangle {
                    id: historySidebar
                    objectName: "agent-conversation-sidebar"
                    radius: Theme.largeRadius
                    color: root.composerFill
                    border.width: 0
                    readonly property int innerPadding: Theme.spaceMd
                    property Item actionRow: null
                    property string actionChatId: ""
                    property string actionCaption: ""
                    property Item actionAnchor: null

                    function showRowActions(row, anchor, chatId, caption) {
                        actionDismiss.stop()
                        actionRow = row
                        actionAnchor = anchor
                        actionChatId = chatId
                        actionCaption = caption
                    }

                    MouseArea { anchors.fill: parent }

                    Item {
                        parent: root
                        anchors.fill: parent
                        z: 1
                        visible: conversationSidebar.requested && !chatActionPopup.visible
                        containmentMask: QtObject {
                            function contains(position: point): bool {
                                if (drawerToggle.contains(drawerToggle.mapFromItem(root, position))) return false
                                if (historySidebar.contains(historySidebar.mapFromItem(root, position))) return false
                                return !(actionFlare.enabled && actionFlare.visible
                                    && actionFlare.contains(actionFlare.mapFromItem(root, position)))
                            }
                        }

                        TapHandler {
                            gesturePolicy: TapHandler.DragThreshold
                            onTapped: root.conversationDrawerOpen = false
                        }
                    }

                    function refresh() {
                        if (conversationSidebar.requested && AgentService.canSwitchMode) AgentService.loadChatHistory()
                    }

                    Component.onCompleted: Qt.callLater(refresh)
                    onVisibleChanged: {
                        if (visible) Qt.callLater(refresh)
                        else {
                            actionRow = null
                            chatActionPopup.close()
                        }
                    }

                    Connections {
                        target: AgentService
                        function onCanSwitchModeChanged() {
                            if (AgentService.canSwitchMode) Qt.callLater(historySidebar.refresh)
                        }
                        function onChatHistoryNeedsRefreshChanged() {
                            if (AgentService.chatHistoryNeedsRefresh) Qt.callLater(historySidebar.refresh)
                        }
                        function onChatHistoryLoadingChanged() {
                            if (!AgentService.chatHistoryLoading) Qt.callLater(historySidebar.refresh)
                        }
                    }

                    ChatAction {
                        id: sidebarNewChat
                        objectName: "agent-conversation-new"
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.margins: historySidebar.innerPadding
                        text: "+"
                        fontSize: Theme.fontSize + Theme.spaceSm
                        idleColor: "transparent"
                        hoverColor: idleColor
                        pressedColor: idleColor
                        foregroundColor: Theme.accent
                        Accessible.name: "New chat"
                        enabled: AgentService.canSwitchMode && (!AgentService.conversationId || AgentService.messageCount > 0
                            || AgentService.chatHistory.some(row => row.conversation_id === AgentService.conversationId && row.title))
                        onClicked: AgentService.clearMessages()

                        Settings.SettingsTooltip {
                            target: sidebarNewChat
                            active: sidebarNewChat.hovered || sidebarNewChat.activeFocus
                            text: sidebarNewChat.Accessible.name
                        }
                    }

                    Text {
                        id: historyStatus
                        anchors.top: sidebarNewChat.bottom
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.margins: historySidebar.innerPadding
                        visible: text.length > 0
                        wrapMode: Text.Wrap
                        maximumLineCount: 3
                        elide: Text.ElideRight
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize
                        color: AgentService.chatHistoryError ? Theme.danger : root.mutedText
                        text: AgentService.chatHistoryError || (AgentService.chatHistoryLoading && !AgentService.chatHistory.length
                            ? "Loading chats…" : "")
                    }

                    ListView {
                        id: historyList
                        anchors.top: historyStatus.visible ? historyStatus.bottom : sidebarNewChat.bottom
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.margins: historySidebar.innerPadding
                        model: AgentService.chatHistory
                        currentIndex: AgentService.chatHistory.findIndex(row => row.conversation_id === AgentService.conversationId)
                        onCurrentIndexChanged: if (currentIndex < 0) historyPill.targetItem = null
                        spacing: Theme.spaceXs
                        clip: true
                        Controls.ScrollBar.vertical: Motion.HScrollBar { id: historyScrollbar }

                        Motion.SelectionPill {
                            id: historyPill
                            objectName: "agent-conversation-selection-pill"
                            parent: historyList.contentItem
                            coordinateSpace: historyList.contentItem
                        }

                        delegate: FocusScope {
                            id: historyRow
                            required property var modelData
                            readonly property string chatId: modelData.conversation_id
                            readonly property string preview: String(modelData.first_prompt || "").replace(/\s+/g, " ").trim()
                            readonly property string caption: modelData.title || preview || (modelData.turn_count === 0 ? "Untitled"
                                : Qt.formatDateTime(new Date(modelData.updated_at * 1000), "yyyy-MM-dd HH:mm")
                                  + " · " + chatId.slice(0, 4))
                            readonly property bool selected: chatId === AgentService.conversationId
                            width: historyList.width
                            height: Theme.controlHeight
                            enabled: AgentService.canSwitchMode
                            z: 1
                            clip: true

                            function showActions() {
                                historySidebar.showRowActions(historyRow, historyEntry, chatId, caption)
                            }

                            onActiveFocusChanged: {
                                if (activeFocus) showActions()
                                else if (historySidebar.actionRow === historyRow) actionDismiss.restart()
                            }

                            HoverHandler {
                                id: historyHover
                                onHoveredChanged: {
                                    if (hovered) historyRow.showActions()
                                    else if (historySidebar.actionRow === historyRow) actionDismiss.restart()
                                }
                            }

                            ChatAction {
                                id: historyEntry
                                readonly property string caption: historyRow.caption
                                objectName: "agent-conversation-" + historyRow.chatId
                                width: parent.width
                                idleColor: "transparent"
                                hoverColor: root.subtleFill
                                selectedColor: "transparent"
                                selected: historyRow.selected
                                selectedOverridesHover: true
                                Component.onCompleted: if (selected) historyPill.targetItem = historyEntry
                                onSelectedChanged: if (selected) historyPill.targetItem = historyEntry
                                Accessible.name: caption
                                Accessible.selected: selected
                                KeyNavigation.right: renameChatButton.visible ? renameChatButton : deleteChatButton
                                onClicked: root.selectConversation(historyRow.chatId)

                                Text {
                                    anchors.fill: parent
                                    anchors.leftMargin: Theme.spaceSm
                                    anchors.rightMargin: Theme.spaceSm + historyScrollbar.width
                                    verticalAlignment: Text.AlignVCenter
                                    text: historyEntry.caption
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSize
                                    color: historyEntry.foreground
                                }
                            }

                        }
                    }

                    Timer {
                        id: actionDismiss
                        interval: HAnimation.buttonHoverDuration
                        onTriggered: {
                            if (!flareHover.hovered && !actionFlare.activeFocus && !historySidebar.actionRow?.activeFocus)
                                historySidebar.actionRow = null
                        }
                    }

                    FocusScope {
                        id: actionFlare
                        objectName: "agent-conversation-action-flare"
                        z: 2
                        readonly property real rowTop: historySidebar.actionRow
                            ? historyList.y + historySidebar.actionRow.y - historyList.contentY : historyList.y
                        readonly property bool rowInView: !!historySidebar.actionRow && rowTop < historyList.y + historyList.height
                            && rowTop + Theme.controlHeight > historyList.y
                        readonly property real rowInset: (height - Theme.controlHeight) / 2
                        readonly property real flareY: Math.max(historyList.y - rowInset,
                            Math.min(rowTop - rowInset, historyList.y + historyList.height - height + rowInset))
                        property real reveal: rowInView && conversationSidebar.requested ? 1 : 0
                        property real lastY: historyList.y
                        onFlareYChanged: if (rowInView) lastY = flareY
                        onRowInViewChanged: if (rowInView) lastY = flareY
                        x: historySidebar.width - historySidebar.innerPadding
                        y: lastY
                        width: historySidebar.innerPadding + shapeWidth
                        height: Theme.controlHeight + Theme.spaceSm * 4
                        visible: reveal > 0.001 || rowInView
                        enabled: rowInView && AgentService.canSwitchMode
                        readonly property real shapeWidth: (actionButtons.implicitWidth + Theme.spaceMd * 2) * reveal

                        Behavior on reveal {
                            NumberAnimation {
                                duration: HAnimation.spatial
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: HAnimation.spatialCurve
                            }
                        }

                        HoverHandler {
                            id: flareHover
                            onHoveredChanged: {
                                if (hovered) actionDismiss.stop()
                                else actionDismiss.restart()
                            }
                        }

                        onActiveFocusChanged: if (!activeFocus) actionDismiss.restart()

                        Shape {
                            id: flareShape
                            x: historySidebar.innerPadding
                            width: actionFlare.shapeWidth
                            height: parent.height
                            visible: width > 0
                            preferredRendererType: Shape.CurveRenderer

                            ShapePath {
                                fillColor: historySidebar.color
                                strokeColor: "transparent"
                                PathSvg {
                                    path: {
                                        const w = flareShape.width
                                        const h = flareShape.height
                                        const shoulder = Math.min(Theme.spaceMd, w / 3)
                                        const inset = Theme.spaceSm
                                        const r = Math.min(Theme.radius, w / 3)
                                        return "M 0 0 Q 0 " + inset + " " + shoulder + " " + inset
                                            + " H " + (w - r) + " Q " + w + " " + inset + " " + w + " " + (inset + r)
                                            + " V " + (h - inset - r) + " Q " + w + " " + (h - inset) + " " + (w - r) + " " + (h - inset)
                                            + " H " + shoulder + " Q 0 " + (h - inset) + " 0 " + h
                                    }
                                }
                            }
                        }

                        Row {
                            id: actionButtons
                            x: historySidebar.innerPadding + Theme.spaceMd
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: Theme.spaceXs
                            opacity: Math.max(0, (actionFlare.reveal - 0.7) / 0.3)
                            enabled: actionFlare.reveal > 0.7

                            ChatAction {
                                id: renameChatButton
                                objectName: "agent-conversation-rename-" + historySidebar.actionChatId
                                visible: AgentService.chatTitlesAvailable
                                width: height
                                idleColor: "transparent"
                                hoverColor: idleColor
                                pressedColor: idleColor
                                hoverForegroundColor: Theme.accent
                                focusForegroundColor: Theme.accent
                                Accessible.name: "Rename conversation"
                                KeyNavigation.left: historySidebar.actionAnchor
                                KeyNavigation.right: deleteChatButton
                                onClicked: chatActionPopup.edit(historySidebar.actionChatId, historySidebar.actionCaption, false)
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰏫"
                                    font.family: Theme.iconFontFamily
                                    font.pixelSize: Theme.fontSize
                                    color: renameChatButton.foreground
                                }
                            }

                            ChatAction {
                                id: deleteChatButton
                                objectName: "agent-conversation-delete-" + historySidebar.actionChatId
                                width: height
                                idleColor: "transparent"
                                hoverColor: idleColor
                                pressedColor: idleColor
                                hoverForegroundColor: Theme.danger
                                focusForegroundColor: Theme.danger
                                Accessible.name: "Delete conversation"
                                KeyNavigation.left: renameChatButton.visible ? renameChatButton : historySidebar.actionAnchor
                                onClicked: chatActionPopup.edit(historySidebar.actionChatId, historySidebar.actionCaption, true)
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰆴"
                                    font.family: Theme.iconFontFamily
                                    font.pixelSize: Theme.fontSize
                                    color: deleteChatButton.foreground
                                }
                            }
                        }
                    }

                    Controls.Popup {
                        id: chatActionPopup
                        objectName: "agent-conversation-action-popup"
                        parent: root
                        x: (root.width - width) / 2
                        y: mainLayout.y + bodyArea.y + conversationSidebar.y
                        width: Math.min(root.width - Theme.panelPadding * 2, Theme.controlHeight * 10)
                        padding: Theme.panelPadding
                        modal: true
                        focus: true
                        transformOrigin: Item.Top
                        property string chatId: ""
                        property string caption: ""
                        property bool deleting: false

                        enter: Transition {
                            ParallelAnimation {
                                NumberAnimation { property: "opacity"; from: 0; to: 1; duration: HAnimation.fast; easing.type: Easing.OutCubic }
                                NumberAnimation { property: "scale"; from: 0.98; to: 1; duration: HAnimation.fast; easing.type: Easing.OutCubic }
                            }
                        }
                        exit: Transition {
                            ParallelAnimation {
                                NumberAnimation { property: "opacity"; to: 0; duration: HAnimation.fast; easing.type: Easing.OutCubic }
                                NumberAnimation { property: "scale"; to: 0.98; duration: HAnimation.fast; easing.type: Easing.OutCubic }
                            }
                        }

                        function edit(id, title, removing) {
                            chatId = id
                            caption = title
                            deleting = removing
                            if (!removing) chatTitleInput.text = title.slice(0, chatTitleInput.maximumLength)
                            open()
                        }

                        function submit() {
                            if (deleting ? AgentService.deleteConversation(chatId)
                                         : AgentService.renameConversation(chatId, chatTitleInput.text)) close()
                        }

                        onOpened: {
                            if (deleting) cancelChatAction.forceActiveFocus()
                            else {
                                chatTitleInput.forceActiveFocus()
                                chatTitleInput.selectAll()
                            }
                        }
                        background: Rectangle {
                            radius: Theme.largeRadius
                            color: Theme.surface
                            border.color: Theme.hoverMuted
                        }
                        contentItem: Column {
                            spacing: Theme.spaceMd
                            Text {
                                width: parent.width
                                text: chatActionPopup.deleting ? "Delete conversation?" : "Rename conversation"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize
                                font.weight: Font.DemiBold
                                color: root.primaryText
                            }
                            Text {
                                width: parent.width
                                visible: chatActionPopup.deleting
                                text: chatActionPopup.caption
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize
                                color: root.secondaryText
                            }
                            Controls.TextField {
                                id: chatTitleInput
                                objectName: "agent-conversation-title-input"
                                width: parent.width
                                visible: !chatActionPopup.deleting
                                maximumLength: 80
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize
                                color: root.primaryText
                                selectionColor: Theme.accent
                                selectedTextColor: Theme.onAccentColor
                                Accessible.name: "Conversation title"
                                onAccepted: chatActionPopup.submit()
                                background: Rectangle {
                                    radius: Theme.radius
                                    color: root.composerFill
                                }
                            }
                            Row {
                                spacing: Theme.spaceSm
                                ChatAction {
                                    id: cancelChatAction
                                    width: Theme.controlHeight * 3
                                    text: "Cancel"
                                    onClicked: chatActionPopup.close()
                                }
                                ChatAction {
                                    objectName: "agent-conversation-confirm-action"
                                    width: Theme.controlHeight * 3
                                    text: chatActionPopup.deleting ? "Delete" : "Save"
                                    foregroundColor: chatActionPopup.deleting ? Theme.danger : root.primaryText
                                    enabled: AgentService.canSwitchMode && (chatActionPopup.deleting || !!chatTitleInput.text.trim())
                                    onClicked: chatActionPopup.submit()
                                }
                            }
                        }
                    }
                }
            }

            // 2b. Ready / Running chat area (familiar Gemini / Claude / ChatGPT UX)
            Item {
                id: conversationArea
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: (conversationSidebar.width + Theme.spaceMd) * conversationSidebar.reveal
                visible: root.showConversation

                Column {
                    id: greeting
                    readonly property real maxWidth: 540
                    z: 1
                    anchors.centerIn: parent
                    width: Math.min(parent.width, maxWidth)
                    spacing: Theme.spaceXs
                    visible: AgentService.messageCount === 0

                    Text {
                        id: welcomeTitle
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: "How can I help?"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize + 5
                        font.weight: Font.DemiBold
                        color: root.primaryText
                    }

                    TextMetrics {
                        id: detailMetrics
                        font: welcomeDetail.font
                        text: AgentService.selectedModelInstalled ? welcomeDetail.agentDetail : welcomeDetail.text
                    }

                    Text {
                        id: welcomeDetail
                        readonly property string modelSuffix: " · " + AgentService.selectedModel + " / " + AgentService.selectedLevel
                        readonly property string agentDetail: "Local read-only Linux advisor" + modelSuffix
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                        color: root.mutedText
                        text: AgentService.selectedModelInstalled
                            ? (root.chatMode ? "Local chatbot" + modelSuffix : agentDetail)
                            : "Model " + AgentService.selectedModel + " is not downloaded yet. Click Download below or pick another model."
                    }
                }

                // Conversation ListView (User bubbles right-aligned, Assistant clean left-aligned)
                component TranscriptView: ListView {
                    id: messageList
                    reuseItems: true
                    property bool showMemoryNotice: false
                    anchors.fill: parent
                    anchors.bottomMargin: statusLine.visible ? (statusLine.height + Theme.spaceSm) : 0
                    clip: true
                    spacing: Theme.spaceLg
                    Controls.ScrollBar.vertical: Motion.HScrollBar { id: transcriptScrollbar }
                    property bool followLatest: true
                    onCountChanged: scheduleScroll()
                    onVisibleChanged: if (visible) scheduleScroll()
                    onMovementStarted: background.noteActivity()
                    onMovementEnded: followLatest = atYEnd

                    function scrollToLatest() {
                        followLatest = true
                        scheduleScroll()
                    }

                    function scheduleScroll() {
                        if (visible && followLatest && !moving && !scrollUpdate.running)
                            scrollUpdate.start()
                    }

                    Timer {
                        id: scrollUpdate
                        interval: 32
                        onTriggered: if (messageList.visible && messageList.followLatest && !messageList.moving)
                            messageList.positionViewAtEnd()
                    }

                    delegate: Item {
                        id: messageDelegate
                        required property var modelData
                        width: Math.max(0, messageList.width - transcriptScrollbar.width - Theme.spaceXs)
                        readonly property real bodyHeight: modelData.role === "user" ? userBubble.height
                            : modelData.role === "error" ? errorBubble.height
                            : assistantRow.implicitHeight
                        readonly property real contentHeight: bodyHeight
                            + (copyMessage.visible ? Theme.spaceXs + copyMessage.height : 0)
                        height: contentHeight + (memoryNotice.visible ? Theme.spaceSm + memoryNotice.height : 0)
                        property real promptReveal: 1
                        opacity: promptReveal
                        transform: Translate { y: Theme.spaceSm * (1 - messageDelegate.promptReveal) }

                        function animateNewPrompt() {
                            promptReveal = 1
                            if (modelData.role === "user" && AgentService.takePromptAnimation(modelData.id)) {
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

                        // User prompt bubble (right-aligned, familiar chat style)
                        Rectangle {
                            id: userBubble
                            visible: messageDelegate.modelData.role === "user"
                            anchors.right: parent.right
                            width: Math.min(parent.width * 0.80,
                                userContent.hasCode ? Math.max(Theme.controlHeight * 3,
                                    userTextMeasure.implicitWidth + Theme.cardPadding * 2)
                                    : userTextMeasure.implicitWidth + Theme.cardPadding * 2)
                            height: userContent.implicitHeight + Theme.spaceMd * 2
                            radius: Theme.largeRadius
                            color: root.composerFill
                            border.width: 0

                            Text {
                                id: userTextMeasure
                                visible: false
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize
                                text: messageDelegate.modelData.text
                                textFormat: Text.PlainText
                            }

                            MessageContent {
                                id: userContent
                                x: Theme.cardPadding
                                y: Theme.spaceMd
                                width: userBubble.width - Theme.cardPadding * 2
                                message: messageDelegate.modelData.role === "user" ? messageDelegate.modelData.text : ""
                            }
                        }

                        // Assistant response (clean left-aligned with avatar icon + tool metadata)
                        Row {
                            id: assistantRow
                            visible: messageDelegate.modelData.role === "assistant"
                            anchors.left: parent.left
                            anchors.right: parent.right
                            spacing: Theme.spaceMd

                            Rectangle {
                                width: 28
                                height: 28
                                radius: 14
                                color: root.subtleFill

                                Text {
                                    anchors.centerIn: parent
                                    text: "󱁷"
                                    font.family: Theme.iconFontFamily
                                    font.pixelSize: Theme.fontSize
                                    color: Theme.accent
                                }
                            }

                            Column {
                                id: assistantBody
                                width: Math.max(40, assistantRow.width - 28 - Theme.spaceMd)
                                spacing: Theme.spaceSm

                                Loader {
                                    width: parent.width
                                    sourceComponent: messageDelegate.modelData.streaming ? streamingAnswer : completedAnswer
                                }

                                Component {
                                    id: streamingAnswer
                                    Text {
                                        text: AgentService.streamText
                                        textFormat: Text.PlainText
                                        wrapMode: Text.Wrap
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize
                                        color: root.primaryText
                                        onHeightChanged: messageList.scheduleScroll()
                                    }
                                }

                                Component {
                                    id: completedAnswer
                                    MessageContent {
                                        message: messageDelegate.modelData.role === "assistant" ? messageDelegate.modelData.text : ""
                                    }
                                }

                                AgentOutcomeDetails {
                                    width: parent.width
                                    message: messageDelegate.modelData
                                    ink: root.secondaryText
                                }

                                Flow {
                                    width: parent.width
                                    spacing: Theme.spaceSm

                                    Text {
                                        readonly property var meta: messageDelegate.modelData.meta
                                        readonly property var decode: meta?.decode
                                        width: Math.min(implicitWidth, parent.width)
                                        height: Math.max(22, implicitHeight)
                                        wrapMode: Text.Wrap
                                        verticalAlignment: Text.AlignVCenter
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Math.max(10, Theme.fontSize - 3)
                                        color: root.mutedText
                                        text: messageDelegate.modelData.model + " · " + messageDelegate.modelData.level
                                            + (meta?.total_time_s !== undefined ? " · Total " + meta.total_time_s + " s" : "")
                                            + (decode ? " · Decode " + decode.tokens + " tokens · " + decode.time_s.toFixed(2) + " s"
                                                + (Number.isFinite(decode.tokens_per_s) ? " · " + decode.tokens_per_s.toFixed(1) + " tok/s" : "") : "")
                                    }

                                    Repeater {
                                        model: messageDelegate.modelData.toolCalls || []
                                        delegate: Rectangle {
                                            required property var modelData
                                            height: 22
                                            width: toolTag.implicitWidth + Theme.spaceMd
                                            radius: Theme.radius
                                            color: root.subtleFill

                                            Text {
                                                id: toolTag
                                                anchors.centerIn: parent
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Math.max(10, Theme.fontSize - 3)
                                                color: modelData.error ? Theme.danger : root.secondaryText
                                                text: modelData.tool + (modelData.error ? " !" : "")
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Error banner
                        Rectangle {
                            id: errorBubble
                            visible: messageDelegate.modelData.role === "error"
                            anchors.left: parent.left
                            anchors.right: parent.right
                            height: errCol.implicitHeight + Theme.spaceMd * 2
                            radius: Theme.radius
                            color: root.errorFill

                            Column {
                                id: errCol
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: Theme.cardPadding
                                anchors.rightMargin: Theme.cardPadding
                                spacing: Theme.spaceXs

                                Text {
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Math.max(10, Theme.fontSize - 2)
                                    font.weight: Font.DemiBold
                                    color: Theme.danger
                                    text: {
                                        if (messageDelegate.modelData.role !== "error") return ""
                                        const code = messageDelegate.modelData.errorCode
                                        const label = messageDelegate.modelData.outcomeLabel || "Error"
                                        return code ? label + " [" + code + "]" : label
                                    }
                                }

                                TextEdit {
                                    width: parent.width
                                    wrapMode: TextEdit.WordWrap
                                    textFormat: TextEdit.PlainText
                                    readOnly: true
                                    selectByMouse: true
                                    activeFocusOnTab: true
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSize - 1
                                    color: root.primaryText
                                    selectionColor: Theme.accent
                                    selectedTextColor: Theme.onAccentColor
                                    text: messageDelegate.modelData.text
                                }

                                AgentOutcomeDetails {
                                    width: parent.width
                                    message: messageDelegate.modelData
                                    ink: root.primaryText
                                }
                            }
                        }

                        CopyAction {
                            id: copyMessage
                            visible: payload.length > 0
                            x: messageDelegate.modelData.role === "user" ? messageDelegate.width - width
                                : messageDelegate.modelData.role === "assistant" ? assistantBody.x : 0
                            y: messageDelegate.bodyHeight + Theme.spaceXs
                            payload: messageDelegate.modelData.text
                            description: "Copy message"
                        }

                        Text {
                            id: memoryNotice
                            objectName: "agent-memory-notice"
                            visible: messageList.showMemoryNotice && messageDelegate.modelData.role !== "user"
                            y: messageDelegate.contentHeight + Theme.spaceSm
                            width: parent.width
                            wrapMode: Text.Wrap
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 2
                            color: root.secondaryText
                            text: "I have no brain to remember this for next time."
                        }
                    }
                }

                TranscriptView {
                    id: chatTranscriptView
                    objectName: "chat-transcript"
                    anchors.topMargin: drawerToggle.visible ? drawerToggle.height + Theme.spaceSm : 0
                    model: AgentService.chatMessages
                    visible: root.chatMode && count > 0
                }

                TranscriptView {
                    id: agentTranscriptView
                    objectName: "agent-transcript"
                    showMemoryNotice: true
                    model: AgentService.agentMessages
                    visible: !root.chatMode && count > 0
                }

                // Live streaming progress line while Agent is running
                Row {
                    id: statusLine
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: visible ? 26 : 0
                    visible: AgentService.phase === "running"
                    spacing: Theme.spaceSm

                    Rectangle {
                        width: 7
                        height: 7
                        radius: 4
                        color: Theme.accent
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    Text {
                        width: Math.max(40, statusLine.width - 7 - Theme.spaceSm)
                        elide: Text.ElideRight
                        font.family: Theme.fontFamily
                        font.pixelSize: Math.max(11, Theme.fontSize - 2)
                        color: root.secondaryText
                        anchors.verticalCenter: parent.verticalCenter
                        text: AgentService.statusMessage || "Thinking…"
                    }
                }
            }
        }

        // 3. Unified bottom Composer (Claude / Gemini / ChatGPT style: input top, model/level + send bottom)
        Rectangle {
            id: composerBox
            width: parent.width
            height: composerCol.implicitHeight + Theme.spaceMd * 2
            radius: Theme.largeRadius
            border.width: 0
            color: root.composerFill

            Column {
                id: composerCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Theme.spaceMd
                spacing: Theme.spaceMd

                // Input row
                Item {
                    width: parent.width
                    height: Theme.controlHeight

                    ChatAction {
                        id: addPathButton
                        width: height
                        anchors.left: parent.left
                        visible: !root.chatMode
                        enabled: promptInput.enabled && !UiState.nativeDialogOpen
                        Accessible.name: "Add file or folder path"
                        onClicked: pathMenu.open()

                        Text {
                            anchors.centerIn: parent
                            text: "󰐕"
                            font.family: Theme.iconFontFamily
                            font.pixelSize: Theme.fontSize
                            color: addPathButton.foreground
                        }

                        Settings.SettingsTooltip {
                            target: addPathButton
                            active: addPathButton.hovered && !pathMenu.visible
                            text: addPathButton.Accessible.name
                        }
                    }

                    Controls.Popup {
                        id: pathMenu
                        parent: addPathButton
                        y: -height - Theme.spaceXs
                        width: Theme.controlHeight * 5
                        padding: Theme.spaceXs
                        focus: true
                        onOpened: selectFiles.forceActiveFocus()
                        onClosed: if (!UiState.nativeDialogOpen && !UiState.agentCloseRequested) root.focusInput()
                        background: Rectangle {
                            radius: Theme.radius
                            color: Theme.surface
                            border.color: Theme.hoverMuted
                            border.width: 1
                        }

                        contentItem: Column {
                            spacing: Theme.spaceXs

                            ChatAction {
                                id: selectFiles
                                width: parent.width
                                text: "Choose files…"
                                KeyNavigation.down: selectFolder
                                onClicked: {
                                    root.openPathDialog(fileDialog)
                                    pathMenu.close()
                                }
                            }

                            ChatAction {
                                id: selectFolder
                                width: parent.width
                                text: "Choose folder…"
                                onClicked: {
                                    root.openPathDialog(folderDialog)
                                    pathMenu.close()
                                }
                            }
                        }
                    }

                    Text {
                        anchors.left: root.chatMode ? parent.left : addPathButton.right
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Theme.spaceSm
                        visible: promptInput.text.length === 0
                        elide: Text.ElideRight
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize
                        color: root.mutedText
                        text: AgentService.models.length > 0 && !AgentService.selectedModelInstalled
                            ? "Download " + AgentService.selectedModel + " to send messages…"
                            : "Message Tensey…"
                    }

                    TextInput {
                        id: promptInput
                        onTextEdited: background.noteActivity()
                        onCursorPositionChanged: background.noteActivity()
                        objectName: "agent-prompt"
                        anchors.left: root.chatMode ? parent.left : addPathButton.right
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Theme.spaceSm
                        anchors.rightMargin: Theme.spaceXs
                        enabled: root.panelActive && !UiState.nativeDialogOpen
                        activeFocusOnTab: true
                        inputMethodHints: Qt.ImhNoAutoUppercase
                        onVisibleChanged: if (visible) root.applyPromptFocus()
                        onEnabledChanged: if (enabled) root.applyPromptFocus()
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize
                        color: root.primaryText
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.onAccentColor
                        Keys.onReturnPressed: event => {
                            event.accepted = !inputMethodComposing
                            if (event.accepted) root._submitPrompt()
                        }
                        Keys.onEnterPressed: event => {
                            event.accepted = !inputMethodComposing
                            if (event.accepted) root._submitPrompt()
                        }
                    }
                }

                // Bottom composer toolbar: Model + Level selectors on left, Send/Stop on right
                Item {
                    width: parent.width
                    height: Theme.controlHeight

                    Row {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.spaceMd

                        Item {
                            id: modelSlot
                            width: Theme.controlHeight * 4 + Theme.spaceSm
                            height: Theme.controlHeight
                            visible: AgentService.models.length > 0

                            Settings.SettingsChoiceRow {
                                id: modelChoice
                                hoverScaleOnly: true
                                objectName: "agent-model-choice"
                                anchors.fill: parent
                                popupParent: modelSlot
                                radius: Theme.radius
                                enabled: AgentService.canSwitchMode && !UiState.nativeDialogOpen
                                showTriggerSubtitle: false
                                compactTrigger: true
                                showFocusUnderline: false
                                optionTitleWidth: Theme.controlHeight * 2.25
                                triggerIconColor: Theme.accent
                                triggerArrowText: ""
                                triggerArrowFontFamily: Theme.iconFontFamily
                                triggerArrowPixelSize: Theme.fontSize + Theme.spaceXs
                                opensAbove: true
                                popupFadeOnly: true
                                popupWidth: Math.min(root.width, Theme.comfortableControlHeight * 9)
                                idleColor: root.subtleFill
                                hoverColor: Theme.hoverMuted
                                foregroundColor: root.primaryText
                                popupBackgroundColor: Theme.surface
                                popupBorderWidth: 1
                                options: root.modelOptions
                                value: AgentService.selectedModel
                                Accessible.name: "Model: " + currentLabel
                                onChosen: value => AgentService.selectModel(value)
                            }
                        }

                        Item {
                            id: levelSlot
                            width: Theme.controlHeight * 3.6 + Theme.spaceSm
                            height: Theme.controlHeight
                            visible: AgentService.models.length > 0

                            ChatAction {
                                id: levelChoice
                                objectName: "agent-level-choice"
                                anchors.fill: parent
                                pressedColor: idleColor
                                focusColor: idleColor
                                enabled: AgentService.canSwitchMode && AgentService.levels.length > 0 && !UiState.nativeDialogOpen
                                Accessible.name: "Level: " + AgentService.selectedLevel
                                onClicked: levelPopup.visible ? levelPopup.close() : levelPopup.open()

                                Row {
                                    anchors.centerIn: parent
                                    spacing: Theme.spaceSm

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        font.family: Theme.iconFontFamily
                                        font.pixelSize: Theme.fontSize
                                        color: Theme.accent
                                        text: "󰓅"
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize - 1
                                        color: levelChoice.foreground
                                        text: AgentService.selectedLevel
                                    }
                                }
                            }

                            Controls.Popup {
                                id: levelPopup
                                parent: levelSlot
                                y: -height - Theme.spaceSm
                                width: Math.min(root.width, Theme.comfortableControlHeight * 7)
                                padding: Theme.spaceMd
                                margins: Theme.spaceMd
                                focus: true
                                closePolicy: Controls.Popup.CloseOnEscape | Controls.Popup.CloseOnPressOutsideParent
                                onOpened: levelSlider.forceActiveFocus()
                                onClosed: if (root.panelActive && levelChoice.enabled) levelChoice.forceActiveFocus()

                                enter: Transition {
                                    NumberAnimation { property: "opacity"; from: 0; to: 1; duration: HAnimation.fast; easing.type: Easing.OutCubic }
                                }
                                exit: Transition {
                                    NumberAnimation { property: "opacity"; to: 0; duration: HAnimation.fast; easing.type: Easing.OutCubic }
                                }

                                background: Rectangle {
                                    radius: Theme.largeRadius
                                    color: Theme.surface
                                    border.color: Theme.hoverMuted
                                    border.width: 1
                                }

                                contentItem: Column {
                                    spacing: Theme.spaceXs

                                    Text {
                                        width: parent.width
                                        height: Theme.fontSize + Theme.spaceXs
                                        verticalAlignment: Text.AlignVCenter
                                        horizontalAlignment: Text.AlignHCenter
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize
                                        color: root.primaryText
                                        text: AgentService.selectedLevel
                                    }

                                    Text {
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        wrapMode: Text.WordWrap
                                        height: Theme.controlHeight
                                        verticalAlignment: Text.AlignVCenter
                                        maximumLineCount: 2
                                        elide: Text.ElideRight
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize - 2
                                        color: root.secondaryText
                                        text: root.levelOptions.find(option => option.value === AgentService.selectedLevel)?.subtitle || ""
                                    }

                                    Settings.SettingsSlider {
                                        id: levelSlider
                                        objectName: "agent-level-slider"
                                        animateStepsWhilePressed: true
                                        trackHeight: 24
                                        width: parent.width
                                        from: 0
                                        to: Math.max(0, AgentService.levels.length - 1)
                                        value: Math.max(0, AgentService.levels.indexOf(AgentService.selectedLevel))
                                        Accessible.name: "Reasoning level: " + AgentService.selectedLevel
                                        onMoved: {
                                            const level = AgentService.levels[Math.round(value)]
                                            if (level) AgentService.selectLevel(level)
                                        }
                                    }

                                    Item {
                                        width: parent.width
                                        height: Theme.fontSize + Theme.spaceXs

                                        Repeater {
                                            model: AgentService.levels
                                            delegate: Text {
                                                required property string modelData
                                                required property int index
                                                readonly property real travel: levelSlider.availableWidth - levelSlider.handle.width
                                                x: levelSlider.leftPadding + levelSlider.handle.width / 2
                                                    + travel * index / Math.max(1, AgentService.levels.length - 1) - width / 2
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontSize - 2
                                                color: modelData === AgentService.selectedLevel ? Theme.accent : root.secondaryText
                                                text: modelData
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Download button if selected model is not installed
                        Motion.MorphButton {
                            hoverScaleOnly: true
                            visible: AgentService.ready && AgentService.models.length > 0
                                && !AgentService.selectedModelInstalled && !AgentService.busy
                            Accessible.name: "Download " + AgentService.selectedModel
                            height: Theme.controlHeight
                            width: dlLabel.implicitWidth + Theme.spaceLg * 1.5
                            radius: Theme.radius
                            border.width: 0
                            idleColor: Theme.accent
                            hoverColor: Theme.accent
                            pressedColor: Theme.accent
                            hoverScaleDelta: 0.05
                            hoverXScaleDelta: 0
                            onClicked: AgentService.runSetup([AgentService.selectedModel])

                            Text {
                                id: dlLabel
                                anchors.centerIn: parent
                                text: "Download"
                                font.family: Theme.fontFamily
                                font.pixelSize: Math.max(11, Theme.fontSize - 2)
                                font.weight: Font.DemiBold
                                color: Theme.onAccentColor
                            }
                        }
                    }

                    // Send / Stop icon button (right-aligned)
                    Motion.MorphButton {
                        hoverScaleOnly: true
                        id: actionBtn
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        height: Theme.controlHeight
                        width: Theme.controlHeight
                        radius: Theme.radius
                        border.width: 0
                        readonly property bool isRunning: AgentService.phase === "running"
                        readonly property bool canSend: AgentService.phase === "ready"
                            && AgentService.canSwitchMode && AgentService.selectedModelInstalled
                            && promptInput.enabled && !promptInput.inputMethodComposing
                            && promptInput.text.trim().length > 0
                        enabled: isRunning || canSend
                        idleColor: isRunning ? Theme.dangerFill : Theme.accent
                        hoverColor: idleColor
                        pressedColor: idleColor
                        disabledColor: root.subtleFill
                        disabledOpacity: 1.0
                        hoverScaleDelta: 0.05
                        hoverXScaleDelta: 0
                        onClicked: {
                            if (isRunning) AgentService.cancel()
                            else root._submitPrompt()
                        }

                        Text {
                            anchors.fill: parent
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            objectName: "agent-send-icon"
                            text: actionBtn.isRunning ? "■" : "▲"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize + 4
                            font.weight: Font.Bold
                            color: actionBtn.enabled ? Theme.onAccentColor : root.mutedText
                        }
                    }
                }
            }
        }
    }
}
