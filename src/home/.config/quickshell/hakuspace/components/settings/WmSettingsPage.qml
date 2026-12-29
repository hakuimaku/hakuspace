import QtQuick
import "../../services"

SettingsCategoryPage {
    id: root
    category: "WM"
    excludedGroups: WindowModeSettings.supported && WindowModeSettings.installed ? [] : ["Hyprbar Appearance"]
    leadingContent: Component {
        Column {
            width: parent ? parent.width : 0
            spacing: Theme.sectionGap
            Loader {
                width: parent.width
                active: WindowModeSettings.supported && root.visible
                visible: active
                sourceComponent: WindowManagementCard { shortcutTarget: root.shortcutTarget }
            }
            SettingsSectionCard {
                width: parent.width
                visible: !WindowModeSettings.supported
                title: "Window Management"
                Text {
                    width: parent.width
                    text: "Window mode settings are currently available on Hyprland."
                    color: Theme.fgDescription
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 1
                    wrapMode: Text.Wrap
                }
            }
        }
    }
}
