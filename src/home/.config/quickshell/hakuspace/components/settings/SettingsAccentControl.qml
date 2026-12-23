import QtQuick
import QtQuick.Controls
import Quickshell.Io
import "../../services"
import "../../config/UiCatalog.js" as UiCatalog

Column {
    id: root
    property Item shortcutTarget: null
    property string errorMessage: ""
    readonly property var swatches: UiCatalog.accentPresetsForMode(Theme.isLight).filter(function(item) { return !item.isPicker && item.hex })
    readonly property string currentHex: String(Theme.accentSeed || Theme.accent || "").toUpperCase()
    readonly property bool busy: applyProc.running
    spacing: Theme.spaceMd

    function contrastColor(hex) {
        var m = /^#([0-9a-fA-F]{2})([0-9a-fA-F]{2})([0-9a-fA-F]{2})$/.exec(String(hex || ""))
        if (!m) return Theme.onAccentColor
        var lum = (0.2126 * parseInt(m[1], 16) + 0.7152 * parseInt(m[2], 16) + 0.0722 * parseInt(m[3], 16)) / 255
        return lum > 0.6 ? "#111111" : "#FFFFFF"
    }

    function disableWallpaperAccentIfNeeded() {
        if (SettingsCoordinator.read("ACCENT_COLOR_BASED_ON_WALLPAPER") === true) {
            SettingsCoordinator.set("ACCENT_COLOR_BASED_ON_WALLPAPER", false, false)
        }
    }

    function applyHex(rawHex) {
        var normalized = String(rawHex || "").trim()
        if (!/^#[0-9a-fA-F]{6}$/.test(normalized)) {
            errorMessage = "Enter a valid #RRGGBB hex color."
            return
        }
        if (applyProc.running) return
        errorMessage = ""
        disableWallpaperAccentIfNeeded()
        applyProc.command = [Env.binDir + "/theme_ctl.sh", "set-accent", normalized.toUpperCase()]
        applyProc.running = true
    }

    function launchPicker() {
        errorMessage = ""
        disableWallpaperAccentIfNeeded()
        UiState.runExternalFromSettings("Look", [Env.binDir + "/accent_color_picker.sh"])
    }

    Process {
        id: applyProc
        stderr: StdioCollector { id: applyErr }
        onExited: code => {
            if (code !== 0) {
                root.errorMessage = applyErr.text.trim() || ("Failed to apply accent color (exit " + code + ")")
            }
        }
    }

    Flow {
        width: parent.width
        spacing: Theme.spaceSm
        Repeater {
            model: root.swatches
            delegate: Item {
                id: swatch
                required property var modelData
                readonly property bool selected: root.currentHex === String(modelData.hex).toUpperCase()
                property bool settingsNavItem: true
                property string settingsNavRole: "control"
                width: 34
                height: 34
                activeFocusOnTab: true
                Accessible.role: Accessible.Button
                Accessible.name: modelData.label + " " + modelData.hex
                Accessible.selected: selected
                Accessible.onPressAction: root.applyHex(modelData.hex)
                Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                Keys.onReturnPressed: root.applyHex(modelData.hex)
                Keys.onSpacePressed: root.applyHex(modelData.hex)
                scale: swatchHover.hovered ? 1 + Theme.controlHoverScaleDelta : 1.0
                Behavior on scale { NumberAnimation { duration: HAnimation.fast; easing.type: Easing.OutCubic } }

                Rectangle {
                    anchors.fill: parent
                    radius: width / 2
                    color: "transparent"
                    border.width: swatch.selected || swatch.activeFocus ? 2 : 0
                    border.color: swatch.selected ? Theme.fg : Theme.accent
                }
                Rectangle {
                    anchors.centerIn: parent
                    width: 24
                    height: 24
                    radius: width / 2
                    color: swatch.modelData.hex
                    border.width: 1
                    border.color: Qt.alpha(Theme.fg, 0.3)
                }
                Text {
                    anchors.centerIn: parent
                    visible: swatch.selected
                    text: UiCatalog.icons.check
                    color: root.contrastColor(swatch.modelData.hex)
                    font.family: Theme.iconFontFamily
                    font.pixelSize: Math.max(10, Theme.fontSize - 2)
                }
                HoverHandler { id: swatchHover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: root.applyHex(swatch.modelData.hex) }
                SettingsTooltip { target: swatch; active: swatchHover.hovered || swatch.activeFocus; text: swatch.modelData.label + " (" + swatch.modelData.hex + ")" }
            }
        }
    }

    Row {
        width: parent.width
        spacing: Theme.spaceSm
        Rectangle {
            width: Theme.comfortableControlHeight
            height: Theme.comfortableControlHeight
            radius: Theme.radius
            color: /^#[0-9a-fA-F]{6}$/.test(hexField.text.trim()) ? hexField.text.trim() : Theme.accent
            border.width: 1
            border.color: Qt.alpha(Theme.fg, 0.3)
        }
        TextField {
            id: hexField
            ContextMenu.menu: null
            property bool settingsNavItem: true
            property string settingsNavRole: "input"
            width: Math.min(180, Math.max(110, parent.width - Theme.comfortableControlHeight - 92 - 140 - parent.spacing * 3))
            height: Theme.comfortableControlHeight
            verticalAlignment: TextInput.AlignVCenter
            leftPadding: Theme.spaceMd
            rightPadding: Theme.spaceMd
            text: root.currentHex
            placeholderText: "#7288AE"
            selectByMouse: true
            color: Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize - 1
            Accessible.name: "Custom accent hex color"
            Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
            background: Rectangle {
                radius: Theme.radius
                color: Theme.hoverMuted
                border.width: hexField.activeFocus ? 1 : 0
                border.color: Theme.accent
            }
            onAccepted: root.applyHex(text)
            Connections {
                target: Theme
                function onAccentSeedChanged() {
                    if (!hexField.activeFocus) hexField.text = root.currentHex
                }
            }
        }
        SettingsActionButton {
            width: 84
            height: Theme.comfortableControlHeight
            text: "Apply"
            fontSize: Math.max(10, Theme.fontSize - 1)
            enabled: !root.busy && /^#[0-9a-fA-F]{6}$/.test(hexField.text.trim())
            activeFocusOnTab: true
            focused: activeFocus
            Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
            onClicked: root.applyHex(hexField.text)
            Keys.onReturnPressed: clicked()
            Keys.onSpacePressed: clicked()
        }
        SettingsActionButton {
            width: 140
            height: Theme.comfortableControlHeight
            icon: UiCatalog.icons.eyedropper
            text: "Pick color"
            fontSize: Math.max(10, Theme.fontSize - 1)
            enabled: !root.busy
            activeFocusOnTab: true
            focused: activeFocus
            Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
            onClicked: root.launchPicker()
            Keys.onReturnPressed: clicked()
            Keys.onSpacePressed: clicked()
        }
    }

    Text {
        visible: root.errorMessage.length > 0
        width: parent.width
        text: root.errorMessage
        color: Theme.danger
        font.family: Theme.fontFamily
        font.pixelSize: Math.max(10, Theme.fontSize - 2)
        wrapMode: Text.Wrap
    }
}
