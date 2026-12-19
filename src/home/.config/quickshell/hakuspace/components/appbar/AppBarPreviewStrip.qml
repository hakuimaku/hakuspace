import QtQuick
import Quickshell
import "../../services"
import "../motion" as Motion

Item {
    id: root
    readonly property var app: AppBarPreviewService.currentApp
    property real maxStripWidth: 960
    readonly property var windows: app && app.windows ? app.windows : []
    readonly property real cardSpacing: 12
    readonly property real desiredWidth: windows.length ? (windows.length * 232 + (windows.length - 1) * cardSpacing) : 0
    implicitWidth: Math.min(Math.max(232, root.maxStripWidth), Math.max(232, desiredWidth))
    implicitHeight: 168

    Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: cardRow.implicitWidth
        contentHeight: 168
        clip: true
        interactive: contentWidth > width
        boundsBehavior: Flickable.StopAtBounds

        Item {
            id: pillLayer
            x: 0
            y: 0
            width: cardRow.implicitWidth
            height: 168

            Motion.SelectionPill {
                id: selectionPill
                coordinateSpace: pillLayer
                targetItem: {
                    var idx = AppBarPreviewService.selectedIndex
                    if (idx < 0 || idx >= cardRepeater.count) return null
                    return cardRepeater.itemAt(idx)
                }
                shown: targetItem !== null
                normalColor: Theme.accent
                opacity: targetItem !== null ? 0.2 : 0
                switchSound: ""
                z: 0
            }

            Row {
                id: cardRow
                spacing: root.cardSpacing
                z: 1

                ScriptModel {
                    id: windowKeys
                    values: root.windows.map(function(win) { return String(DockApps.identity(win)) })
                }

                Repeater {
                    id: cardRepeater
                    model: windowKeys
                    delegate: AppBarWindowCard {
                        id: cardItem
                        required property string modelData
                        required property int index
                        app: root.app
                        windowEntry: root.windows.find(function(w) { return String(DockApps.identity(w)) === cardItem.modelData }) || null
                        visible: !!windowEntry
                        selected: AppBarPreviewService.selectedIndex === index
                        generation: AppBarPreviewService.previewGeneration
                        onHovered: if (cardItem.windowEntry) AppBarPreviewService.hoverCard(cardItem.windowEntry)
                        onUnhovered: if (cardItem.windowEntry) AppBarPreviewService.leaveCard(cardItem.windowEntry)
                        onChosen: if (cardItem.windowEntry) AppBarPreviewService.commitWindow(cardItem.windowEntry)
                        onCloseRequested: if (cardItem.windowEntry) AppBarPreviewService.closeCardWindow(cardItem.windowEntry)
                    }
                }
            }
        }
    }
}
