import QtQuick
import "../../services"

SettingsSectionCard {
    id: root
    title: "Window Management"
    objectName: "settings-window-management"
    Component.onCompleted: WindowModeSettings.active = true
    Component.onDestruction: WindowModeSettings.active = false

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
        text: WindowModeSettings.progress || WindowModeSettings.actionError || WindowModeSettings.readError
            || WindowModeSettings.statusMessage
        color: Theme.fgDescription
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
                onClicked: WindowModeSettings.submit(modelData.action)
            }
        }
    }
}
