import QtQuick
import "../ui" as UI

UI.Switch {
    id: root
    property bool settingsNavItem: true
    property string settingsNavRole: "control"
    onActiveFocusChanged: if (activeFocus) controlItem.forceActiveFocus()
}
