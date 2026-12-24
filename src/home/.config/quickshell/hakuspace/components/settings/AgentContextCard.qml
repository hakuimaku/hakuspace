pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../services"
import "../ui" as UI

SettingsSectionCard {
    id: root
    objectName: "agentContextCard"
    title: "Context"
    readonly property real allocationShade: Theme.isLight ? 1.2 : 2.0
    property Item shortcutTarget: null

    readonly property int totalMinimum: 4
    readonly property real total: Number(AgentSettingsStore.read("runtime", "ctx_size"))
    readonly property real assigned: configuredParts.reduce((sum, part) => sum + part.tokens, 0)
    readonly property bool ready: Number.isSafeInteger(total) && total > 0 && Number.isSafeInteger(assigned)
    readonly property bool balanced: ready && assigned < total
    readonly property var configuredParts: [
        { label: "Output", color: Qt.darker(Theme.warning, allocationShade), tokens: Number(AgentSettingsStore.read("inference", "max_tokens")), section: "inference", key: "max_tokens" },
        { label: "Conversation history", color: Qt.darker(Theme.success, allocationShade), tokens: Number(AgentSettingsStore.read("history", "max_context_tokens")), section: "history", key: "max_context_tokens" },
        { label: "Shared memory", color: Qt.darker(Theme.danger, allocationShade), tokens: Number(AgentSettingsStore.read("memory", "max_context_tokens")), section: "memory", key: "max_context_tokens" }
    ]
    readonly property var parts: configuredParts.concat([
        { label: "Prompt headroom", color: Qt.darker(Theme.info, allocationShade), tokens: Math.max(0, total - assigned) }
    ])

    visible: ready

    function inputBoundary(index) {
        let tokens = 0
        for (let i = 1; i < index; ++i)
            tokens += parts[i].tokens
        return tokens
    }

    function write(tokens) {
        const current = parts
        for (let i = 0; i < 3; ++i)
            AgentSettingsStore.edit(current[i].section, current[i].key, tokens[i])
    }

    function resize(value) {
        const next = Math.max(totalMinimum, value)
        if (next === total) return
        const available = next - totalMinimum
        const weights = parts.map(part => Math.max(0, part.tokens - 1))
        const sum = weights.reduce((a, b) => a + b, 0)
        const shares = weights.map(weight => sum ? (weight / sum) * available : available / weights.length)
        const tokens = shares.map(share => 1 + Math.floor(share))
        const order = shares.map((share, i) => i).sort((a, b) =>
            (shares[b] - Math.floor(shares[b])) - (shares[a] - Math.floor(shares[a])))
        const remainder = next - tokens.reduce((a, b) => a + b, 0)
        for (let i = 0; i < remainder && i < order.length; ++i)
            tokens[order[i]]++
        write(tokens)
        AgentSettingsStore.edit("runtime", "ctx_size", next)
    }

    function transfer(index, partner, requested) {
        const tokens = parts.map(part => part.tokens)
        if (!balanced) {
            if (index < 3 && requested < tokens[index]) {
                tokens[index] = Math.max(1, requested)
                write(tokens)
            }
            return
        }
        const combined = tokens[index] + tokens[partner]
        const next = Math.max(1, Math.min(combined - 1, requested))
        tokens[index] = next
        tokens[partner] = combined - next
        write(tokens)
    }

    component Label: Text {
        color: Theme.fg
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSm
    }

    component AmountField: UI.TextField {
        id: amount
        property string valueText
        property bool fractional: false
        property bool allowUncapped: false
        property bool settingsNavItem: true
        property string settingsNavRole: "input"
        signal commit(real value)
        compact: true
        bordered: true
        shortcutTarget: root.shortcutTarget
        text: valueText
        inputItem.horizontalAlignment: TextInput.AlignHCenter
        inputItem.inputMethodHints: Qt.ImhFormattedNumbersOnly
        validator: RegularExpressionValidator {
            regularExpression: amount.fractional ? /^[0-9]+([.][0-9]{0,2})?$/
                : amount.allowUncapped ? /^(-1|[0-9]+)$/ : /^[0-9]+$/
        }
        onAccepted: finish()
        onInputFocusedChanged: if (!inputFocused) finish()

        function finish() {
            if (text === valueText) return
            const number = Number(text)
            if (text.length && inputItem.acceptableInput && (number >= 0 || (allowUncapped && number === -1))
                    && (fractional ? number <= 100 : Number.isSafeInteger(number)))
                commit(number)
            text = Qt.binding(() => valueText)
        }
    }

    Item {
        id: dial
        objectName: "agentContextDial"
        width: parent.width
        height: 2 * (outerRadius + Theme.controlHeight + Theme.spaceXl)
        readonly property real stroke: Math.min(Theme.spaceSm, width / 24) + 2
        readonly property real outerRadius: Math.max(1, Math.min(Theme.controlHeight * 3.6, width / 2 - Theme.spaceLg))
        readonly property real radius: Math.max(1, outerRadius - stroke - Theme.spaceSm)
        readonly property real divisor: Math.max(root.total, root.assigned, 1)
        readonly property real output: root.parts[0].tokens
        readonly property real input: divisor - output
        readonly property string reasoning: AgentSettingsStore.read("runtime", "reasoning") ?? "off"
        readonly property real budget: Number(AgentSettingsStore.read("runtime", "reasoning_budget"))
        readonly property real thinking: reasoning !== "off" && budget > 0 ? Math.min(budget, output) : 0
        readonly property color thinkingColor: Qt.darker(Theme.guideEditing, root.allocationShade)
        readonly property real turn: Math.PI * 2
        readonly property real dotAngle: turn - Math.min(output / divisor * Math.PI, Theme.spaceMd / outerRadius)
        readonly property var segments: [
            { label: "Input", start: 0, tokens: input, color: Qt.darker(Theme.guideActions, root.allocationShade), radius },
            { label: "Output", start: input, tokens: output, color: root.parts[0].color, radius },
            { label: "Thinking budget", start: 0, reverse: true, tokens: thinking, color: thinkingColor, radius: outerRadius },
            { label: "Answer headroom", start: thinking, reverse: true,
                tokens: thinking > 0 ? output - thinking : 0, color: Qt.darker(Theme.guideReading, root.allocationShade), radius: outerRadius },
            ...root.parts.slice(1).map((part, i) => ({
                label: part.label, start: root.inputBoundary(i + 1), tokens: part.tokens, color: part.color, radius: outerRadius
            }))
        ]

        // Pointer angles run clockwise from twelve o'clock. Output details count back from the same origin.
        HoverHandler { id: pointer; blocking: false }
        readonly property real dx: pointer.point.position.x - width / 2
        readonly property real dy: pointer.point.position.y - height / 2
        readonly property real direction: (Math.atan2(dx, -dy) + turn) % turn
        readonly property int hoveredIndex: {
            if (!pointer.hovered || !root.ready) return -1
            const distance = Math.hypot(dx, dy)
            const token = direction / turn * divisor
            const tolerance = stroke / 2 + Theme.spaceXs / 2
            if (!thinking && Math.abs(distance - outerRadius) <= tolerance
                    && Math.abs(direction - dotAngle) * outerRadius <= tolerance) return 2
            return segments.findIndex(part => {
                const offset = part.reverse ? divisor - token : token
                return Math.abs(distance - part.radius) <= tolerance
                    && offset >= part.start && offset < part.start + part.tokens
            })
        }
        readonly property var hoveredPart: segments[hoveredIndex]
        property real emphasis: 0
        onHoveredIndexChanged: {
            grow.stop()
            emphasis = 0
            if (hoveredIndex >= 0) grow.start()
            ring.requestPaint()
        }
        NumberAnimation {
            id: grow
            target: dial
            property: "emphasis"
            to: 1
            duration: HAnimation.fast
            easing.type: Easing.OutCubic
        }
        onEmphasisChanged: ring.requestPaint()
        onSegmentsChanged: ring.requestPaint()

        Canvas {
            id: ring
            objectName: "agentContextRing"
            anchors.fill: parent
            antialiasing: true
            readonly property color markerColor: Theme.fgDescription
            onMarkerColorChanged: requestPaint()
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            onAvailableChanged: if (available) requestPaint()

            onPaint: {
                const ctx = getContext("2d")
                if (!ctx) return
                ctx.clearRect(0, 0, width, height)
                if (!root.ready || dial.stroke <= 0) return
                ctx.save()
                ctx.translate(width / 2, height / 2)
                ctx.lineCap = "round"
                const top = -Math.PI / 2
                for (let i = 0; i < dial.segments.length; ++i) {
                    const part = dial.segments[i]
                    if (part.tokens <= 0) continue
                    const scale = i === dial.hoveredIndex ? dial.emphasis : 0
                    const radius = part.radius + scale * Theme.spaceXs / 2
                    const sweep = part.tokens / dial.divisor * dial.turn
                    const sign = part.reverse ? -1 : 1
                    const start = top + sign * part.start / dial.divisor * dial.turn
                    const lineWidth = Math.min(dial.stroke * (1 + 0.35 * scale), radius * sweep / 2)
                    const inset = Math.min(sweep / 3, (lineWidth + Theme.spaceXs) / (2 * radius))
                    ctx.lineWidth = lineWidth
                    ctx.strokeStyle = part.color
                    ctx.beginPath()
                    ctx.arc(0, 0, radius, start + sign * inset, start + sign * (sweep - inset), !!part.reverse)
                    ctx.stroke()
                }

                ctx.strokeStyle = markerColor
                ctx.lineWidth = Theme.controlBorderWidth
                ctx.beginPath()
                ctx.moveTo(0, -dial.outerRadius - Theme.spaceSm)
                ctx.lineTo(0, -dial.radius + Theme.spaceSm)
                ctx.stroke()
                if (!dial.thinking) {
                    const dotRadius = Theme.spaceXs / 2 + (dial.hoveredIndex === 2 ? dial.emphasis : 0)
                    ctx.fillStyle = Qt.alpha(dial.thinkingColor, Theme.disabledOpacity)
                    ctx.beginPath()
                    ctx.arc(Math.sin(dial.dotAngle) * dial.outerRadius, -Math.cos(dial.dotAngle) * dial.outerRadius,
                        dotRadius, 0, dial.turn)
                    ctx.fill()
                }
                ctx.restore()
            }
        }

        Item {
            id: callout
            objectName: "agentContextCallout"
            visible: !!dial.hoveredPart
            readonly property bool onRight: dial.dx >= 0
            readonly property bool above: dial.dy <= 0
            readonly property real angle: dial.hoveredIndex === 2 && !dial.thinking ? dial.dotAngle : dial.direction
            readonly property real anchorRadius: dial.hoveredPart?.radius ?? 0
            readonly property real anchorX: dial.width / 2 + Math.sin(angle) * anchorRadius
            readonly property real anchorY: dial.height / 2 - Math.cos(angle) * anchorRadius
            readonly property real edge: dial.outerRadius + Theme.spaceMd
            readonly property real sideRoom: dial.width / 2 - edge
            readonly property bool beside: width <= sideRoom && Math.abs(Math.sin(angle)) > 0.45
            readonly property bool extendRight: {
                if (beside || above) return onRight
                // Keep the connector outside the text when the underline sits below the ring.
                if (anchorX + width + Theme.spaceSm > dial.width) return false
                if (anchorX < width + Theme.spaceSm) return true
                return onRight
            }
            readonly property real joinX: extendRight ? 0 : width
            readonly property real joinY: height
            width: Math.min(dial.width, Math.max(nameLabel.implicitWidth, amountLabel.implicitWidth) + Theme.spaceSm)
            height: nameLabel.height + amountLabel.height + Theme.spaceXs
            x: beside ? dial.width / 2 + (onRight ? edge : -edge - width)
                : Math.max(0, Math.min(dial.width - width, anchorX + (extendRight ? Theme.spaceSm : -width - Theme.spaceSm)))
            y: beside ? anchorY - height / 2
                : dial.height / 2 + (above ? -edge - height : edge)
            Label {
                id: nameLabel
                width: Math.min(implicitWidth, parent.width)
                elide: Text.ElideRight
                anchors.horizontalCenter: parent.horizontalCenter
                text: dial.hoveredPart?.label ?? ""
                font.weight: Font.DemiBold
            }
            Label {
                id: amountLabel
                width: Math.min(implicitWidth, parent.width)
                elide: Text.ElideRight
                anchors.top: nameLabel.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                color: Theme.fgDescription
                text: {
                    const part = dial.hoveredPart
                    if (!part) return ""
                    if (dial.hoveredIndex === 2 && !dial.thinking) {
                        if (dial.reasoning === "off")
                            return dial.budget > 0 ? "Off · " + dial.budget + " tokens configured" : "Off"
                        return dial.budget === -1 ? "Uncapped" : "0 tokens"
                    }
                    return (part.tokens / dial.divisor * 100).toFixed(1) + "% · " + part.tokens + " tokens"
                }
            }
            Rectangle {
                width: parent.width
                height: Theme.controlBorderWidth
                y: callout.joinY
                color: dial.hoveredPart?.color ?? Theme.fg
            }
            Rectangle {
                readonly property real deltaX: callout.anchorX - callout.x - x
                readonly property real deltaY: callout.anchorY - callout.y - callout.joinY
                x: callout.joinX
                y: callout.joinY
                width: Math.hypot(deltaX, deltaY)
                height: Theme.controlBorderWidth
                color: dial.hoveredPart?.color ?? Theme.fg
                transformOrigin: Item.Left
                rotation: Math.atan2(deltaY, deltaX) * 180 / Math.PI
            }
        }

        Column {
            anchors.centerIn: parent
            width: Math.min(dial.radius * 1.3, Theme.controlHeight * 4)
            spacing: Theme.spaceXs
            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Total context"
                color: Theme.fgDescription
            }
            AmountField {
                objectName: "runtime.ctx_size"
                width: parent.width
                valueText: String(root.total)
                accessibleName: "Total context in tokens"
                onCommit: value => root.resize(value)
            }
            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "tokens"
                color: Theme.fgDescription
            }
        }

        Repeater {
            model: root.parts.length
            delegate: MouseArea {
                id: handle
                required property int index
                objectName: "agentContextBoundary-" + index
                readonly property bool thinkingHandle: index === 3
                readonly property bool onThinkingDot: thinkingHandle && dial.thinking === 0
                visible: root.balanced
                readonly property real ringRadius: index === 0 ? dial.radius : dial.outerRadius
                readonly property real boundaryTokens: {
                    if (thinkingHandle) return root.total - dial.thinking
                    if (index === 0) return dial.input
                    return root.inputBoundary(index + 1)
                }
                readonly property real turn: onThinkingDot ? dial.dotAngle / dial.turn : boundaryTokens / root.total
                readonly property real angle: turn * dial.turn - Math.PI / 2
                width: Theme.controlHeight
                height: width
                x: dial.width / 2 + Math.cos(angle) * ringRadius - width / 2
                y: dial.height / 2 + Math.sin(angle) * ringRadius - height / 2
                preventStealing: true
                hoverEnabled: true
                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                property real grabbedAt: 0
                property real initialBoundary: 0

                function pointerTurn(mouse) {
                    const point = mapToItem(dial, mouse.x, mouse.y)
                    return (Math.atan2(point.y - dial.height / 2, point.x - dial.width / 2) + Math.PI / 2)
                        / (2 * Math.PI)
                }

                onPressed: mouse => {
                    grabbedAt = pointerTurn(mouse)
                    initialBoundary = boundaryTokens
                }
                onPositionChanged: mouse => {
                    if (!pressed) return
                    const position = pointerTurn(mouse)
                    const current = (boundaryTokens - initialBoundary) / root.total
                    const delta = position - grabbedAt - Math.round(position - grabbedAt - current)
                    const requested = initialBoundary + Math.round(delta * root.total)
                    if (thinkingHandle) {
                        const tokens = root.total - requested
                        if (onThinkingDot && tokens <= 0) return
                        AgentSettingsStore.edit("runtime", "reasoning_budget", Math.max(1, Math.min(dial.output, tokens)))
                        if (dial.reasoning === "off")
                            AgentSettingsStore.edit("runtime", "reasoning", "on")
                    } else if (index === 0)
                        root.transfer(0, 3, root.total - requested)
                    else
                        root.transfer(index, index + 1, requested - root.inputBoundary(index))
                }

                Rectangle {
                    anchors.centerIn: parent
                    objectName: "agentContextGrip"
                    visible: !handle.onThinkingDot
                    width: 6
                    height: 18
                    rotation: handle.turn * 360
                    radius: width / 2
                    antialiasing: true
                    color: handle.pressed || handle.containsMouse ? Theme.fg : Theme.fgDescription
                }
            }
        }
    }

    Column {
        width: Math.min(parent.width, Theme.controlHeight * 15)
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: Theme.spaceSm

        RowLayout {
            width: parent.width
            spacing: Theme.spaceSm
            Label { Layout.fillWidth: true; text: "Allocation"; color: Theme.fgDescription }
            Label {
                Layout.preferredWidth: Theme.controlHeight * 2
                horizontalAlignment: Text.AlignRight
                text: "%"
                color: Theme.fgDescription
            }
            Label {
                Layout.preferredWidth: Theme.controlHeight * 3
                horizontalAlignment: Text.AlignRight
                text: "Tokens"
                color: Theme.fgDescription
            }
        }

        Repeater {
            model: root.parts.length
            delegate: RowLayout {
                id: entry
                required property int index
                readonly property var part: root.parts[index]
                readonly property int partner: index === 3 ? 0 : 3
                width: parent.width
                spacing: Theme.spaceSm

                Rectangle {
                    implicitWidth: Theme.spaceSm
                    implicitHeight: implicitWidth
                    radius: width / 2
                    color: entry.part.color
                }
                Label {
                    Layout.fillWidth: true
                    text: entry.part.label
                    wrapMode: Text.Wrap
                }
                AmountField {
                    Layout.preferredWidth: Theme.controlHeight * 2
                    accessibleName: entry.part.label + " percentage"
                    objectName: "agentContextPercent-" + entry.index
                    valueText: (100 * entry.part.tokens / root.total).toFixed(2)
                    fractional: true
                    enabled: root.balanced || entry.index < 3
                    onCommit: value => root.transfer(entry.index, entry.partner, Math.round(value / 100 * root.total))
                }
                AmountField {
                    Layout.preferredWidth: Theme.controlHeight * 3
                    accessibleName: entry.part.label + " tokens"
                    objectName: entry.index < 3 ? entry.part.section + "." + entry.part.key : "agentContextPromptTokens"
                    valueText: String(entry.part.tokens)
                    enabled: root.balanced || entry.index < 3
                    onCommit: value => root.transfer(entry.index, entry.partner, value)
                }
            }
        }

        RowLayout {
            width: parent.width
            spacing: Theme.spaceSm
            visible: !!AgentSettingsStore.fields.runtime?.reasoning_budget

            Rectangle {
                implicitWidth: Theme.spaceSm
                implicitHeight: implicitWidth
                radius: width / 2
                color: dial.thinkingColor
                opacity: dial.thinking > 0 ? 1 : Theme.disabledOpacity
            }
            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: dial.reasoning === "off" ? "Thinking budget"
                    : dial.budget === -1 ? "Thinking budget (uncapped)"
                    : dial.budget > dial.output ? "Thinking budget (limited by Output)"
                    : "Thinking budget"
            }
            Label {
                Layout.preferredWidth: Theme.controlHeight * 2
                horizontalAlignment: Text.AlignHCenter
                text: dial.thinking > 0 ? (100 * dial.thinking / root.total).toFixed(2) : "—"
                color: Theme.fgDescription
            }
            AmountField {
                Layout.preferredWidth: Theme.controlHeight * 3
                objectName: "runtime.reasoning_budget"
                accessibleName: "Thinking budget in tokens. Use -1 for uncapped."
                valueText: String(dial.budget)
                allowUncapped: true
                onCommit: value => AgentSettingsStore.edit("runtime", "reasoning_budget", value)
            }
        }
    }

    Label {
        width: parent.width
        wrapMode: Text.Wrap
        color: root.balanced ? Theme.fgDescription : Theme.danger
        text: root.balanced ? "Drag a handle to move tokens between adjacent allocations. Edits exchange tokens with prompt headroom, or with output when editing prompt headroom."
            : "Increase total context or reduce an allocation to leave room for the prompt."
    }
}
