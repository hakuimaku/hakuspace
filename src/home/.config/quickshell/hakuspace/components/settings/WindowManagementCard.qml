import QtQuick
import QtQuick.Dialogs
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"

SettingsSectionCard {
    id: root
    title: "Window Management"
    objectName: "settings-window-management"
    property Item shortcutTarget: null
    property bool confirmDelete: false
    Component.onCompleted: WindowModeSettings.acquire("settings-wm")
    Component.onDestruction: WindowModeSettings.release("settings-wm")

    Text {
        width: parent.width
        text: "Effective mode: " + ({floating: "Floating", tiling: "Tiling", unknown: "Unverified"})[WindowModeSettings.displayedMode]
        color: Theme.fg
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSize
        Accessible.name: text
    }
    Text {
        width: parent.width
        text: "Titlebar plugin: " + (WindowModeSettings.snapshot && !WindowModeSettings.snapshot.busy
            ? WindowModeSettings.snapshot.prepared ? "Prepared for this Hyprland version" : "Not ready"
            : "Unverified")
        color: Theme.fgDescription
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSize
        Accessible.name: text
    }
    Text {
        width: parent.width
        visible: text !== ""
        text: root.confirmDelete
            ? "Switch back to Tiling, unload Hyprbar, and delete the prepared plugin to disable this feature?"
            : WindowModeSettings.progress || WindowModeSettings.actionError || WindowModeSettings.readError
                || WindowModeSettings.statusMessage
        color: root.confirmDelete || WindowModeSettings.actionError || WindowModeSettings.readError
            ? Theme.danger : Theme.fgDescription
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSize
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        Accessible.name: text
    }
    Flow {
        id: actions
        width: parent.width
        spacing: Theme.spaceSm
        Repeater {
            model: [
                {action: "tiling", label: "Tiling", enabled: WindowModeSettings.canTiling},
                {action: "floating", label: "Floating", enabled: WindowModeSettings.canFloating},
                {action: "check", label: "Check", enabled: WindowModeSettings.canCheck},
                {action: "recover", label: "Recover", enabled: WindowModeSettings.canRecover}
            ]
            delegate: SettingsActionButton {
                required property var modelData
                objectName: "window-mode-" + modelData.action
                settingsNavGroup: actions
                text: modelData.label
                width: Math.max(78, text.length * Theme.fontSize * 0.72 + Theme.spaceLg)
                height: 38
                enabled: modelData.enabled
                selected: modelData.action === WindowModeSettings.displayedMode
                activeFocusOnTab: true
                focused: activeFocus
                Keys.onReturnPressed: clicked()
                Keys.onSpacePressed: clicked()
                onClicked: {
                    root.confirmDelete = false
                    WindowModeSettings.submit(modelData.action)
                }
            }
        }
    }
    Row {
        id: hyprbarToggleRow
        width: parent.width
        spacing: Theme.spaceSm
        Column {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, parent.width - hyprbarToggle.width - parent.spacing)
            spacing: Theme.spaceXs
            Text {
                width: parent.width
                text: "Show Hyprbar"
                color: Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize
                font.weight: Font.Medium
                wrapMode: Text.Wrap
            }
            Text {
                width: parent.width
                text: WindowModeSettings.effective !== "floating"
                    ? "Switch to Floating mode to show or hide window titlebars. Tip: Press SUPER + SHIFT + W to toggle Hyprbar."
                    : "Show or hide window titlebars in Floating mode. Tip: Press SUPER + SHIFT + W anytime to hide or show Hyprbar."
                color: Theme.fgDescription
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize - 1
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
            }
        }
        SettingsSwitch {
            id: hyprbarToggle
            objectName: "window-mode-hyprbar-toggle"
            anchors.verticalCenter: parent.verticalCenter
            Accessible.name: "Show Hyprbar"
            checked: WindowModeSettings.barsEnabled
            enabled: WindowModeSettings.canToggleBars
            shortcutTarget: root.shortcutTarget
            onToggled: value => {
                root.confirmDelete = false
                WindowModeSettings.setBarsVisible(value)
            }
        }
    }
    Flow {
        id: pluginActions
        width: parent.width
        spacing: Theme.spaceSm
        SettingsActionButton {
            id: updatePluginBtn
            objectName: "window-mode-update-plugin"
            settingsNavGroup: pluginActions
            icon: UiCatalog.icons.refresh
            text: "Update Hyprbar"
            width: Math.max(140, implicitWidth + Theme.spaceMd)
            height: 38
            enabled: WindowModeSettings.canPrepare
            activeFocusOnTab: true
            focused: activeFocus
            Keys.onReturnPressed: clicked()
            Keys.onSpacePressed: clicked()
            onClicked: {
                root.confirmDelete = false
                pluginDialog.lease = UiState.beginNativeDialog("settings")
                pluginDialog.open()
            }
        }
        SettingsActionButton {
            id: deletePluginBtn
            objectName: "window-mode-delete-plugin"
            settingsNavGroup: pluginActions
            icon: UiCatalog.icons.trash
            text: root.confirmDelete ? "Confirm delete Hyprbar" : "Delete Hyprbar"
            variant: root.confirmDelete ? "danger" : "tonal"
            idleColor: variant === "danger" ? Theme.dangerFill : Theme.surfaceQuiet
            width: Math.max(140, implicitWidth + Theme.spaceMd)
            height: 38
            enabled: WindowModeSettings.canDeleteHyprbar
            activeFocusOnTab: true
            focused: activeFocus
            Keys.onReturnPressed: clicked()
            Keys.onSpacePressed: clicked()
            onClicked: {
                if (root.confirmDelete) WindowModeSettings.deleteHyprbar()
                root.confirmDelete = !root.confirmDelete
            }
        }
    }
    FileDialog {
        id: pluginDialog
        property int lease: 0
        title: "Select Hyprbar plugin (titlebars.so)"
        nameFilters: ["Hyprbar plugin (*.so)", "All files (*)"]
        onAccepted: {
            const raw = String(selectedFile || "")
            const localPath = raw.startsWith("file://") ? decodeURIComponent(raw.substring(7)) : raw
            UiState.endNativeDialog(lease)
            lease = 0
            if (localPath) WindowModeSettings.prepareArtifact(localPath)
        }
        onRejected: {
            UiState.endNativeDialog(lease)
            lease = 0
        }
        Component.onDestruction: if (lease > 0) UiState.endNativeDialog(lease)
    }
}
