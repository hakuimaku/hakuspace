import QtQuick
import Quickshell
import "../../services"
import "../ui" as UI

Item {
    id: root

    property real railWidth: 48
    property real railHeight: 0
    property bool pinned: false
    readonly property bool reducedMotion: Quickshell.env("HAKUSPACE_REDUCED_MOTION") === "1"

    signal pinToggled()

    width: railWidth
    height: Math.max(0, railHeight)
    clip: false

    // Name is positioned immediately below the avatar
    Text {
        id: nameText
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.max(0, parent.width - 8)
        horizontalAlignment: Text.AlignHCenter
        text: UserIdentity.displayName
        font.family: Theme.fontFamily
        font.pixelSize: Math.max(12, Theme.fontSize + 1)
        font.weight: Font.Bold
        color: Theme.fg
        elide: Text.ElideRight
    }

    // Rotated "--- The Hikaide ---" subtitle vertically centered in the remaining rail above Pin
    Item {
        id: subtitleContainer
        anchors.top: nameText.bottom
        anchors.bottom: pinBtn.top
        anchors.bottomMargin: 8
        anchors.left: parent.left
        anchors.right: parent.right
        clip: true
        opacity: Math.max(0, Math.min(1, (height - 16) / 32))
        visible: opacity > 0.001

        Item {
            id: verticalTagBox
            anchors.centerIn: parent
            width: 24
            height: Math.min(Math.max(0, parent.height - 8), tagText.implicitWidth + 12)

            Text {
                id: tagText
                anchors.centerIn: parent
                text: UserIdentity.subtitle
                font.family: Theme.fontFamily
                font.pixelSize: Math.max(9, Theme.fontSize - 3)
                font.weight: Font.Medium
                color: Theme.workspaceDot
                rotation: -90
                transformOrigin: Item.Center
            }
        }
    }

    UI.Button {
        id: pinBtn
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 4
        anchors.horizontalCenter: parent.horizontalCenter
        width: 36
        height: 36
        variant: "pill"
        icon: "󰐃"
        iconSize: Theme.iconSm
        selected: root.pinned
        selectedOverridesHover: true
        idleColor: Theme.surfaceSubtle(1.25)
        hoverColor: idleColor
        pressedColor: idleColor
        foregroundColor: Theme.fgDim
        hoverForegroundColor: Theme.fgDim
        reducedMotion: root.reducedMotion
        Accessible.name: root.pinned ? "Unpin dashboard" : "Pin dashboard"
        onHoveredChanged: {
            if (hovered) DashboardTooltip.show(pinBtn, root.pinned ? "Unpin dashboard" : "Pin dashboard", "right")
            else DashboardTooltip.hide(pinBtn)
        }
        onClicked: {
            DashboardTooltip.dismiss()
            root.pinToggled()
        }
    }
}
