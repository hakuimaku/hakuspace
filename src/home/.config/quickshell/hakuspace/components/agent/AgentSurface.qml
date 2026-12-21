pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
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
    readonly property color primaryText: Theme.overlayInk
    readonly property color secondaryText: Qt.alpha(Theme.overlayInk, 0.72)
    readonly property color mutedText: Qt.alpha(Theme.overlayInk, 0.48)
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

    onPanelActiveChanged: if (panelActive) focusInput()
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
        color: root.secondaryText
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSize - 1
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
    }

    component IconAction: ChatAction {
        id: button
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
        greetingWidth: Math.max(welcomeTitle.implicitWidth, welcomeDetail.implicitWidth)
        greetingOffset: 0
        visible: !root.drawer
        readonly property bool canRest: root.panelActive && active && !AgentService.busy && AgentService.messages.count > 0
        scene: AgentService.asking ? (AgentService.content ? "responding" : "thinking")
            : AgentService.error ? "confused" : !AgentService.messages.count ? "welcome"
            : canRest && !restDelay.running ? "resting" : "listening"
        idle: root.panelActive && !AgentService.busy
        function noteActivity() {
            if (canRest) restDelay.restart()
            else restDelay.stop()
        }
        onCanRestChanged: noteActivity()
        Timer { id: restDelay; interval: 60000 }
    }

    Row {
        id: header
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.panelPadding }
        spacing: Theme.spaceXs
        ChatAction {
            width: Math.max(0, header.width - 5 * (height + header.spacing))
            text: "Tensey  ·  " + (AgentService.runtime.state || "Status")
            enabled: !AgentService.unavailable && !AgentService.asking
            selected: root.drawer === "runtime"
            onClicked: root.openDrawer("runtime")
        }
        IconAction {
            glyph: "󰐕"
            label: "New conversation"
            enabled: !AgentService.unavailable && !AgentService.busy
            onClicked: { AgentService.newConversation(); root.openDrawer("") }
        }
        IconAction {
            glyph: "󰋚"
            label: "Conversations"
            enabled: !AgentService.unavailable && !AgentService.busy
            selected: root.drawer === "conversation"
            onClicked: root.openDrawer("conversation")
        }
        IconAction {
            glyph: "󰠮"
            label: "Shared memory"
            enabled: !AgentService.unavailable && !AgentService.busy
            selected: root.drawer === "memory"
            onClicked: root.openDrawer("memory")
        }
        IconAction { glyph: "󰒓"; label: "Agent settings"; onClicked: root.requestSettings() }
        IconAction { glyph: "󰅖"; label: "Close"; onClicked: root.requestClose() }
    }

    Item {
        id: body
        anchors {
            top: header.bottom; bottom: footer.top; left: parent.left; right: parent.right
            margins: Theme.panelPadding
        }
        Column {
            anchors.centerIn: parent
            width: parent.width
            visible: AgentService.unavailable
            spacing: Theme.spaceSm
            Caption {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: AgentService.setupHint
            }
            ChatAction {
                objectName: "agentSetup"
                anchors.horizontalCenter: parent.horizontalCenter
                width: Theme.controlHeight * 5
                text: "Agent settings"
                onClicked: root.requestSettings()
            }
        }
        Column {
            anchors.centerIn: parent
            visible: !AgentService.unavailable && !root.drawer && !AgentService.messages.count && !AgentService.asking
            spacing: Theme.spaceXs
            Caption {
                id: welcomeTitle
                anchors.horizontalCenter: parent.horizontalCenter
                text: "How can I help?"
                font.pixelSize: Theme.fontSize + 5
                font.weight: Font.DemiBold
                color: root.primaryText
            }
            Caption {
                id: welcomeDetail
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Tensey Agent  ·  Local inference"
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

        Column {
            visible: !AgentService.unavailable && root.drawer === "runtime"
            width: parent.width
            spacing: Theme.spaceMd
            Caption {
                width: parent.width
                font.pixelSize: Theme.fontSize
                text: {
                    const info = AgentService.runtime
                    return [info.state || "Runtime", info.model_path, info.server_bin,
                        info.pid ? "PID " + info.pid + "  ·  " + info.host + ":" + info.port : "",
                        info.available_ram_mb !== undefined ? info.available_ram_mb + " MiB available  ·  " + info.cpu_temperature_c + " °C" : ""].filter(Boolean).join("\n")
                }
            }
            Flow {
                width: parent.width
                spacing: Theme.spaceSm
                Repeater {
                    model: ["Status", "Doctor", "Start", "Stop", "Restart"]
                    delegate: ChatAction {
                        required property string modelData
                        text: modelData
                        enabled: !AgentService.busy
                        width: Theme.controlHeight * 2.6
                        onClicked: AgentService.manage(modelData.toLowerCase())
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
        visible: !AgentService.unavailable
        anchors { bottom: parent.bottom; left: parent.left; right: parent.right; margins: Theme.panelPadding }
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
                enabled: AgentService.asking ? !AgentService.cancelling : !AgentService.busy && !!promptInput.text.trim()
                onClicked: AgentService.asking ? AgentService.cancel() : root.submit()
            }
        }
    }
}
