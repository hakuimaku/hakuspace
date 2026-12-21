import QtQuick
import Quickshell
import Quickshell.Io
import "services"
import "components" as Shell
import "components/agent" as Agent
import "components/settings" as Settings

ShellRoot {
    id: root
    function find(item: var, name: string): var {
        if (item.objectName === name) return item
        for (const child of item.children) {
            const match = find(child, name)
            if (match) return match
        }
        return null
    }

    Shell.AgentPanel { id: panel; modelData: Quickshell.screens[0] }

    FloatingWindow {
        visible: true
        implicitWidth: 1280
        implicitHeight: 790
        Agent.AgentSurface { id: surface; width: 510; height: 760; panelActive: true }
        Settings.AgentSettingsPage { id: page; x: 530; width: 725; height: 760 }
    }

    IpcHandler {
        target: "agentTest"
        function edit(payload: string): string {
            const changes = JSON.parse(payload)
            for (const section in changes) {
                for (const key in changes[section]) {
                    const path = section + "." + key
                    const control = root.find(page, path)
                    if (!control || !control.enabled || !control.visible || control.width <= 0 || control.height <= 0) return "Missing control " + path
                    const value = changes[section][key]
                    if (control.chosen) control.chosen(value)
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
        function closePanel() { UiState.closeAgent() }
        function run(action: string) { AgentService.manage(action) }
        function records(payload: string) {
            const args = JSON.parse(payload).args
            AgentService.records(args[0], args[1], args[2], args[3])
        }
        function send(text: string) {
            const input = root.find(surface, "agentPrompt")
            input.text = text
            root.find(surface, "agentSend").clicked()
        }
        function cancel() { AgentService.cancel() }
        function clear() { AgentService.newConversation() }
        function state(): string {
            const rows = []
            for (let i = 0; i < AgentService.messages.count; i++) rows.push(AgentService.messages.get(i))
            return JSON.stringify(Object.assign(AgentService.status(), {
                source: AgentService.sourceState, setup: root.find(surface, "agentSetup").visible,
                gitError: AgentSettingsStore.checkoutError, canReclone: AgentSettingsStore.canReclone,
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
