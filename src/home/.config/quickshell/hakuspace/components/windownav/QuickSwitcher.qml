import QtQuick
import Quickshell
import Quickshell.Widgets
import "../../services"
import "../motion" as Motion

Item {
    id: root
    required property real reveal
    required property bool pointerNavigation
    readonly property real cardWidth: 224
    readonly property real cardHeight: 176
    readonly property real cardSpacing: Theme.gap + 8
    opacity: reveal

    Rectangle {
        id: ribbon
        anchors.centerIn: parent
        width: Math.min(root.width - 2 * (Theme.pad + 16), row.implicitWidth + 32)
        height: root.cardHeight + 32
        radius: Theme.largeRadius + 6
        color: Theme.surface
        border.width: 1
        border.color: Theme.border
        clip: true

        Flickable {
            id: viewport
            anchors { fill: parent; margins: 16 }
            contentWidth: row.implicitWidth
            contentHeight: height
            interactive: false
            clip: true
            // Follow the selected thumbnail card even when many windows exceed the output width.
            contentX: {
                var item = tiles.itemAt(WindowNavigator.selectedIndex)
                return item ? Math.max(0, Math.min(contentWidth - width, item.x + item.width / 2 - width / 2)) : 0
            }
            Behavior on contentX {
                NumberAnimation {
                    duration: HAnimation.fast
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: HAnimation.shellCurve
                }
            }

            Item {
                id: pillLayer
                width: row.implicitWidth
                height: root.cardHeight

                Motion.SelectionPill {
                    id: selectionPill
                    coordinateSpace: pillLayer
                    targetItem: {
                        var idx = WindowNavigator.selectedIndex
                        if (idx < 0 || idx >= tiles.count) return null
                        return tiles.itemAt(idx)
                    }
                    shown: targetItem !== null
                    normalColor: Theme.accent
                    opacity: targetItem !== null ? 0.2 : 0
                    switchSound: ""
                    z: 0
                }

                Row {
                    id: row
                    spacing: root.cardSpacing
                    z: 1

                    Repeater {
                        id: tiles
                        model: WindowNavigator.sessionWindows.length
                        delegate: Rectangle {
                            id: tile
                            required property int index
                            readonly property var modelData: WindowNavigator.sessionWindows[index]
                            readonly property bool selected: index === WindowNavigator.selectedIndex
                            readonly property string chipText: {
                                var parts = []
                                if (modelData.urgent) parts.push("!")
                                if (modelData.minimized) parts.push("Min")
                                else if (modelData.fullscreen) parts.push("Full")
                                if (modelData.workspaceName)
                                    parts.push(String(modelData.workspaceName).replace(/^special:/, "◇ "))
                                return parts.join(" · ")
                            }
                            width: root.cardWidth
                            height: root.cardHeight
                            radius: Theme.largeRadius
                            color: "transparent"
                            border.width: selected ? 2 : 1
                            border.color: selected ? Theme.accent : (modelData.urgent ? Theme.dangerFill : Theme.border)
                            clip: true

                            Behavior on border.color {
                                ColorAnimation { duration: HAnimation.fast }
                            }

                            Column {
                                anchors.fill: parent
                                anchors.margins: 8
                                spacing: 6

                                Item {
                                    width: parent.width
                                    height: 22

                                    Image {
                                        id: appIcon
                                        sourceSize: Qt.size(Math.max(1, Math.ceil(width * 2)), Math.max(1, Math.ceil(height * 2)))
                                        anchors.left: parent.left
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 18
                                        height: 18
                                        source: Quickshell.iconPath(tile.modelData.icon, "application-x-executable")
                                        fillMode: Image.PreserveAspectFit
                                    }

                                    Text {
                                        anchors.left: appIcon.right
                                        anchors.leftMargin: 6
                                        anchors.right: wsChip.visible ? wsChip.left : parent.right
                                        anchors.rightMargin: wsChip.visible ? 6 : 0
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: tile.modelData.title
                                        color: Theme.fg
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Math.max(11, Theme.fontSize - 1)
                                        font.bold: tile.selected
                                        elide: Text.ElideRight
                                        textFormat: Text.PlainText
                                    }

                                    Rectangle {
                                        id: wsChip
                                        visible: tile.chipText.length > 0
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        height: 16
                                        width: Math.min(chipLabel.implicitWidth + 8, parent.width * 0.38)
                                        radius: 4
                                        color: Theme.hoverMuted

                                        Text {
                                            id: chipLabel
                                            anchors.centerIn: parent
                                            width: parent.width - 8
                                            horizontalAlignment: Text.AlignHCenter
                                            text: tile.chipText
                                            color: Theme.fg
                                            font.family: Theme.fontFamily
                                            font.pixelSize: 9
                                            elide: Text.ElideRight
                                            textFormat: Text.PlainText
                                        }
                                    }
                                }

                                ClippingRectangle {
                                    width: parent.width
                                    height: parent.height - 28
                                    radius: Math.max(4, Theme.largeRadius - 6)
                                    color: Theme.hoverMuted

                                    WindowPreview {
                                        anchors.fill: parent
                                        windowEntry: tile.modelData
                                        generation: WindowNavigator.previewGeneration
                                    }
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                onPositionChanged: if (containsMouse && root.pointerNavigation) WindowNavigator.select(tile.index)
                                onClicked: { WindowNavigator.select(tile.index); WindowNavigator.commit() }
                            }

                            Accessible.role: Accessible.Button
                            Accessible.name: modelData.appName + ": " + modelData.title
                            Accessible.onPressAction: { WindowNavigator.select(index); WindowNavigator.commit() }
                        }
                    }
                }
            }
        }
    }
}
