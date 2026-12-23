import QtQuick
import QtQuick.Controls
import Quickshell.Io
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"
import "../../services/WM"
import "../ui" as UI
import "../motion" as Motion

Item {
    id: root
    property string highlightedId: ""
    property Item shortcutTarget: null
    readonly property string activeSection: "Shortcuts"
    readonly property var actionLabels: []
    readonly property string footerStatus: ""
    readonly property bool footerDirty: false
    readonly property bool footerError: false
    property var entries: []
    property bool loaded: false
    property string error: ""
    readonly property var groups: {
        var query = search.text.trim().toLowerCase()
        var words = query ? query.split(/\s+/) : []
        var result = []
        for (var entry of entries) {
            var haystack = [entry.title, entry.category, entry.keys.join(" "), entry.keys.join("+")].join(" ").toLowerCase()
            if (!words.every(word => haystack.includes(word))) continue
            var group = result.find(item => item.title === entry.category)
            if (!group) {
                group = {title: entry.category, rows: []}
                result.push(group)
            }
            group.rows.push(entry)
        }
        return result
    }
    function canActivate(label) { return false }
    function activateAction(label) { }
    function reveal(id, section) { search.focusInput(false); return search }
    function refresh() {
        if (reader.running || !visible) return
        error = ""
        reader.running = true
    }
    onVisibleChanged: if (visible && !loaded) refresh()
    Component.onCompleted: if (visible) refresh()

    Process {
        id: reader
        command: ["python3", Env.binDir + "/shortcut_metadata.py", "--bindings", WM.backendName]
        stdout: StdioCollector { id: output }
        onExited: (code, status) => {
            root.loaded = true
            if (code !== 0) {
                root.entries = []
                root.error = "Shortcuts unavailable"
                return
            }
            try {
                var rows = JSON.parse(output.text)
                if (!Array.isArray(rows)) throw new Error("Invalid shortcuts")
                root.entries = rows
            } catch (e) {
                root.entries = []
                root.error = "Shortcuts unavailable"
            }
        }
    }

    Column {
        anchors.fill: parent
        spacing: Theme.spaceMd
        Text {
            text: "Shortcuts"
            color: Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize + 5
            font.weight: Font.DemiBold
        }
        Row {
            width: parent.width
            spacing: Theme.spaceSm
            UI.TextField {
                id: search
                width: Math.max(0, parent.width - refreshButton.width - parent.spacing)
                compact: true
                clearable: true
                clearOnEscape: true
                placeholderText: "Search shortcuts"
                leadingIcon: UiCatalog.icons.keyboard
                shortcutTarget: root.shortcutTarget
                onTextChanged: scroll.contentY = 0
            }
            SettingsActionButton {
                id: refreshButton
                text: "Refresh"
                enabled: !reader.running
                hoverScaleDelta: Theme.controlHoverScaleDelta
                onClicked: root.refresh()
            }
        }
        Text {
            text: WM.displayName + " · Configured shortcuts"
            color: Theme.fgDescription
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSm
        }
        Flickable {
            id: scroll
            width: parent.width
            height: Math.max(0, parent.height - y)
            contentWidth: width
            contentHeight: body.implicitHeight + Theme.spaceLg
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            ScrollBar.vertical: Motion.HScrollBar {}
            Column {
                id: body
                width: Math.min(760, scroll.width - 12)
                x: Math.max(0, (scroll.width - width) / 2)
                spacing: Theme.sectionGap
                Text {
                    width: parent.width
                    visible: root.groups.length === 0
                    text: reader.running ? "Loading shortcuts…" : root.error || (root.entries.length ? "No matches · Clear search" : "No shortcuts found")
                    color: Theme.fgDescription
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize
                }
                Repeater {
                    model: root.groups
                    delegate: SettingsSectionCard {
                        id: groupCard
                        required property var modelData
                        width: body.width
                        title: modelData.title
                        Repeater {
                            model: groupCard.modelData.rows
                            delegate: Item {
                                id: shortcutRow
                                required property var modelData
                                readonly property bool stacked: width < 500
                                width: parent.width
                                height: stacked ? label.implicitHeight + keys.implicitHeight + Theme.spaceSm : Math.max(label.implicitHeight, keys.implicitHeight)
                                Text {
                                    id: label
                                    width: shortcutRow.stacked ? parent.width : Math.max(0, parent.width - keys.width - Theme.spaceMd)
                                    anchors.verticalCenter: shortcutRow.stacked ? undefined : parent.verticalCenter
                                    text: shortcutRow.modelData.title
                                    color: Theme.fg
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSize
                                    wrapMode: Text.Wrap
                                }
                                Flow {
                                    id: keys
                                    width: shortcutRow.stacked ? parent.width : parent.width * 0.55
                                    layoutDirection: Qt.RightToLeft
                                    anchors.right: parent.right
                                    y: shortcutRow.stacked ? label.implicitHeight + Theme.spaceSm : (parent.height - height) / 2
                                    spacing: Theme.spaceXs
                                    Repeater {
                                        model: shortcutRow.modelData.keys.slice().reverse()
                                        delegate: Rectangle {
                                            required property string modelData
                                            width: Math.min(keyLabel.implicitWidth + Theme.spaceMd * 2, keys.width)
                                            height: Theme.controlHeight
                                            color: Theme.surfaceQuiet
                                            radius: Theme.radiusSm
                                            border.width: Theme.borderWidthHairline
                                            border.color: Theme.borderSubtle
                                            Text {
                                                id: keyLabel
                                                anchors.centerIn: parent
                                                width: Math.min(implicitWidth, parent.width - Theme.spaceSm)
                                                text: modelData
                                                color: Theme.fgDim
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontSm
                                                elide: Text.ElideRight
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
