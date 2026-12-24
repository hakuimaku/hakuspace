import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import "services"
import "components" as Shell
import "components/agent" as Agent
import "components/settings" as Settings

ShellRoot {
    id: root
    TestEvent { id: events }
    function find(item: var, name: string): var {
        if (item.objectName === name) return item
        for (const child of item.children) {
            const match = find(child, name)
            if (match) return match
        }
        return null
    }

    function collect(item: var, name: string): var {
        const items = []
        if (item.visible && item.objectName === name) items.push(item)
        for (const child of item.children) items.push(...collect(child, name))
        return items
    }

    Shell.AgentPanel { id: panel; modelData: Quickshell.screens[0] }

    Loader {
        id: settingsProbe
        active: false
        sourceComponent: Shell.SettingsPanel { modelData: Quickshell.screens[0] }
    }

    FloatingWindow {
        visible: true
        implicitWidth: 1280
        implicitHeight: 790
        TextEdit { id: pasteTarget; visible: false; textFormat: TextEdit.PlainText }
        Agent.AgentSurface { id: surface; width: 510; height: 760; panelActive: true }
        Settings.AgentSettingsPage { id: page; x: 530; width: 725; height: 760 }
    }

    IpcHandler {
        target: "agentTest"
        function openSettingsInputProbe() {
            settingsProbe.active = true
            UiState.openSettings(panel.modelData.name, "Agent")
        }
        function finishSettingsInput(value: string, outside: bool): bool {
            const settings = settingsProbe.item
            if (!settings || settings.revealProgress < 1) return false
            const field = root.find(settings.contentItem, "runtime.ctx_size")
            if (!field?.visible || !field.enabled) return false
            field.focusInput(true)
            field.text = value
            if (outside) {
                let body = field.parent
                while (body && !body.popupHost) body = body.parent
                if (!body) return false
                events.mouseClick(body, body.width - Theme.spaceLg, Theme.spaceLg, Qt.LeftButton, Qt.NoModifier, 1)
            } else {
                events.keyClick(Qt.Key_Return, Qt.NoModifier, 1)
            }
            return true
        }
        function settingsInputState(): string {
            const field = root.find(settingsProbe.item.contentItem, "runtime.ctx_size")
            return JSON.stringify({
                focused: field?.inputFocused,
                value: AgentSettingsStore.read("runtime", "ctx_size")
            })
        }
        function edit(payload: string): string {
            const changes = JSON.parse(payload)
            for (const section in changes) {
                for (const key in changes[section]) {
                    const path = section + "." + key
                    const control = root.find(page, path)
                    if (!control || !control.enabled || !control.visible || control.width <= 0 || control.height <= 0) return "Missing control " + path
                    const value = changes[section][key]
                    if (control.inputItem) {
                        control.text = String(value)
                        control.accepted()
                    } else if (control.chosen) control.chosen(value)
                    else if (control.toggled) control.toggled(value)
                    else {
                        control.forceActiveFocus()
                        control.remove(0, control.length)
                        control.insert(0, String(value))
                    }
                    if (String(AgentSettingsStore.read(section, key)) !== String(value)) return "Edit failed " + path
                }
            }
            return "ok"
        }
        function revealContext() {
            page.x = 0
            surface.visible = false
            const card = root.find(page, "agentContextCard")
            let scroll = card.parent
            while (scroll && scroll.contentY === undefined) scroll = scroll.parent
            if (scroll) scroll.contentY = card.mapToItem(scroll.contentItem, 0, 0).y
        }
        function contextAllocation(): string {
            const dial = root.find(page, "agentContextDial")
            return JSON.stringify({visible: dial.visible, values: [
                "runtime.ctx_size", "inference.max_tokens", "history.max_context_tokens",
                "memory.max_context_tokens", "agentContextPromptTokens"
            ].map(name => Number(root.find(page, name).text))})
        }
        function setContextColorMode(mode: string) {
            ShellSettingsStore.setValue("appearance", "colorMode", mode)
        }
        function contextRingPainted(mode: string): bool {
            const ring = root.find(page, "agentContextRing")
            const dial = root.find(page, "agentContextDial")
            if (!ring?.available || Theme.colorMode !== mode) return false
            const offset = dial.radius / Math.sqrt(2)
            const pixel = ring.getContext("2d").getImageData(
                Math.floor(dial.width / 2 - offset), Math.floor(dial.height / 2 - offset), 1, 1).data
            const output = root.find(page, "agentContextCard").parts[0].color
            const grip = root.find(page, "agentContextGrip")
            const amount = root.find(page, "runtime.ctx_size")
            return dial.stroke === Theme.spaceSm + 2 && amount.inputItem.horizontalAlignment === TextInput.AlignHCenter
                && grip.width === 6 && grip.height === 18
                && Math.abs(grip.rotation - 270) < 0.01
                && Qt.colorEqual(output, Qt.darker(Theme.warning, mode === "light" ? 1.2 : 2.0))
                && pixel[3] > 240 && Math.abs(pixel[0] - Math.round(output.r * 255)) < 3
                && Math.abs(pixel[1] - Math.round(output.g * 255)) < 3
                && Math.abs(pixel[2] - Math.round(output.b * 255)) < 3
        }
        function hoverContext(angle: real, outer: bool): bool {
            const dial = root.find(page, "agentContextDial")
            const radius = outer ? dial.outerRadius : dial.radius
            return events.mouseMove(dial, dial.width / 2 + Math.sin(angle) * radius,
                dial.height / 2 - Math.cos(angle) * radius, 1, 0, 0)
        }
        function contextHover(): string {
            const dial = root.find(page, "agentContextDial")
            const callout = root.find(page, "agentContextCallout")
            if (!callout.visible || dial.emphasis < 1) return ""
            return JSON.stringify({name: dial.hoveredPart.label, tokens: dial.hoveredPart.tokens,
                withinDial: callout.x >= 0 && callout.y >= 0 && callout.x + callout.width <= dial.width
                    && callout.y + callout.height <= dial.height})
        }
        function contextCalloutVisible(): bool {
            return root.find(page, "agentContextCallout").visible
        }
        function dragContextBoundary(index: int, clockwise: bool): bool {
            const dial = root.find(page, "agentContextDial")
            const handle = root.find(page, "agentContextBoundary-" + index)
            const angle = handle.angle + (clockwise ? 1 : -1) * Math.PI / 12
            const x = dial.width / 2 + Math.cos(angle) * handle.ringRadius
            const y = dial.height / 2 + Math.sin(angle) * handle.ringRadius
            const pressed = events.mousePress(handle, handle.width / 2, handle.height / 2, Qt.LeftButton, 0, 1)
            const moved = events.mouseMove(dial, x, y, 1, Qt.LeftButton, 0)
            const released = events.mouseRelease(dial, x, y, Qt.LeftButton, 0, 1)
            return pressed && moved && released
        }
        function contextPercent(index: int, value: string) {
            const input = root.find(page, "agentContextPercent-" + index)
            input.text = value
            input.accepted()
        }
        function seedMarkdown(markdown: string) {
            AgentService.select(null, "", [{user: "Markdown", assistant: markdown}])
        }
        function responseItem(streaming: bool): var {
            const view = root.find(surface, "agent-transcript")
            return streaming ? view.footerItem : view.itemAtIndex(view.count - 1)
        }
        function markdownPreview(streaming: bool): string {
            const item = responseItem(streaming)
            if (!item) return ""
            const prose = root.collect(item, "agentMarkdownAnswer")
            const copies = root.collect(item, "agentCopyCode")
            const notices = root.collect(item, "agentTurnNotice")
            if (!prose.length && !copies.length && !notices.length) return ""
            return JSON.stringify({plain: prose.map(p => p.getText(0, p.length)).join("\n"),
                markdown: prose.map(p => p.getFormattedText(0, p.length)).join("\n"),
                blocks: copies.map(c => c.payload), notices: notices.map(n => n.text),
                promptPlaceholder: root.find(surface, "agentPrompt").placeholderText})
        }
        function copyResponse(streaming: bool, block: int): string {
            const item = responseItem(streaming)
            if (!item) return ""
            const button = block < 0 ? root.find(item, "agentCopyMessage") : root.collect(item, "agentCopyCode")[block]
            if (!button?.visible || !button.enabled) return ""
            button.clicked()
            pasteTarget.clear()
            pasteTarget.paste()
            return JSON.stringify(pasteTarget.text)
        }
        function seedTranscript() {
            AgentService.select(null, "", [{user: "Hello", assistant: "Hi. How can I help?"}])
        }
        function transcriptLayout(): string {
            const view = root.find(surface, "agent-transcript")
            const prompt = view.itemAtIndex(0)
            const response = view.itemAtIndex(1)
            if (!prompt || !response) return ""
            const bubble = root.find(prompt, "agentUserBubble")
            const body = root.find(response, "agentAssistantBody")
            const avatar = root.find(response, "agentTranscriptAvatar")
            return JSON.stringify({bubbleWidth: bubble.width, rowWidth: prompt.width,
                rightGap: prompt.width - (bubble.x + bubble.width), avatarVisible: avatar?.visible === true,
                responseX: body.x, footerVisible: view.footerItem.visible})
        }
        function quickPanelSize(width: int, height: int) {
            page.visible = false
            surface.width = width
            surface.height = height
        }
        function quickLayout(): string {
            const popup = quickPopup()
            const first = root.find(popup.contentItem, "quick-card-threads")
            const second = root.find(popup.contentItem, "quick-card-gpu_layers")
            const bottom = root.find(popup.contentItem, "quickApply")
            return JSON.stringify({columns: second.x > first.x ? 2 : 1,
                firstSlider: root.find(first, "controlSlider").width,
                bottom: bottom.mapToItem(surface, 0, bottom.height).y,
                viewport: surface.height})
        }
        function quickOptionLayout(keys: string): string {
            const popup = quickPopup()
            const viewport = root.find(popup.contentItem, "quickViewport")
            const scrollbar = root.find(viewport, "quickScrollBar")
            const thinking = root.find(popup.contentItem, "quickThinking")
            const cards = keys.split(",").map(key => {
                const card = root.find(viewport, "quick-card-" + key)
                const inline = root.find(card, "quickInlineLabel")
                const label = inline.visible ? root.find(inline, "quickOptionLabel") : root.find(card, "quickStackedLabel")
                const slider = root.find(card, "controlSlider")
                const input = root.find(card, "quick-" + key)
                const tooltip = card.data.find(item => item.objectName === "quickOptionTooltip")
                return {key, labelFits: label.implicitWidth <= label.width,
                    labelEnd: inline.visible ? inline.mapToItem(card, inline.width, 0).x : 0,
                    sliderStart: slider.mapToItem(card, 0, 0).x,
                    sliderEnd: slider.mapToItem(card, slider.width, 0).x,
                    inputStart: input.mapToItem(card, 0, 0).x,
                    inputEnd: input.mapToItem(viewport, input.width, 0).x,
                    cardBottom: card.mapToItem(surface, 0, card.height).y,
                    tooltip: tooltip.text, tooltipOpen: tooltip.opened}
            })
            return JSON.stringify({cards, gutterStart: scrollbar.mapToItem(viewport, 0, 0).x,
                clipBottom: viewport.mapToItem(surface, 0, viewport.height).y,
                thinkingTop: thinking.mapToItem(surface, 0, 0).y})
        }
        function hoverQuickOption(key: string): bool {
            const card = root.find(quickPopup().contentItem, "quick-card-" + key)
            return events.mouseMove(card, Theme.spaceXs, card.height / 2, 1, 0, 0)
        }
        function quickOpen(): bool {
            const button = root.find(surface, "Quick settings")
            return events.mouseClick(button, button.width / 2, button.height / 2, Qt.LeftButton, 0, 1)
        }
        function quickPosition(): string {
            const popup = quickPopup()
            const point = popup.contentItem.mapToItem(surface, 0, 0)
            return JSON.stringify([point.x, point.y, popup.width, popup.height])
        }
        function quickVisible(): bool { return quickPopup().visible }
        function quickPopup(): var {
            const button = root.find(surface, "Quick settings")
            return Array.from(surface.data).concat(Array.from(button.data)).find(item => item.objectName === "agentQuickSettings")
        }
        function quickSlide(key: string): bool {
            const card = root.find(quickPopup().contentItem, "quick-card-" + key)
            const slider = root.find(card, "controlSlider")
            return events.mouseClick(slider, slider.width * 0.85, slider.height / 2, Qt.LeftButton, 0, 1)
        }
        function wheelQuickSlider(): bool {
            const card = root.find(quickPopup().contentItem, "quick-card-threads")
            const slider = root.find(card, "controlSlider")
            return events.mouseWheel(slider, slider.width / 2, slider.height / 2, 0, 0, 0, 120, 1)
        }
        function quickEdit(key: string, value: string): bool {
            const popup = quickPopup()
            const control = root.find(popup.contentItem, "quick-" + key)
            if (!control || !control.enabled) return false
            if (control.chosen) control.chosen(value)
            else {
                control.forceActiveFocus()
                control.remove(0, control.length)
                control.insert(0, value)
            }
            return true
        }
        function quickState(key: string): string {
            const menu = quickPopup().contentItem
            const control = root.find(menu, "quick-" + key)
            const apply = root.find(menu, "quickApply")
            return JSON.stringify({value: control.chosen ? control.value : control.text,
                enabled: control.enabled, apply: apply.enabled, label: apply.text})
        }
        function quickApply(): bool {
            const apply = root.find(quickPopup().contentItem, "quickApply")
            return apply.visible && apply.enabled
                && events.mouseClick(apply, apply.width / 2, apply.height / 2, Qt.LeftButton, 0, 1)
        }
        function hover(name: string): bool {
            const button = root.find(surface, name)
            return events.mouseMove(button, button.width / 2, button.height / 2, 1, 0, 0)
        }
        function hoverState(name: string): string {
            const button = root.find(surface, name)
            return JSON.stringify({hovered: button.hovered, scale: button.scale, opacity: button.opacity,
                accent: Qt.colorEqual(button.color, Theme.accent) && Qt.colorEqual(button.foreground, Theme.onAccentColor)})
        }
        function runtimePerformance(pid: int) {
            AgentService.runtime = {state: "ready", pid}
            surface.drawer = "runtime"
        }
        function performanceState(): string {
            const view = root.find(surface, "runtimePerformanceView")
            return JSON.stringify({sampling: view.sampling, samples: view.samples})
        }
        function stopPerformance() { surface.drawer = "" }
        function runtimeActions(state: string): string {
            surface.drawer = "runtime"
            AgentService.runtime = {state}
            return ["Start", "Stop", "Restart", "Refresh", "Doctor"].filter(
                name => root.find(surface, "runtime" + name)?.visible).join(",")
        }
        function clickRuntimeControl(name: string): bool {
            const button = root.find(surface, name)
            if (!button?.visible || !button.enabled) return false
            button.clicked()
            return true
        }
        function range(path: string, maximum: string): string {
            const input = root.find(page, path + ".max")
            if (!input) return ""
            input.forceActiveFocus()
            input.remove(0, input.length)
            input.insert(0, maximum)
            input.editingFinished()
            return input.text
        }
        function drag(path: string, value: real): string {
            const slider = root.find(page, path + ".slider")
            if (!slider || !slider.visible) return ""
            slider.pressed = true
            slider.value = value
            slider.moved()
            slider.pressed = false
            return root.find(page, path).text
        }
        function click(name: string): bool {
            const control = root.find(page, name)
            if (!control || !control.visible || !control.enabled) return false
            control.clicked()
            return true
        }
        function save() {
            const apply = root.find(page, "agentApply")
            if (apply.visible && apply.enabled && apply.width > 0 && apply.height > 0) apply.clicked()
        }
        function reload() { AgentSettingsStore.reload(true) }
        function openPanel() { UiState.openAgent(panel.modelData.name) }
        function openMemory() { surface.openDrawer("memory") }
        function memoryCapacityView(): string {
            const caption = root.find(surface, "agentMemoryCapacity")
            const bar = root.find(surface, "agentMemoryCapacityBar")
            return JSON.stringify({text: caption.text, measured: bar.visible})
        }
        function openSettings() { UiState.openSettings(panel.modelData.name, "Agent") }
        function closePanel() { UiState.closeAgent() }
        function run(action: string) { AgentService.manage(action) }
        function records(payload: string) {
            const args = JSON.parse(payload).args
            AgentService.records(args[0], args[1], args[2], args[3])
        }
        function compose(text: string) {
            const input = root.find(surface, "agentPrompt")
            input.forceActiveFocus()
            input.text = text
            input.cursorPosition = text.length
            events.keyClick(Qt.Key_Return, Qt.ShiftModifier, 1)
            events.keyClick(Qt.Key_X, Qt.NoModifier, 1)
        }
        function composerLayout(): string {
            const box = root.find(surface, "agentComposer")
            const input = root.find(box, "agentPrompt")
            const scroll = root.find(box, "agentPromptScroll")
            const send = root.find(box, "agentSend")
            return JSON.stringify({height: box.height, width: box.width, left: box.x,
                text: input.text, scrollY: scroll.contentItem.contentY,
                rowGap: send.y - scroll.y - scroll.height, right: box.width - send.x - send.width,
                bottom: box.height - send.y - send.height, transcriptHeight: root.find(surface, "agent-transcript").height})
        }
        function send(text: string) {
            const input = root.find(surface, "agentPrompt")
            input.text = text
            root.find(surface, "agentSend").clicked()
        }
        function clickMemoryReview(name: string, index: int): bool {
            const target = name === "agentProposeMemory" ? surface
                : root.collect(surface, "agentMemoryProposal")[index]
            const button = target ? root.find(target, name) : null
            if (!button?.visible || !button.enabled) return false
            button.clicked()
            return true
        }
        function memoryReviewView(): string {
            const cards = root.collect(surface, "agentMemoryProposal").filter(card => card.visible)
            return JSON.stringify({
                optedIn: root.find(surface, "agentProposeMemory").selected,
                notice: root.find(surface, "agentMemoryProposalNotice").text,
                cards: cards.map(card => ({
                    id: card.modelData.proposal_id,
                    title: root.find(card, "agentMemoryProposalTitle").text,
                    source: root.find(card, "agentMemoryProposalSource").text,
                    before: root.find(card, "agentMemoryProposalBefore").text,
                    after: root.find(card, "agentMemoryProposalAfter").text,
                    tokens: root.find(card, "agentMemoryProposalTokens").text
                }))
            })
        }
        function cancel() { AgentService.cancel() }
        function clickThermalStop(useRuntimeDrawer: bool): bool {
            if (useRuntimeDrawer && surface.drawer !== "runtime") surface.openDrawer("runtime")
            const button = root.find(surface, useRuntimeDrawer ? "runtimeStop" : "agentThermalStop")
            if (!button?.visible || !button.enabled) return false
            return events.mouseClick(button, button.width / 2, button.height / 2, Qt.LeftButton, 0, 1)
        }
        function thermalView(): string {
            const banner = root.find(surface, "agentThermalBanner")
            const button = root.find(banner, "agentThermalStop")
            const transcript = root.find(surface, "agent-transcript")
            return JSON.stringify({visible: banner.visible, title: root.find(banner, "agentThermalTitle").text,
                readings: root.find(banner, "agentThermalReadings").text, source: root.find(banner, "agentThermalSensor").text,
                enabled: button.enabled, buttonText: button.text,
                stopping: AgentService.stopping, error: AgentService.stopError, sample: AgentService.thermalSnapshot,
                runtimeStatus: root.find(surface, "agentRuntimeStatus").text,
                bannerBottom: banner.y + banner.height, transcriptTop: transcript.parent.y,
                draft: root.find(surface, "agentPrompt").text})
        }
        function clear() { AgentService.newConversation() }
        function state(): string {
            const rows = []
            for (let i = 0; i < AgentService.messages.count; i++) rows.push(AgentService.messages.get(i))
            return JSON.stringify(Object.assign(AgentService.status(), {
                source: AgentService.sourceState, setup: root.find(surface, "agentSetup").visible,
                gitError: AgentSettingsStore.checkoutError, canReclone: AgentSettingsStore.canReclone,
                settings: UiState.settingsOpen, owner: UiState.interactionOwner,
                open: UiState.agentOpen, reveal: panel.reveal,
                ready: AgentSettingsStore.ready, busy: AgentService.busy || AgentSettingsStore.anyBusy,
                dirty: AgentSettingsStore.dirty, conflict: AgentSettingsStore.conflict,
                settingsError: AgentSettingsStore.error, notice: AgentSettingsStore.notice,
                content: AgentService.content, reasoning: AgentService.reasoning, messages: rows,
                memories: AgentService.memories, conversations: AgentService.conversations
            }))
        }
    }
}
