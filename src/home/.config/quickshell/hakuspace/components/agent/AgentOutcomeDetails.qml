import QtQuick
import "../../services"

TextEdit {
    id: root

    required property var message
    property color ink: Theme.overlayInk
    readonly property var details: message.errorDetails || message.termination

    visible: text.length > 0
    textFormat: TextEdit.PlainText
    wrapMode: TextEdit.WordWrap
    readOnly: true
    selectByMouse: true
    activeFocusOnTab: true
    font.family: Theme.fontFamily
    font.pixelSize: Theme.fontSize - 1
    color: ink
    selectionColor: Theme.accent
    selectedTextColor: Theme.onAccentColor

    text: {
        const lines = []
        if (message.role === "assistant" && message.outcomeLabel)
            lines.push(message.outcomeLabel + (message.errorCode ? " [" + message.errorCode + "]" : ""))
        if (message.role === "error") {
            for (const call of message.toolCalls || []) {
                if (typeof call?.tool !== "string" || call.error || call.output === null || call.output === undefined)
                    continue
                if (call.tool === "move_to_trash") {
                    if (call.output.confirmed === true && Array.isArray(call.output.trashed)) {
                        for (const path of call.output.trashed)
                            if (typeof path === "string") lines.push("Moved to Trash: " + path)
                    }
                } else {
                    lines.push("Completed tool: " + call.tool)
                }
            }
        }
        if (Array.isArray(details?.confirmed_operations)) {
            for (const operation of details.confirmed_operations) {
                if (typeof operation?.tool !== "string") continue
                const paths = Array.isArray(operation.paths) ? operation.paths.filter(path => typeof path === "string") : []
                lines.push("Confirmed: " + operation.tool + (paths.length ? " · " + paths.join(", ") : ""))
            }
        }
        if (typeof details?.tool_outcome_unknown === "string")
            lines.push("Outcome unknown: " + details.tool_outcome_unknown)
        return lines.join("\n")
    }
}
