import QtQuick
import "../../../services"

Item {
    id: root
    property bool previewMode: false
    property bool hiddenByFullscreen: false
    readonly property bool motionEnabled: !previewMode && !hiddenByFullscreen
    property var controller: null
    property string screenName: ""
    property string widgetId: ""
    property var widgetConfig: ({})
    property bool ready: false
    property bool dirty: false
    readonly property bool editing: titleInput.activeFocus || bodyInput.activeFocus

    function syncConfig() {
        if (!ready)
            return;
        if (previewMode) {
            titleInput.text = "Quick Note";
            bodyInput.text = "Make room for a fresh idea.\nA few thoughts for today.";
            return;
        }
        if (editing || dirty)
            return;
        titleInput.text = widgetConfig.title || "";
        bodyInput.text = widgetConfig.text || "";
    }
    function changed() {
        if (!ready || previewMode)
            return;
        dirty = true;
        saveTimer.restart();
    }
    function save() {
        if (previewMode || !dirty)
            return;
        const monitor = DesktopWidgetService.monitors[screenName];
        if (!monitor || !(monitor.requestedWidgets || {})[widgetId]) {
            dirty = false;
            return;
        }
        DesktopWidgetService.updateWidgetConfig(screenName, widgetId, {
            title: titleInput.text,
            text: bodyInput.text
        });
        dirty = false;
    }
    function notifyEditingFocus() {
        if (previewMode || !controller)
            return;
        if (editing)
            controller.editingWidgetId = widgetId;
        else
            Qt.callLater(function () {
                if (!root.editing && root.controller && root.controller.editingWidgetId === root.widgetId)
                    root.controller.editingWidgetId = "";
            });
    }
    onEditingChanged: notifyEditingFocus()
    onWidgetConfigChanged: syncConfig()
    onPreviewModeChanged: {
        saveTimer.stop();
        syncConfig();
    }
    Component.onCompleted: {
        ready = true;
        syncConfig();
    }
    // Flush edits when disabling the surface; removed notes must never be recreated.
    Component.onDestruction: save()
    Timer {
        id: saveTimer
        interval: 350
        onTriggered: root.save()
    }
    Connections {
        target: root.previewMode ? null : root.controller
        function onEditingWidgetIdChanged() {
            if (root.controller.editingWidgetId !== root.widgetId) {
                titleInput.focus = false;
                bodyInput.focus = false;
                root.save();
            }
        }
    }
    Keys.onEscapePressed: event => {
        if (!root.previewMode) {
            titleInput.focus = false;
            bodyInput.focus = false;
            root.save();
            if (root.controller)
                root.controller.endEditing();
            event.accepted = true;
        }
    }
    Rectangle {
        id: headerTone
        width: parent.width
        height: Theme.fontLg + Theme.spaceSm
        radius: height / 2
        color: Qt.alpha(Theme.accent, Theme.isLight ? 0.12 : 0.16)
    }
    Rectangle {
        id: marker
        x: Theme.spaceSm
        y: Theme.spaceXs
        width: 3
        height: Theme.fontLg
        radius: width / 2
        color: Theme.accent
        opacity: root.editing ? 1 : 0.65
        Behavior on opacity {
            enabled: root.motionEnabled
            NumberAnimation {
                duration: HAnimation.fast
            }
        }
    }
    TextInput {
        id: titleInput
        anchors {
            left: marker.right
            right: parent.right
            top: parent.top
            leftMargin: Theme.spaceSm
            rightMargin: Theme.spaceSm
            topMargin: Theme.spaceXs
        }
        height: Theme.fontLg + Theme.spaceXs
        color: Theme.fg
        selectionColor: Theme.accent
        selectedTextColor: Theme.onAccentColor
        font {
            family: Theme.fontFamily
            pixelSize: Theme.fontMd
            weight: Font.Bold
        }
        clip: true
        enabled: !root.previewMode
        readOnly: root.previewMode
        selectByMouse: !root.previewMode
        activeFocusOnPress: !root.previewMode
        onTextEdited: root.changed()
        Accessible.name: "Note title"
        Text {
            anchors.fill: parent
            opacity: !titleInput.text && !titleInput.activeFocus ? 1 : 0
            Behavior on opacity {
                enabled: root.motionEnabled
                NumberAnimation {
                    duration: HAnimation.fast
                }
            }
            text: "Note"
            color: Theme.fgMuted
            font: titleInput.font
        }
    }
    Rectangle {
        anchors {
            left: titleInput.left
            right: titleInput.right
            top: titleInput.bottom
        }
        height: 1
        color: root.editing ? Theme.accent : Theme.borderSubtle
        Behavior on color {
            enabled: root.motionEnabled
            ColorAnimation {
                duration: HAnimation.fast
            }
        }
        Rectangle {
            width: root.editing ? parent.width : 0
            height: parent.height
            color: Theme.accent
            Behavior on width {
                enabled: root.motionEnabled
                NumberAnimation {
                    duration: HAnimation.fast
                    easing.type: Easing.OutCubic
                }
            }
        }
    }
    Rectangle {
        id: bodyTone
        anchors {
            left: parent.left
            right: parent.right
            top: headerTone.bottom
            bottom: parent.bottom
            topMargin: Theme.spaceSm
        }
        color: Qt.alpha(Theme.accent, Theme.isLight ? 0.05 : 0.07)
        radius: Theme.radius
    }
    Flickable {
        id: scroll
        anchors.fill: bodyTone
        anchors.margins: Theme.spaceSm
        clip: true
        contentWidth: width
        contentHeight: Math.max(height, bodyInput.contentHeight)
        boundsBehavior: Flickable.StopAtBounds
        interactive: !root.previewMode
        function revealCursor() {
            const rect = bodyInput.cursorRectangle;
            if (rect.y < contentY)
                contentY = rect.y;
            else if (rect.y + rect.height > contentY + height)
                contentY = rect.y + rect.height - height;
        }
        TextEdit {
            id: bodyInput
            width: scroll.width
            height: Math.max(scroll.height, contentHeight)
            wrapMode: TextEdit.Wrap
            textFormat: TextEdit.PlainText
            color: root.previewMode ? Theme.fgMuted : Theme.fg
            selectionColor: Theme.accent
            selectedTextColor: Theme.onAccentColor
            font {
                family: Theme.fontFamily
                pixelSize: Theme.fontSm
            }
            enabled: !root.previewMode
            readOnly: root.previewMode
            selectByMouse: !root.previewMode
            activeFocusOnPress: !root.previewMode
            onTextChanged: if (activeFocus)
                root.changed()
            onCursorRectangleChanged: scroll.revealCursor()
            Accessible.name: "Note text"
        }
        Text {
            opacity: !bodyInput.text ? 1 : 0
            Behavior on opacity {
                enabled: root.motionEnabled
                NumberAnimation {
                    duration: HAnimation.fast
                }
            }
            text: "Write a note..."
            color: Theme.fgMuted
            font: bodyInput.font
        }
    }
}
