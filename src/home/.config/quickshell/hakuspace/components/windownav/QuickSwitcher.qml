import QtQuick
import Quickshell
import Quickshell.Widgets
import "../../services"
import "../motion" as Motion
import "WindowNavigatorGeometry.js" as Geometry

Item {
    id: root
    required property real reveal
    required property bool pointerNavigation
    readonly property real containerPad: 20
    readonly property real cardSpacing: Theme.gap + 10
    readonly property real maxContainerWidth: Math.max(320, Math.min(root.width * 0.84, root.width - 2 * (Theme.pad + 24)))
    readonly property real maxContainerHeight: Math.max(240, Math.min(root.height * 0.78, root.height - 2 * (Theme.pad + 24)))
    readonly property var layoutData: Geometry.switcherLayout(
        Math.max(0, maxContainerWidth - containerPad * 2),
        Math.max(0, maxContainerHeight - containerPad * 2),
        WindowNavigator.sessionWindows.length,
        cardSpacing
    )
    opacity: reveal

    function navigate(key) {
        var direction = key === Qt.Key_Left ? "left" : key === Qt.Key_Right ? "right"
            : key === Qt.Key_Up ? "up" : key === Qt.Key_Down ? "down" : ""
        if (direction)
            WindowNavigator.select(Geometry.neighbor(root.layoutData.cards, WindowNavigator.selectedIndex, direction))
    }

    Rectangle {
        id: ribbon
        anchors.centerIn: parent
        width: Math.min(root.maxContainerWidth, root.layoutData.contentWidth + root.containerPad * 2)
        height: Math.min(root.maxContainerHeight, root.layoutData.contentHeight + root.containerPad * 2)
        radius: Theme.largeRadius + 6
        color: Theme.surface
        border.width: 1
        border.color: Theme.border
        clip: true

        Flickable {
            id: viewport
            anchors { fill: parent; margins: root.containerPad }
            contentWidth: root.layoutData.contentWidth
            contentHeight: root.layoutData.contentHeight
            interactive: false
            clip: true
            // Keep the selected thumbnail centered vertically when the grid overflows.
            contentY: {
                var item = tiles.itemAt(WindowNavigator.selectedIndex)
                return item ? Math.max(0, Math.min(contentHeight - height, item.y + item.height / 2 - height / 2)) : 0
            }
            Behavior on contentY {
                NumberAnimation {
                    duration: HAnimation.fast
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: HAnimation.shellCurve
                }
            }

            Item {
                id: pillLayer
                width: root.layoutData.contentWidth
                height: root.layoutData.contentHeight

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

                Repeater {
                    id: tiles
                    model: WindowNavigator.sessionWindows.length
                    delegate: Rectangle {
                        id: tile
                        required property int index
                        readonly property var modelData: WindowNavigator.sessionWindows[index]
                        readonly property var bounds: root.layoutData.cards[index] || ({x: 0, y: 0, width: root.layoutData.cardWidth, height: root.layoutData.cardHeight})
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
                        x: bounds.x
                        y: bounds.y
                        width: bounds.width
                        height: bounds.height
                        radius: Theme.largeRadius
                        color: "transparent"
                        border.width: selected ? 2 : 1
                        border.color: selected ? Theme.accent : (modelData.urgent ? Theme.dangerFill : Theme.border)
                        clip: true
                        z: 1

                        Behavior on border.color {
                            ColorAnimation { duration: HAnimation.fast }
                        }

                        Column {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 8

                            Item {
                                width: parent.width
                                height: 28

                                Image {
                                    id: appIcon
                                    sourceSize: Qt.size(Math.max(1, Math.ceil(width * 2)), Math.max(1, Math.ceil(height * 2)))
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 20
                                    height: 20
                                    source: Quickshell.iconPath(tile.modelData.icon, "application-x-executable")
                                    fillMode: Image.PreserveAspectFit
                                }

                                Text {
                                    anchors.left: appIcon.right
                                    anchors.leftMargin: 8
                                    anchors.right: wsChip.visible ? wsChip.left : parent.right
                                    anchors.rightMargin: wsChip.visible ? 8 : 0
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: tile.modelData.title
                                    color: Theme.fg
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Math.max(12, Theme.fontSize - 1)
                                    font.bold: tile.selected
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                }

                                Rectangle {
                                    id: wsChip
                                    visible: tile.chipText.length > 0
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    height: 18
                                    width: Math.min(chipLabel.implicitWidth + 10, parent.width * 0.38)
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
                                        font.pixelSize: 10
                                        elide: Text.ElideRight
                                        textFormat: Text.PlainText
                                    }
                                }
                            }

                            ClippingRectangle {
                                width: parent.width
                                height: Math.max(0, parent.height - 36)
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
