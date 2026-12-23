import QtQuick
import "../../../services"

Item {
    id: root
    required property var controller
    required property string screenName
    required property string widgetId
    property var widgetConfig: ({})
    property bool ready: false
    property bool dirty: false
    readonly property bool editing: titleInput.activeFocus || bodyInput.activeFocus

    function syncConfig() {
        if (!ready || editing || dirty) return
        titleInput.text = widgetConfig.title || ""
        bodyInput.text = widgetConfig.text || ""
    }
    function changed() {
        if (!ready) return
        dirty = true
        saveTimer.restart()
    }
    function save() {
        if (!dirty) return
        const monitor = DesktopWidgetService.monitors[screenName]
        if (!monitor || !(monitor.requestedWidgets || {})[widgetId]) { dirty = false; return }
        DesktopWidgetService.updateWidgetConfig(screenName, widgetId, {title: titleInput.text, text: bodyInput.text})
        dirty = false
    }
    function notifyEditingFocus() {
        if (editing) controller.editingWidgetId = widgetId
        else Qt.callLater(function() {
            if (!root.editing && root.controller.editingWidgetId === root.widgetId) root.controller.editingWidgetId = ""
        })
    }
    onEditingChanged: notifyEditingFocus()
    onWidgetConfigChanged: syncConfig()
    Component.onCompleted: { ready = true; syncConfig() }
    // Flush edits when disabling the surface; removed notes must never be recreated.
    Component.onDestruction: save()
    Timer { id: saveTimer; interval: 350; onTriggered: root.save() }
    Connections {
        target: root.controller
        function onEditingWidgetIdChanged() {
            if (root.controller.editingWidgetId !== root.widgetId) {
                titleInput.focus = false
                bodyInput.focus = false
                root.save()
            }
        }
    }
    Keys.onEscapePressed: event => { root.controller.endEditing(); event.accepted = true }
    Rectangle {
        id: marker
        width: 3; height: Theme.fontLg; radius: width / 2
        color: Theme.accent
    }
    TextInput {
        id: titleInput
        anchors { left: marker.right; right: parent.right; top: parent.top; leftMargin: Theme.spaceSm }
        height: Theme.fontLg + Theme.spaceXs
        color: Theme.fg
        selectionColor: Theme.accent
        selectedTextColor: Theme.onAccentColor
        font { family: Theme.fontFamily; pixelSize: Theme.fontMd; weight: Font.Bold }
        clip: true
        selectByMouse: true
        activeFocusOnPress: true
        onTextEdited: root.changed()
        Accessible.name: "Note title"
        Text {
            anchors.fill: parent
            visible: !titleInput.text && !titleInput.activeFocus
            text: "Note"; color: Theme.fgMuted; font: titleInput.font
        }
    }
    Rectangle {
        anchors { left: titleInput.left; right: titleInput.right; top: titleInput.bottom }
        height: 1
        color: titleInput.activeFocus ? Theme.accent : Theme.borderSubtle
    }
    Flickable {
        id: scroll
        anchors { left: parent.left; right: parent.right; top: titleInput.bottom; bottom: parent.bottom; topMargin: Theme.spaceSm }
        clip: true
        contentWidth: width
        contentHeight: Math.max(height, bodyInput.contentHeight)
        boundsBehavior: Flickable.StopAtBounds
        function revealCursor() {
            const rect = bodyInput.cursorRectangle
            if (rect.y < contentY) contentY = rect.y
            else if (rect.y + rect.height > contentY + height) contentY = rect.y + rect.height - height
        }
        TextEdit {
            id: bodyInput
            width: scroll.width
            height: Math.max(scroll.height, contentHeight)
            wrapMode: TextEdit.Wrap
            textFormat: TextEdit.PlainText
            color: Theme.fg
            selectionColor: Theme.accent
            selectedTextColor: Theme.onAccentColor
            font { family: Theme.fontFamily; pixelSize: Theme.fontSm }
            selectByMouse: true
            activeFocusOnPress: true
            onTextChanged: if (activeFocus) root.changed()
            onCursorRectangleChanged: scroll.revealCursor()
            Accessible.name: "Note text"
        }
        Text {
            visible: !bodyInput.text
            text: "Write a note..."
            color: Theme.fgMuted
            font: bodyInput.font
        }
    }
}
