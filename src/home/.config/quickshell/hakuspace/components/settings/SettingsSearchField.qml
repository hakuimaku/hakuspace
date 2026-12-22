import QtQuick
import "../ui" as UI

UI.SearchField {
    id: root
    property bool settingsNavItem: true
    property string settingsNavRole: "input"
    placeholderText: "Search settings…"
    accessibleName: "Search settings"
    clearOnEscape: false
    onActiveFocusChanged: if (activeFocus) inputItem.forceActiveFocus()
}
