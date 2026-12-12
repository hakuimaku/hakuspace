pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Dialogs
import QtQuick.Shapes
import "../../services"
import "ChatText.js" as ChatText
import "../motion" as Motion
import "../settings" as Settings

Item {
    id: root
    signal requestClose()

    readonly property color primaryText: Theme.overlayInk
    readonly property color secondaryText: Qt.alpha(Theme.overlayInk, 0.72)
    readonly property color mutedText: Qt.alpha(Theme.overlayInk, 0.48)
    readonly property color subtleFill: Qt.tint(Theme.surface, Qt.alpha(Theme.overlayInk, 0.06))
    readonly property color composerFill: Qt.tint(Theme.surface, Qt.alpha(Theme.overlayInk, 0.08))
    readonly property color errorFill: Qt.tint(Theme.surface, Qt.alpha(Theme.danger, 0.16))

    readonly property bool chatMode: AgentService.mode === "chat"
    property bool conversationDrawerOpen: false
    readonly property var quickPrompts: chatMode ? [
        "Explain how Wayland works",
        "Help me brainstorm a project",
        "Give me an example of how to use rsync"
    ] : [
        "Check CPU temp and available RAM",
        "Is rm -rf ./build safe?",
        "What is rsync?"
    ]

    function focusInput() {
        if (promptInput.visible && promptInput.enabled && !UiState.nativeDialogOpen) {
            promptInput.forceActiveFocus()
        }
    }

    function _submitPrompt() {
        var txt = promptInput.text.trim()
        if (!txt) return
        if (AgentService.sendPrompt(txt)) {
            promptInput.text = ""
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

    readonly property int modelIndex: Math.max(0, AgentService.models.findIndex(m => m.id === AgentService.selectedModel))
    readonly property int levelIndex: Math.max(0, AgentService.levels.indexOf(AgentService.selectedLevel))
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

                Settings.SettingsChoiceRow {
                    id: modeChoice
                    objectName: "agent-mode-choice"
                    width: Math.min(headerIdentity.width, Math.ceil(modeTitleMetrics.advanceWidth) + Theme.controlHeight * 3)
                    height: Theme.controlHeight
                    anchors.verticalCenter: parent.verticalCenter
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
                    triggerArrowColor: activeFocus && !hovered ? Theme.accent : root.secondaryText
                    triggerArrowPixelSize: Theme.fontSize + Theme.spaceXs
                    popupBackgroundColor: root.composerFill
                    enabled: AgentService.canSwitchMode && !UiState.nativeDialogOpen
                    value: AgentService.mode
                    options: [
                        { value: "chat", label: "Tensey - Chatbot", icon: "󱁷" },
                        { value: "agent", label: "Tensey - Agent", icon: "󰙃" }
                    ]
                    onChosen: value => AgentService.selectMode(value)
                }

                TextMetrics {
                    id: modeTitleMetrics
                    font.family: Theme.fontFamily
                    font.pixelSize: modeChoice.triggerTitlePixelSize
                    text: "Tensey - Chatbot"
                }

                // Clickable hardware/health status pill (triggers verify)
                Motion.MorphButton {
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
                    visible: root.chatMode && !AgentService.chatHistoryAvailable
                        && AgentService.messages.length > 0 && !AgentService.busy
                    height: Theme.controlHeight
                    width: newChatLabel.implicitWidth + Theme.spaceLg * 1.5
                    radius: Theme.radius
                    border.width: 0
                    idleColor: root.subtleFill
                    hoverColor: root.subtleFill
                    pressedColor: root.subtleFill
                    hoverScaleDelta: 0.05
                    hoverXScaleDelta: 0
                    onClicked: AgentService.clearMessages()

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
                    enabled: AgentService.canSwitchMode && AgentService.agentMessages.length > 0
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

                Motion.MorphButton {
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
                anchors.fill: parent
                radius: Theme.largeRadius
                color: root.subtleFill
                border.width: 0
                visible: AgentService.phase === "missing_cli"
                    || AgentService.phase === "installing_cli"
                    || AgentService.phase === "needs_setup"
                    || AgentService.phase === "setting_up"
                    || (AgentService.phase === "checking" && !AgentService.doctorData)
                    || (AgentService.phase === "error" && !AgentService.ready)

                Column {
                    anchors.centerIn: parent
                    width: Math.min(parent.width - Theme.panelPadding * 2, 540)
                    spacing: Theme.spaceMd

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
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
                        wrapMode: Text.WordWrap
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
                                wrapMode: Text.WordWrap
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

                    // Live streaming log console for clone / setup / error diagnostics.
                    Rectangle {
                        id: setupLogBox
                        width: parent.width
                        height: Math.min(176, Math.max(76, setupLogList.contentHeight + Theme.spaceSm * 2))
                        radius: Theme.radius
                        color: root.composerFill
                        border.width: 1
                        border.color: Theme.hoverMuted
                        clip: true
                        visible: AgentService.setupLogs.length > 0

                        ListView {
                            id: setupLogList
                            anchors.fill: parent
                            anchors.margins: Theme.spaceSm
                            clip: true
                            spacing: 2
                            model: AgentService.setupLogs
                            onCountChanged: Qt.callLater(function() {
                                if (setupLogList) setupLogList.positionViewAtEnd()
                            })
                            delegate: Text {
                                required property string modelData
                                width: setupLogList.width
                                wrapMode: Text.WrapAnywhere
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

                    Row {
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: Theme.spaceMd

                        Motion.MorphButton {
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
            }

            ChatAction {
                id: drawerToggle
                objectName: "agent-conversation-drawer-toggle"
                z: 3
                visible: root.chatMode && AgentService.chatHistoryAvailable && AgentService.ready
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
                        enabled: AgentService.canSwitchMode && (!AgentService.conversationId || AgentService.messages.length > 0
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
                                onClicked: if (!selected) AgentService.openConversation(historyRow.chatId)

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
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: (conversationSidebar.width + Theme.spaceMd) * conversationSidebar.reveal
                visible: AgentService.ready

                // Empty state with greeting + clickable prompt suggestions
                Column {
                    z: 1
                    anchors.centerIn: parent
                    width: Math.min(parent.width, 540)
                    spacing: Theme.spaceLg
                    visible: AgentService.messages.length === 0

                    Column {
                        width: parent.width
                        spacing: Theme.spaceXs

                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: "How can I help?"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize + 5
                            font.weight: Font.DemiBold
                            color: root.primaryText
                        }

                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.WordWrap
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 1
                            color: root.mutedText
                            text: AgentService.selectedModelInstalled
                                ? (root.chatMode ? "Local chatbot" : "Local read-only Linux advisor")
                                    + " · " + AgentService.selectedModel + " / " + AgentService.selectedLevel
                                : "Model " + AgentService.selectedModel + " is not downloaded yet. Click Download below or pick another model."
                        }
                    }

                    Flow {
                        width: parent.width
                        spacing: Theme.spaceSm
                        visible: AgentService.selectedModelInstalled

                        Repeater {
                            model: root.quickPrompts
                            delegate: Motion.MorphButton {
                                required property string modelData
                                height: Theme.controlHeight
                                width: Math.min(parent.width, chipText.implicitWidth + Theme.spaceLg * 1.5)
                                radius: Theme.radius
                                border.width: 0
                                enabled: !AgentService.busy
                                idleColor: root.subtleFill
                                hoverColor: root.subtleFill
                                pressedColor: root.subtleFill
                                hoverScaleDelta: 0.05
                                hoverXScaleDelta: 0
                                onClicked: AgentService.sendPrompt(modelData)

                                Text {
                                    id: chipText
                                    anchors.centerIn: parent
                                    text: modelData
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Math.max(11, Theme.fontSize - 2)
                                    color: root.secondaryText
                                }
                            }
                        }
                    }
                }

                // Conversation ListView (User bubbles right-aligned, Assistant clean left-aligned)
                component TranscriptView: ListView {
                    id: messageList
                    property bool showMemoryNotice: false
                    anchors.fill: parent
                    anchors.bottomMargin: statusLine.visible ? (statusLine.height + Theme.spaceSm) : 0
                    clip: true
                    spacing: Theme.spaceLg
                    Controls.ScrollBar.vertical: Motion.HScrollBar { id: transcriptScrollbar }
                    property bool scrollPending: true
                    function scrollToLatest() {
                        if (!visible || !scrollPending) return
                        scrollPending = false
                        positionViewAtEnd()
                    }

                    onModelChanged: scheduleScroll()
                    onVisibleChanged: if (visible) Qt.callLater(scrollToLatest)

                    function scheduleScroll() {
                        scrollPending = true
                        if (visible) Qt.callLater(scrollToLatest)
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

                        Component.onCompleted: {
                            if (modelData.role === "user" && AgentService.takePromptAnimation(modelData.id)) {
                                promptReveal = 0
                                promptEntrance.start()
                            }
                        }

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
                                        return code ? "Error [" + code + "]" : "Error"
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
                    objectName: "chat-transcript"
                    anchors.topMargin: drawerToggle.visible ? drawerToggle.height + Theme.spaceSm : 0
                    model: AgentService.chatMessages
                    visible: root.chatMode && count > 0
                }

                TranscriptView {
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
            height: visible ? (composerCol.implicitHeight + Theme.spaceMd * 2) : 0
            visible: AgentService.ready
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
                        text: AgentService.selectedModelInstalled
                            ? "Message Tensey…"
                            : "Download " + AgentService.selectedModel + " to start chatting…"
                    }

                    TextInput {
                        id: promptInput
                        anchors.left: root.chatMode ? parent.left : addPathButton.right
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: Theme.spaceSm
                        anchors.rightMargin: Theme.spaceXs
                        enabled: AgentService.phase === "ready" && AgentService.selectedModelInstalled
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize
                        color: root.primaryText
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.onAccentColor
                        Keys.onReturnPressed: root._submitPrompt()
                        Keys.onEnterPressed: root._submitPrompt()
                    }
                }

                // Bottom composer toolbar: Model + Level selectors on left, Send/Stop on right
                Item {
                    width: parent.width
                    height: Theme.controlHeight

                    Row {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.spaceSm

                        // Model selector
                        Rectangle {
                            id: modelStrip
                            visible: AgentService.models.length > 0
                            width: Math.max(Theme.controlHeight * 4.5, modelRow.implicitWidth)
                            height: Theme.controlHeight
                            radius: Theme.radius
                            color: root.subtleFill

                            Motion.SelectionPill {
                                slotCount: AgentService.models.length
                                targetIndex: root.modelIndex
                                slotSpacing: Theme.spaceXs
                                duration: HAnimation.spatial
                            }

                            Row {
                                id: modelRow
                                anchors.fill: parent
                                spacing: Theme.spaceXs

                                Repeater {
                                    model: AgentService.models
                                    delegate: Item {
                                        required property var modelData
                                        required property int index
                                        readonly property bool isSelected: AgentService.selectedModel === modelData.id
                                        width: Math.max(0, (modelStrip.width - Theme.spaceXs * Math.max(0, AgentService.models.length - 1)) / Math.max(1, AgentService.models.length))
                                        height: modelStrip.height
                                        scale: !AgentService.busy && modelHover.hovered ? 1.05 : 1.0
                                        Behavior on scale {
                                            NumberAnimation {
                                                duration: HAnimation.buttonHoverDuration
                                                easing.type: Easing.BezierSpline
                                                easing.bezierCurve: HAnimation.buttonHoverCurve
                                            }
                                        }

                                        Text {
                                            anchors.centerIn: parent
                                            text: modelData.installed ? modelData.id : (modelData.id + " ↓")
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Math.max(11, Theme.fontSize - 2)
                                            font.weight: isSelected ? Font.DemiBold : Font.Normal
                                            color: isSelected ? Theme.onAccentColor
                                                : (modelData.installed ? root.secondaryText : root.mutedText)
                                        }

                                        HoverHandler { id: modelHover; enabled: !AgentService.busy }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            enabled: !AgentService.busy
                                            onClicked: AgentService.selectModel(modelData.id)
                                        }
                                    }
                                }
                            }
                        }

                        // Reasoning level selector
                        Rectangle {
                            id: levelStrip
                            visible: AgentService.levels.length > 0
                            width: Math.max(Theme.controlHeight * 5.4, levelRow.implicitWidth)
                            height: Theme.controlHeight
                            radius: Theme.radius
                            color: root.subtleFill

                            Motion.SelectionPill {
                                slotCount: AgentService.levels.length
                                targetIndex: root.levelIndex
                                slotSpacing: Theme.spaceXs
                                duration: HAnimation.spatial
                            }

                            Row {
                                id: levelRow
                                anchors.fill: parent
                                spacing: Theme.spaceXs

                                Repeater {
                                    model: AgentService.levels
                                    delegate: Item {
                                        required property var modelData
                                        required property int index
                                        readonly property bool isSelected: AgentService.selectedLevel === modelData
                                        width: Math.max(0, (levelStrip.width - Theme.spaceXs * Math.max(0, AgentService.levels.length - 1)) / Math.max(1, AgentService.levels.length))
                                        height: levelStrip.height
                                        scale: !AgentService.busy && levelHover.hovered ? 1.05 : 1.0
                                        Behavior on scale {
                                            NumberAnimation {
                                                duration: HAnimation.buttonHoverDuration
                                                easing.type: Easing.BezierSpline
                                                easing.bezierCurve: HAnimation.buttonHoverCurve
                                            }
                                        }

                                        Text {
                                            anchors.centerIn: parent
                                            text: modelData
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Math.max(11, Theme.fontSize - 2)
                                            font.weight: isSelected ? Font.DemiBold : Font.Normal
                                            color: isSelected ? Theme.onAccentColor : root.secondaryText
                                        }

                                        HoverHandler { id: levelHover; enabled: !AgentService.busy }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            enabled: !AgentService.busy
                                            onClicked: AgentService.selectLevel(modelData)
                                        }
                                    }
                                }
                            }
                        }

                        // Download button if selected model is not installed
                        Motion.MorphButton {
                            visible: !AgentService.selectedModelInstalled && !AgentService.busy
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
                                text: "Download " + AgentService.selectedModel
                                font.family: Theme.fontFamily
                                font.pixelSize: Math.max(11, Theme.fontSize - 2)
                                font.weight: Font.DemiBold
                                color: Theme.onAccentColor
                            }
                        }
                    }

                    // Send / Stop icon button (right-aligned)
                    Motion.MorphButton {
                        id: actionBtn
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        height: Theme.controlHeight
                        width: Theme.controlHeight
                        radius: Theme.radius
                        border.width: 0
                        readonly property bool isRunning: AgentService.phase === "running"
                        readonly property bool canSend: AgentService.phase === "ready"
                            && AgentService.selectedModelInstalled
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
                            anchors.centerIn: parent
                            text: actionBtn.isRunning ? "■" : "↑"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize + 2
                            font.weight: Font.Bold
                            color: actionBtn.enabled ? Theme.onAccentColor : root.mutedText
                        }
                    }
                }
            }
        }
    }
}
