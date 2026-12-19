import QtQuick
import QtQuick.Controls
import Quickshell.Io
import "../../services"
import "../../config/SettingsCatalog.js" as Catalog
import "SettingsNavigation.js" as Navigation

Column {
    id: root
    property string category: "Look"
    property string group: ""
    property var excludedIds: []
    property var onlyIds: []
    property Item shortcutTarget: null
    property string highlightedId: ""
    property var fontOptions: []
    property string fontListError: ""
    readonly property var descriptors: Catalog.descriptors.filter(function(d) { return d.category === root.category && (!root.group || d.group === root.group) && !root.excludedIds.includes(d.id) && (!root.onlyIds.length || root.onlyIds.includes(d.id)) })
    spacing: Theme.spaceLg
    // Fontconfig stays demand-driven and uses the existing theme controller.
    function refreshFonts() { if (!fontList.running) { fontListError = ""; fontList.command = SettingsStore.themeCommand("list-fonts"); fontList.running = true } }
    Component.onCompleted: if (descriptors.some(function(d) { return d.store === "theme" })) refreshFonts()
    Process {
        id: fontList
        stdout: StdioCollector { id: fontOut }
        stderr: StdioCollector { id: fontErr }
        onExited: code => {
            if (code !== 0) { root.fontListError = fontErr.text.trim() || "Could not load fonts"; return }
            root.fontOptions = fontOut.text.split("\n").map(v => v.trim()).filter((v, i, a) => v && a.indexOf(v) === i).map(v => ({label: v, value: v}))
        }
    }
    // Focus the actual control so search preserves keyboard navigation.
    function reveal(id) {
        for (var i = 0; i < rows.count; i++) {
            var row = rows.itemAt(i)
            if (row.descriptor.id === id && row.state.visible) { var targets = Navigation.collect(row.control.item); if (targets.length) targets[0].forceActiveFocus(); return row }
        }
        return null
    }
    Repeater {
        id: rows
        model: root.descriptors
        delegate: SettingsReveal {
            id: row
            required property var modelData
            readonly property var descriptor: modelData
            readonly property var state: SettingsCoordinator.state(descriptor.id)
            readonly property var value: SettingsCoordinator.read(descriptor.id)
            readonly property string settingsNavSection: descriptor.group
            readonly property bool hasActionLayerPreview: descriptor.id === "shell.chrome.actionLayerAnimation"
            readonly property bool hasHakuMenuPreview: descriptor.id === "shell.chrome.hakuMenuAnimation"
            readonly property bool hasSidePreview: hasActionLayerPreview || hasHakuMenuPreview
            property alias control: control
            expanded: state.visible
            width: root.width
            expandedHeight: Math.max(body.implicitHeight, previewLoader.active ? previewLoader.height : 0) + Theme.spaceMd * 2
            radius: Theme.radius
            color: root.highlightedId === descriptor.id ? Theme.hoverMuted : "transparent"
            border.width: root.highlightedId === descriptor.id ? 1 : 0
            border.color: Theme.accent
            // Sliders debounce persistence; discrete controls commit immediately.
            function set(value, deferred) { SettingsCoordinator.set(descriptor.id, value, deferred) }
            Column {
                id: body
                x: Theme.spaceMd
                y: row.hasSidePreview ? Math.max(Theme.spaceMd, Math.round((row.expandedHeight - implicitHeight) / 2)) : Theme.spaceMd
                width: Math.max(0, parent.width - x * 2 - (row.hasSidePreview ? previewLoader.width + Theme.spaceLg : 0))
                spacing: Theme.spaceSm
                Row {
                    width: parent.width
                    spacing: Theme.spaceSm
                    Text {
                        width: Math.max(0, parent.width - (resetButton.visible ? resetButton.width + parent.spacing : 0))
                        anchors.verticalCenter: parent.verticalCenter
                        text: row.descriptor.label
                        color: Theme.fg
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize + 1
                        font.weight: Font.DemiBold
                        wrapMode: Text.Wrap
                    }
                    SettingsActionButton {
                        id: resetButton
                        property bool settingsNavItem: visible
                        visible: row.descriptor.resettable === true && row.state.enabled && SettingsCoordinator.changed(row.descriptor.id)
                        width: 28
                        height: 24
                        text: "\uf01e"
                        fontSize: Math.max(10, Theme.fontSize - 1)
                        idleColor: "transparent"
                        activeFocusOnTab: visible
                        focused: activeFocus
                        Accessible.name: "Reset " + row.descriptor.label + " to default"
                        Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                        onClicked: SettingsCoordinator.reset(row.descriptor.id)
                        Keys.onReturnPressed: clicked()
                        Keys.onSpacePressed: clicked()
                        HoverHandler { id: resetHover }
                        SettingsTooltip { target: resetButton; active: resetHover.hovered || resetButton.activeFocus; text: "Reset to default" }
                    }
                }
                Text { visible: !!text; width: parent.width; text: row.descriptor.summary || ""; color: Theme.fgDescription; font.family: Theme.fontFamily; font.pixelSize: Theme.fontSize - 1; wrapMode: Text.Wrap }
                Loader {
                    id: control
                    width: parent.width
                    enabled: row.state.enabled
                    opacity: enabled ? 1 : 0.45
                    sourceComponent: row.descriptor.control === "accent" ? accent : row.descriptor.control === "switch" ? toggle : row.descriptor.control === "choice" ? (row.descriptor.provider !== "theme" && (row.descriptor.options || []).length <= 4 ? segmented : choice)
                        : row.descriptor.control === "number" ? number : row.descriptor.control === "integer" ? integerInput : row.descriptor.control === "duration" ? duration
                        : row.descriptor.control === "path" ? path : row.descriptor.control === "list" ? list : input
                }
                Text { visible: !!text; width: parent.width; text: row.state.reason; color: Theme.fgDescription; font.family: Theme.fontFamily; font.pixelSize: Theme.fontSize - 2; wrapMode: Text.Wrap }
                SettingsActionButton { visible: row.state.action === "layout"; width: 190; height: 32; text: "Switch to Top Bar"; activeFocusOnTab: true; focused: activeFocus; onClicked: SettingsCoordinator.set("layout", "topbar"); Keys.onReturnPressed: clicked(); Keys.onSpacePressed: clicked() }
            }
            Loader {
                id: previewLoader
                active: row.hasSidePreview && row.expanded
                visible: active
                anchors.right: parent.right
                anchors.rightMargin: Theme.spaceMd
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(240, Math.max(176, Math.round(parent.width * 0.36)))
                height: 124
                sourceComponent: row.hasHakuMenuPreview ? hakuMenuPreviewComponent : actionLayerPreviewComponent
            }
            Component {
                id: actionLayerPreviewComponent
                ActionLayerAnimationPreview {
                    style: row.control.item && row.control.item.previewValue
                        ? row.control.item.previewValue
                        : String(row.value || "scale")
                }
            }
            Component {
                id: hakuMenuPreviewComponent
                HakuMenuAnimationPreview {
                    style: row.control.item && row.control.item.previewValue
                        ? row.control.item.previewValue
                        : String(row.value || "expand")
                }
            }
            Component { id: accent; SettingsAccentControl { shortcutTarget: root.shortcutTarget } }
            Component { id: toggle; SettingsSwitch { checked: row.value === true; shortcutTarget: root.shortcutTarget; Accessible.name: row.descriptor.label; onToggled: value => row.set(value, false) } }
            Component {
                id: segmented
                SettingsSegmentedControl {
                    options: row.descriptor.id === "surface" ? [{value: "ink", label: Theme.isLight ? "Pure White" : "Ink"}, {value: "dark", label: Theme.isLight ? "White" : "Dark"}, {value: "soft", label: Theme.isLight ? "Gray White" : "Soft"}] : row.descriptor.options
                    value: row.value; shortcutTarget: root.shortcutTarget
                    onChosen: value => row.set(value, false)
                }
            }
            Component {
                id: choice
                SettingsChoiceRow {
                    options: row.descriptor.provider === "theme" ? root.fontOptions : row.descriptor.options || []
                    value: row.value; shortcutTarget: root.shortcutTarget
                    searchable: row.descriptor.provider === "theme"; loading: searchable && fontList.running
                    statusMessage: searchable ? root.fontListError : ""
                    Accessible.name: row.descriptor.label
                    onRefreshRequested: root.refreshFonts()
                    onChosen: value => row.set(value, false)
                }
            }
            Component { id: number; SettingsValueSlider { descriptor: row.descriptor; value: Number(row.value) || 0; shortcutTarget: root.shortcutTarget; onEdited: value => row.set(value, true); onEditingFinished: SettingsCoordinator.flush() } }
            Component {
                id: integerInput
                Row {
                    spacing: Theme.spaceSm
                    TextField {
                        id: intField
                        ContextMenu.menu: null
                        property bool settingsNavItem: true
                        property string settingsNavRole: "input"
                        verticalAlignment: TextInput.AlignVCenter
                        leftPadding: Theme.spaceLg; rightPadding: Theme.spaceLg
                        topPadding: Theme.spaceSm; bottomPadding: Theme.spaceSm
                        width: Math.min(200, Math.max(120, parent.width - (intUnit.visible ? intUnit.implicitWidth + parent.spacing : 0)))
                        height: Theme.comfortableControlHeight
                        text: row.value !== undefined && row.value !== null ? String(row.value) : String(row.descriptor.defaultValue || "")
                        selectByMouse: true
                        inputMethodHints: Qt.ImhDigitsOnly
                        validator: IntValidator { bottom: row.descriptor.min; top: row.descriptor.max }
                        color: Theme.fg; font.family: Theme.fontFamily; font.pixelSize: Theme.fontSize - 1
                        Accessible.name: row.descriptor.label
                        Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                        background: Rectangle { radius: Theme.radius; color: Theme.hoverMuted; border.width: intField.activeFocus ? 1 : 0; border.color: Theme.accent }
                        onEditingFinished: {
                            var parsed = parseInt(text.trim(), 10)
                            if (Number.isInteger(parsed) && parsed >= row.descriptor.min && parsed <= row.descriptor.max) {
                                row.set(parsed, false)
                            } else {
                                text = String(row.value !== undefined && row.value !== null ? row.value : (row.descriptor.defaultValue || ""))
                            }
                        }
                    }
                    Text {
                        id: intUnit
                        visible: !!(row.descriptor.unit)
                        height: intField.height
                        verticalAlignment: Text.AlignVCenter
                        text: row.descriptor.unit || ""
                        color: Theme.fgDim; font.family: Theme.fontFamily; font.pixelSize: Theme.fontSize - 2
                    }
                }
            }
            Component { id: duration; SettingsDurationField { descriptor: row.descriptor; value: Number(row.value) || 0; shortcutTarget: root.shortcutTarget; onEdited: value => row.set(value, false) } }
            Component { id: path; SettingsPathField { value: String(row.value || ""); label: row.descriptor.label; shortcutTarget: root.shortcutTarget; onEdited: value => row.set(value, false) } }
            Component { id: list; SettingsChipList { value: row.value || []; label: row.descriptor.entryLabel || row.descriptor.label; shortcutTarget: root.shortcutTarget; onEdited: value => row.set(value, false) } }
            Component {
                id: input
                TextField {
                    ContextMenu.menu: null
                    property bool settingsNavItem: true
                    property string settingsNavRole: "input"
                    verticalAlignment: TextInput.AlignVCenter
                    leftPadding: Theme.spaceLg; rightPadding: Theme.spaceLg
                    topPadding: Theme.spaceSm; bottomPadding: Theme.spaceSm
                    height: Theme.comfortableControlHeight
                    text: String(row.value || ""); selectByMouse: true
                    placeholderText: row.descriptor.nonNegativeInteger && row.value === ""
                        ? "Invalid empty value" : (row.descriptor.placeholder || "")
                    inputMethodHints: row.descriptor.nonNegativeInteger ? Qt.ImhDigitsOnly : Qt.ImhNone
                    validator: row.descriptor.nonNegativeInteger ? decimalValidator : null
                    RegularExpressionValidator {
                        id: decimalValidator
                        regularExpression: row.descriptor.allowUnset ? /^[0-9]*$/ : /^[0-9]+$/
                    }
                    color: Theme.fg; font.family: Theme.fontFamily; font.pixelSize: Theme.fontSize - 1
                    Accessible.name: row.descriptor.label
                    Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                    background: Rectangle { radius: Theme.radius; color: Theme.hoverMuted; border.width: parent.activeFocus ? 1 : 0; border.color: Theme.accent }
                    onEditingFinished: row.set(row.descriptor.allowUnset && text === "" ? null : text, false)
                }
            }
        }
    }
}
