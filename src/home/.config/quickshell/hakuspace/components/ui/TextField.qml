import QtQuick
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"
import "." as UI

Rectangle {
    id: root

    property alias text: input.text
    property string placeholderText: ""
    property string leadingIcon: ""
    property string leadingIconFontFamily: Theme.iconFontFamily
    property bool clearable: false
    property bool clearOnEscape: false
    property bool compact: false
    property bool pill: false
    property bool bordered: false
    property int borderWidth: Theme.controlBorderWidth
    property color borderColor: Theme.borderSubtle
    property color focusBorderColor: Theme.borderFocus
    property alias readOnly: input.readOnly
    property alias echoMode: input.echoMode
    property alias validator: input.validator
    property alias maximumLength: input.maximumLength
    property string accessibleName: placeholderText
    property Item shortcutTarget: null
    readonly property bool inputFocused: input.activeFocus
    readonly property alias inputItem: input

    signal accepted()
    signal nextRequested()
    signal escapeRequested()
    signal cleared()

    function focusInput(selectAllText) {
        input.forceActiveFocus(Qt.ShortcutFocusReason)
        if (selectAllText) input.selectAll()
    }

    implicitHeight: compact ? Theme.controlHeight : Theme.comfortableControlHeight
    height: implicitHeight
    radius: pill ? height / 2 : Theme.radiusMd
    color: Theme.surfaceControl
    border.width: (bordered || input.activeFocus) ? borderWidth : 0
    border.color: input.activeFocus ? focusBorderColor : borderColor
    opacity: enabled ? 1 : Theme.disabledOpacity

    Text {
        id: leadingIconText
        visible: root.leadingIcon.length > 0
        anchors {
            left: parent.left
            leftMargin: root.compact ? Theme.spaceSm : Theme.spaceMd
            verticalCenter: parent.verticalCenter
        }
        text: root.leadingIcon
        color: Theme.fgMuted
        font.family: root.leadingIconFontFamily
        font.pixelSize: root.compact ? Theme.iconSm : Theme.iconMd
    }

    TextInput {
        id: input
        anchors {
            left: leadingIconText.visible ? leadingIconText.right : parent.left
            leftMargin: leadingIconText.visible ? Theme.spaceXs : (root.compact ? Theme.spaceSm : Theme.spaceMd)
            right: clearBtn.visible ? clearBtn.left : parent.right
            rightMargin: clearBtn.visible ? Theme.spaceXs : (root.compact ? Theme.spaceSm : Theme.spaceMd)
            top: parent.top
            bottom: parent.bottom
        }
        verticalAlignment: TextInput.AlignVCenter
        color: Theme.fg
        selectionColor: Theme.accent
        selectedTextColor: Theme.onAccentColor
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSm
        clip: true
        selectByMouse: true
        activeFocusOnTab: root.enabled
        Accessible.name: root.accessibleName
        Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
        onAccepted: root.accepted()
        Keys.onDownPressed: root.nextRequested()
        Keys.onEscapePressed: event => {
            if (text.length > 0) {
                if (root.clearOnEscape) text = ""
                root.escapeRequested()
            } else {
                event.accepted = false
            }
        }

        Text {
            anchors.fill: parent
            verticalAlignment: Text.AlignVCenter
            text: root.placeholderText
            visible: !input.text.length
            color: Theme.fgMuted
            font: input.font
            elide: Text.ElideRight
        }
    }

    UI.Button {
        id: clearBtn
        anchors {
            right: parent.right
            rightMargin: Theme.spaceXs
            verticalCenter: parent.verticalCenter
        }
        width: 24
        height: 24
        size: "sm"
        variant: "ghost"
        icon: UiCatalog.icons.close
        visible: root.clearable && !root.readOnly && input.text.length > 0
        Accessible.name: "Clear text"
        onClicked: {
            input.text = ""
            root.cleared()
            input.forceActiveFocus()
        }
    }
}
