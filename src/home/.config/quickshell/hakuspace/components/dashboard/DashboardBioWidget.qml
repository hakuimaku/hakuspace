import QtQuick
import "../../services"
import "../ui" as UI
import "../editor"

Item {
    id: root

    // Edit the bio and save it on request.
    PlainTextEditor {
        id: editor
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: bottomBar.top
        anchors.bottomMargin: 8
        text: TextStore.bioDraft
        placeholderText: "Write your bio or notes..."

        // Track edits for the existing dirty state.
        onTextEdited: newText => {
            TextStore.setBioDraft(newText)
        }

        // Save the bio when Ctrl+S is pressed.
        onSaveRequested: {
            TextStore.saveBio()
        }
    }

    Item {
        id: bottomBar
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 32

        // Left: Save status indicator
        Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8

            Rectangle {
                width: 7
                height: 7
                radius: 3.5
                anchors.verticalCenter: parent.verticalCenter
                color: TextStore.bioSaving ? Theme.accent
                                           : (TextStore.bioError.length > 0 ? Theme.danger
                                           : (TextStore.bioDirty ? Theme.warning : Theme.success))
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: TextStore.bioSaving ? "Saving…"
                                          : (TextStore.bioError.length > 0 ? "Save failed"
                                          : (TextStore.bioDirty ? "Unsaved changes" : "Saved"))
                font.family: Theme.fontFamily
                font.pixelSize: Math.max(11, Theme.fontSize - 2)
                color: Theme.fgDim
            }
        }

        // Right: Polished Save button (~72x30px)
        Item {
            id: saveButtonHost
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: 72
            height: 30

            UI.Button {
                id: saveButton
                anchors.fill: parent
                readonly property bool canSave: TextStore.bioDirty && !TextStore.bioSaving
                variant: "accent"
                size: "sm"
                radius: 6
                enabled: canSave
                text: TextStore.bioSaving ? "Saving…" : (TextStore.bioDirty ? "Save" : "Saved")
                fontSize: Math.max(12, Theme.fontSize - 1)
                fontWeight: Font.Bold
                disabledColor: Theme.hoverMuted
                disabledForegroundColor: Theme.fgDim
                onClicked: TextStore.saveBio()
            }

            UI.Tooltip {
                target: saveButtonHost
                text: "Save bio (Ctrl+S)"
                active: saveButton.hovered && saveButton.canSave
                x: saveButtonHost.width - width
                y: -height - Theme.floatingTooltipOffset
            }
        }
    }
}
