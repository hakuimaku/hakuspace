import QtQuick
import "../ui" as UI

UI.Dropdown {
    id: root
    property bool settingsNavItem: true
    property string settingsNavRole: "control"
    property Item settingsNavGroup: null
    property bool showFocusUnderline: false
    property alias triggerCenterTitle: root.centerTitle
    readonly property bool settingsNavOwnsVertical: popupOpen
    readonly property bool settingsNavOwnsHorizontal: popupOpen

    popupObjectName: "settings-choice-popup"
    searchObjectName: "settings-choice-search"
    listObjectName: "settings-choice-list"
    selectionObjectName: "settings-choice-selection"
    optionLabelObjectName: "settings-choice-option-label"
}
