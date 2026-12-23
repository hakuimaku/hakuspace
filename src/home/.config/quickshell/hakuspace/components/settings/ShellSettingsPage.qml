import QtQuick
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"
import "../../config/SettingsCatalog.js" as Catalog

SettingsCategoryPage {
    id: root
    category: "Shell"
    excludedGroups: ["Layout", "Top Bar"]
    // Keep the layout selector visible while the larger preview scrolls out of the way.
    headerContent: Component {
        ShellLayoutControl {
            width: parent.width
            shortcutTarget: root.shortcutTarget
        }
    }
    trailingContent: Component {
        Item {
            implicitHeight: Theme.controlHeight
            SettingsActionButton {
                text: "Shell Backend"
                icon: UiCatalog.icons.backend
                width: implicitWidth
                height: Theme.controlHeight
                activeFocusOnTab: true
                Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                onClicked: {
                    var screenName = UiState.settingsScreenName
                    UiState.closeSettings()
                    UiState.openActionMenu(screenName, "backend")
                }
            }
        }
    }
    leadingContent: Component { ShellBarPreview { shortcutTarget: root.shortcutTarget; showLayoutControl: false } }
}
