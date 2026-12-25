pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../services"
import "../../config/UiCatalog.js" as UiCatalog
import "../ui" as UI

Item {
    id: root
    required property var controller
    required property string screenName
    signal closeRequested()

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Math.max(Theme.spaceLg, Math.round(Math.max(Theme.largeRadius, 24) * 0.7))
        spacing: Theme.spaceMd
        Item {
            Layout.fillWidth: true
            implicitHeight: Math.max(headerTitles.implicitHeight, closeBtn.implicitHeight)
            Column {
                id: headerTitles
                anchors { left: parent.left; right: closeBtn.left; rightMargin: Theme.spaceSm; verticalCenter: parent.verticalCenter }
                spacing: Theme.spaceXs
                Text {
                    width: parent.width
                    elide: Text.ElideRight
                    text: "Desktop Widgets"
                    color: Theme.fg
                    font { family: Theme.fontFamily; pixelSize: Theme.fontLg; bold: true }
                }
                Text {
                    width: parent.width
                    elide: Text.ElideRight
                    text: "Drag onto desktop"
                    color: Theme.fgMuted
                    font { family: Theme.fontFamily; pixelSize: Theme.fontXs }
                }
            }
            UI.Button {
                id: closeBtn
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                width: Theme.compactControlHeight
                height: Theme.compactControlHeight
                icon: UiCatalog.icons.close
                variant: "ghost"
                size: "sm"
                hoverScaleDelta: 0.05
                tooltip: "Close widget drawer"
                onClicked: root.closeRequested()
            }
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Theme.borderSubtle }
        Flickable {
            id: gallery
            objectName: "widget-gallery"
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: width
            contentHeight: entries.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick
            Column {
                id: entries
                width: gallery.width
                spacing: Theme.spaceLg
                Repeater {
                    model: ["clock", "clock_frameless", "clock_only", "calendar", "sticky_note", "audio", "wifi", "bluetooth", "dnd", "power_profile", "logo", "media", "cava", "cava_frameless", "performance", "storage"]
                    delegate: Column {
                        id: entry
                        required property string modelData
                        readonly property var spec: DesktopWidgetService.catalog[modelData]
                        readonly property bool canAdd: DesktopWidgetService.canAddType(root.screenName, modelData)
                        readonly property real rawW: spec.colSpan * root.controller.metrics.cellW
                        readonly property real rawH: spec.rowSpan * root.controller.metrics.cellH
                        readonly property real previewScale: Math.min(1, width / rawW, Math.max(Theme.controlHeight * 3, Math.min(gallery.height * 0.34, Theme.controlHeight * 5)) / rawH)
                        width: entries.width
                        spacing: Theme.spaceSm
                        RowLayout {
                            width: parent.width
                            spacing: Theme.spaceXs
                            Text {
                                Layout.fillWidth: true
                                text: entry.spec.title
                                color: Theme.fg
                                font { family: Theme.fontFamily; pixelSize: Theme.fontMd; weight: Font.DemiBold }
                            }
                            Repeater {
                                model: ["Size " + entry.spec.colSpan + "×" + entry.spec.rowSpan,
                                    "Count " + DesktopWidgetService.countType(root.screenName, entry.modelData) + "/" + entry.spec.maxInstances]
                                delegate: Rectangle {
                                    required property string modelData
                                    implicitWidth: label.implicitWidth + Theme.spaceSm * 2
                                    implicitHeight: label.implicitHeight + Theme.spaceXs * 2
                                    radius: height / 2
                                    color: Qt.alpha(Theme.accent, Theme.isLight ? 0.09 : 0.12)
                                    border.width: 1
                                    border.color: Theme.borderSubtle
                                    Text {
                                        id: label
                                        anchors.centerIn: parent
                                        text: parent.modelData
                                        color: Theme.fgMuted
                                        font { family: Theme.fontFamily; pixelSize: Theme.fontXs }
                                    }
                                }
                            }
                        }
                        Item {
                            width: entry.width
                            height: entry.rawH * entry.previewScale
                            opacity: entry.canAdd ? 1 : Theme.disabledOpacity
                            DesktopWidgetPreview {
                                x: Math.round((parent.width - entry.rawW * entry.previewScale) / 2)
                                enabled: false
                                width: entry.rawW
                                height: entry.rawH
                                scale: entry.previewScale
                                transformOrigin: Item.TopLeft
                                type: entry.modelData
                            }
                            MouseArea {
                                id: dragArea
                                objectName: "widget-drag-" + entry.modelData
                                anchors.fill: parent
                                enabled: entry.canAdd
                                cursorShape: entry.canAdd ? (pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor) : Qt.ForbiddenCursor
                                property point pressPoint: Qt.point(0, 0)
                                property bool dragStarted: false
                                onPressed: mouse => {
                                    pressPoint = mapToItem(root.controller.contentItem, mouse.x, mouse.y)
                                    dragStarted = false
                                    preventStealing = false
                                }
                                onPositionChanged: mouse => {
                                    if (!pressed) return
                                    const point = mapToItem(root.controller.contentItem, mouse.x, mouse.y)
                                    const dx = point.x - pressPoint.x
                                    const dy = point.y - pressPoint.y
                                    if (!dragStarted && (dx < -6 || Math.hypot(dx, dy) > 10)) {
                                        preventStealing = true
                                        dragStarted = root.controller.beginDrawerDrag(entry.modelData, point.x, point.y)
                                    }
                                    if (dragStarted) root.controller.updateDrawerDrag(point.x, point.y)
                                }
                                onReleased: mouse => {
                                    if (dragStarted) {
                                        const point = mapToItem(root.controller.contentItem, mouse.x, mouse.y)
                                        root.controller.updateDrawerDrag(point.x, point.y)
                                        root.controller.finishDrawerDrag(true)
                                    }
                                    dragStarted = false
                                    preventStealing = false
                                }
                                onCanceled: {
                                    if (dragStarted) root.controller.finishDrawerDrag(false)
                                    dragStarted = false
                                    preventStealing = false
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
