import QtQuick
import QtQuick.Controls
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"
import "../motion" as Motion
import "../../config/SettingsCatalog.js" as Catalog

Rectangle {
    id: root
    // One rail owns all primary Settings navigation.
    property string selected: "Look"
    readonly property var categories: Catalog.categories
    readonly property bool popupOpen: false
    signal selectedRequested(string category)
    color: Qt.tint(Theme.surface, Qt.alpha(Theme.hoverMuted, 0.13))
    clip: true
    Flickable {
        id: scroll
        anchors {
            fill: parent
            leftMargin: Theme.spaceMd
            rightMargin: Theme.spaceSm
            topMargin: Theme.spaceMd
            bottomMargin: Theme.spaceLg
        }
        contentWidth: width
        contentHeight: body.implicitHeight + Theme.spaceXl
        interactive: false
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        property real wheelTargetY: 0
        ScrollBar.vertical: Motion.HScrollBar {
            id: sidebarScrollBar
            onPressedChanged: if (pressed) scrollAnim.stop()
        }
        NumberAnimation {
            id: scrollAnim
            target: scroll
            property: "contentY"
            duration: HAnimation.normal
            easing.type: Easing.BezierSpline
            easing.bezierCurve: HAnimation.shellCurve
        }
        // Smooth wheel scrolling without Flickable kinetic deceleration swallowing the first click.
        WheelHandler {
            target: null
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => {
                const maxY = Math.max(0, scroll.contentHeight - scroll.height)
                if (maxY <= 0) {
                    event.accepted = false
                    return
                }
                const usePixelDelta = event.pixelDelta.y !== 0
                    && ((event.device && event.device.pointerType === PointerDevice.TouchPad) || event.angleDelta.y === 0)
                if (usePixelDelta) {
                    scrollAnim.stop()
                    scroll.contentY = Math.max(0, Math.min(maxY, scroll.contentY - event.pixelDelta.y))
                    scroll.wheelTargetY = scroll.contentY
                } else {
                    const baseY = scrollAnim.running ? scroll.wheelTargetY : scroll.contentY
                    const nextY = Math.max(0, Math.min(maxY, baseY - (event.angleDelta.y / 120) * 72))
                    scroll.wheelTargetY = nextY
                    scrollAnim.from = scroll.contentY
                    scrollAnim.to = nextY
                    scrollAnim.restart()
                }
                event.accepted = true
            }
        }
        // One moving surface morphs between the selected category rows.
        Motion.SelectionPill {
            id: selectionPill
            objectName: "settings-sidebar-selection"
            parent: scroll.contentItem
            coordinateSpace: scroll.contentItem
            z: 0
        }
        Column {
            id: body
            z: 1
            onPositioningComplete: selectionPill.syncTarget(true)
            onWidthChanged: selectionPill.syncTarget(true)
            width: Math.max(0, scroll.width - sidebarScrollBar.reservedGutter)
            spacing: Theme.spaceXs
            Repeater {
                model: Catalog.categoryGroups
                delegate: Column {
                    id: groupCol
                    required property var modelData
                    required property int index
                    width: body.width
                    spacing: Theme.spaceXs
                    topPadding: index === 0 ? 2 : Theme.spaceMd
                    bottomPadding: 2
                    Text {
                        x: Theme.spaceMd
                        width: Math.max(0, parent.width - x * 2)
                        text: groupCol.modelData.label.toUpperCase()
                        color: Theme.fgMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Math.max(9, Theme.fontSize - 3)
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.8
                    }
                    Repeater {
                        model: groupCol.modelData.items
                        delegate: SettingsActionButton {
                            id: categoryButton
                            required property string modelData
                            objectName: "settings-category-" + modelData
                            settingsNavRole: "sidebar"
                            width: groupCol.width
                            height: Math.max(42, caption.implicitHeight + Theme.spaceMd)
                            // Separate icon and caption metrics keep wrapped categories aligned.
                            Text {
                                id: icon
                                objectName: "settings-sidebar-icon"
                                anchors { left: parent.left; leftMargin: Theme.spaceLg; verticalCenter: parent.verticalCenter }
                                width: 24
                                horizontalAlignment: Text.AlignHCenter
                                text: ({"Wi-Fi": UiCatalog.icons.wifi, Bluetooth: UiCatalog.icons.bluetooth, Sound: UiCatalog.icons.volumeHigh, Display: UiCatalog.icons.display, Look: UiCatalog.icons.palette, Ecosystem: UiCatalog.icons.colorMode, Shell: UiCatalog.icons.terminal, WM: UiCatalog.icons.window, Agent: UiCatalog.icons.agent, Wallpaper: UiCatalog.icons.wallpaper, "Power & Session": UiCatalog.icons.power, Capture: UiCatalog.icons.camera, Shortcuts: UiCatalog.icons.keyboard, Advanced: UiCatalog.icons.settings, About: UiCatalog.icons.info})[categoryButton.modelData]
                                color: categoryButton.foreground
                                font.family: Theme.iconFontFamily; font.pixelSize: Theme.fontSize + 7
                            }
                            Text {
                                id: caption
                                objectName: "settings-sidebar-caption"
                                anchors { left: icon.right; right: parent.right; leftMargin: Theme.spaceMd; rightMargin: Theme.spaceLg; verticalCenter: parent.verticalCenter }
                                text: categoryButton.modelData
                                color: categoryButton.foreground
                                font.family: Theme.fontFamily; font.pixelSize: Theme.fontSize + 1
                                font.weight: categoryButton.selected ? Font.DemiBold : Font.Medium
                                wrapMode: Text.Wrap
                            }
                            Rectangle { anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter } width: 5; height: 5; radius: 3; color: Theme.accent; visible: SettingsCoordinator.categoryStatus(modelData) }
                            selected: root.selected === modelData
                            radius: 12
                            border.width: 0
                            idleColor: "transparent"
                            selectedColor: "transparent"
                            focusColor: "transparent"
                            foregroundColor: Theme.fg
                            selectedForegroundColor: Theme.onAccentColor
                            focusForegroundColor: hoverForegroundColor
                            Component.onCompleted: if (selected) selectionPill.targetItem = this
                            onSelectedChanged: if (selected) selectionPill.targetItem = this
                            activeFocusOnTab: true; focused: activeFocus
                            Accessible.role: Accessible.PageTab
                            Accessible.name: modelData
                            Accessible.selected: selected
                            onPressedChanged: if (pressed) scrollAnim.stop()
                            onClicked: root.selectedRequested(modelData)
                            Keys.onReturnPressed: clicked()
                            Keys.onSpacePressed: clicked()
                        }
                    }
                }
            }
        }
    }
}
