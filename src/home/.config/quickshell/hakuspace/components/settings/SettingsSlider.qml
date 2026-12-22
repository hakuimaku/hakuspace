import QtQuick
import "../../services"
import "../ui" as UI

UI.Slider {
    id: root
    // Arrow targets are independent from compatibility Tab traversal.
    property bool settingsNavItem: true
    property string settingsNavRole: "control"
    property Item settingsNavGroup: null
    property bool audioStyle: false
    compact: audioStyle
    trackHeight: audioStyle ? 18 : 20
    trackColor: audioStyle ? Theme.surface : Theme.hoverMuted
    implicitWidth: 260
    padding: 10
    // Enter separates spatial navigation from native slider adjustment.
    property bool keyboardEditing: false
    readonly property bool settingsNavEditing: keyboardEditing
    Keys.onPressed: event => {
        if (!keyboardEditing && event.modifiers === Qt.NoModifier
                && [Qt.Key_Left, Qt.Key_Right, Qt.Key_Up, Qt.Key_Down, Qt.Key_Home, Qt.Key_End].includes(event.key))
            event.accepted = true
    }
    Keys.onReturnPressed: keyboardEditing = !keyboardEditing
    Keys.onEnterPressed: keyboardEditing = !keyboardEditing
    Keys.onEscapePressed: event => {
        if (keyboardEditing) keyboardEditing = false
        else event.accepted = false
    }
    onActiveFocusChanged: { if (!activeFocus) keyboardEditing = false }
    Accessible.description: keyboardEditing ? "Arrow keys adjust the value. Enter or Escape finishes editing."
        : "Enter edits the value. Arrow keys move focus."
}
