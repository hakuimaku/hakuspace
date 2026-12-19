import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import "../../services"
import "../motion" as Motion

Item {
    id: root
    required property var windowEntry
    required property var app
    property bool selected: false
    property int generation: 0
    property bool menuOpen: false
    readonly property bool isMinimized: !!(windowEntry && windowEntry.minimized)
    readonly property bool isActive: !!(windowEntry && windowEntry.activated)
    readonly property bool isFullscreen: !!(windowEntry && windowEntry.fullscreen)
    readonly property bool isMaximized: !!(windowEntry && windowEntry.maximized)
    readonly property string workspaceBadge: {
        if (!windowEntry) return ""
        var ws = windowEntry.workspaceName ? String(windowEntry.workspaceName) : ""
        if (!ws) return ""
        return ws.replace(/^special:/, "◇ ")
    }
    readonly property string statusBadge: isMinimized ? "Min" : (isFullscreen ? "Full" : (isMaximized ? "Max" : ""))
    readonly property string appIcon: app && app.icon ? app.icon : "application-x-executable"

    signal hovered()
    signal unhovered()
    signal chosen()
    signal closeRequested()

    width: 232
    height: 168

    Rectangle {
        id: cardFrame
        anchors.fill: parent
        radius: Theme.radius
        color: "transparent"
        border.width: root.isActive || root.selected ? 1.5 : 1
        border.color: root.isActive ? Theme.accent : (root.selected ? Theme.fg : Theme.border)
        opacity: root.isMinimized ? 0.72 : 1.0

        Behavior on border.color {
            ColorAnimation { duration: HAnimation.buttonHoverDuration }
        }
    }

    MouseArea {
        id: cardPointer
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        onEntered: root.hovered()
        onExited: if (!root.menuOpen) root.unhovered()
        onClicked: mouse => {
            if (mouse.button === Qt.LeftButton) {
                if (root.menuOpen) root.menuOpen = false
                else root.chosen()
            } else if (mouse.button === Qt.MiddleButton) {
                root.closeRequested()
            } else if (mouse.button === Qt.RightButton) {
                root.menuOpen = !root.menuOpen
            }
        }
    }

    Column {
        anchors.fill: parent
        anchors.margins: 12
        spacing: 8

        Item {
            width: parent.width
            height: 22

            IconImage {
                id: iconImg
                width: 16
                height: 16
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                source: DockApps.iconSourcesReady && DockApps.iconSources[root.appIcon]
                    ? DockApps.iconSources[root.appIcon]
                    : (root.appIcon.startsWith("/") ? "file://" + root.appIcon : Quickshell.iconPath(root.appIcon))
                backer.cache: false
                visible: status !== Image.Error
            }

            Text {
                anchors.left: iconImg.right
                anchors.leftMargin: 6
                anchors.right: closeBtn.left
                anchors.rightMargin: 4
                anchors.verticalCenter: parent.verticalCenter
                text: (root.windowEntry && root.windowEntry.title) ? root.windowEntry.title : (root.app ? root.app.name : "Window")
                textFormat: Text.PlainText
                color: Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: Math.max(11, Theme.fontSize - 1)
                font.bold: root.isActive
                elide: Text.ElideRight
            }

            Item {
                id: closeBtn
                width: 20
                height: 20
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                opacity: cardPointer.containsMouse || closeMouse.containsMouse || root.selected ? 1.0 : 0.0
                scale: closeMouse.containsMouse ? 1.05 : 1.0

                Behavior on opacity { NumberAnimation { duration: HAnimation.buttonHoverDuration } }
                Behavior on scale { NumberAnimation { duration: HAnimation.buttonHoverDuration } }

                Rectangle {
                    anchors.fill: parent
                    radius: Math.min(width / 2, Theme.radius / 2)
                    color: closeMouse.containsMouse ? Theme.dangerFill : "transparent"
                }

                Text {
                    anchors.centerIn: parent
                    text: "×"
                    color: closeMouse.containsMouse ? Theme.onAccentColor : Theme.fg
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize + 1
                }

                MouseArea {
                    id: closeMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    onEntered: root.hovered()
                    onClicked: mouse => {
                        mouse.accepted = true
                        root.closeRequested()
                    }
                }
            }
        }

        ClippingRectangle {
            id: previewFrame
            width: parent.width
            height: parent.height - 30 - (badgeRow.visible ? 24 : 0)
            radius: Math.max(4, Theme.radius - 4)
            color: Theme.hoverMuted

            Loader {
                id: previewLoader
                anchors.fill: parent
                active: AppBarPreviewService.open && !!DockApps.captureSource(root.windowEntry)
                sourceComponent: previewComponent
            }

            Component {
                id: previewComponent
                ScreencopyView {
                    anchors.centerIn: parent
                    width: sourceSize.width > 0 ? Math.min(parent.width, parent.height * sourceSize.width / Math.max(1, sourceSize.height)) : parent.width
                    height: sourceSize.height > 0 ? Math.min(parent.height, parent.width * sourceSize.height / Math.max(1, sourceSize.width)) : parent.height
                    captureSource: DockApps.captureSource(root.windowEntry)
                    live: false
                    paintCursor: false
                }
            }

            Connections {
                target: root
                function onGenerationChanged() {
                    if (previewLoader.item && previewLoader.item.hasContent) previewLoader.item.captureFrame()
                }
            }

            Image {
                anchors.centerIn: parent
                width: Math.min(40, parent.width * 0.35)
                height: width
                sourceSize: Qt.size(Math.max(1, Math.ceil(width * 2)), Math.max(1, Math.ceil(height * 2)))
                source: Quickshell.iconPath(root.appIcon, "application-x-executable")
                fillMode: Image.PreserveAspectFit
                visible: !(previewLoader.item && previewLoader.item.hasContent)
            }

            Rectangle {
                id: cardMenu
                visible: root.menuOpen
                anchors.fill: parent
                anchors.margins: 4
                radius: Math.max(4, Theme.radius - 4)
                color: Theme.surface
                border.width: 1
                border.color: Theme.border
                z: 10

                Column {
                    anchors.centerIn: parent
                    width: parent.width - 12
                    spacing: 4

                    Motion.MorphButton {
                        width: parent.width
                        height: 24
                        radius: Math.max(4, Theme.radius - 4)
                        idleColor: Theme.surface
                        hoverColor: Theme.surfaceHi
                        foregroundColor: Theme.fg
                        hoverForegroundColor: Theme.onAccentColor
                        onClicked: {
                            root.menuOpen = false
                            root.chosen()
                        }
                        Text {
                            anchors.centerIn: parent
                            text: "Focus"
                            color: parent.foreground
                            font.family: Theme.fontFamily
                            font.pixelSize: Math.max(11, Theme.fontSize - 1)
                        }
                    }

                    Motion.MorphButton {
                        width: parent.width
                        height: 24
                        visible: root.isMinimized || DockApps.canMinimize(root.windowEntry)
                        radius: Math.max(4, Theme.radius - 4)
                        idleColor: Theme.surface
                        hoverColor: Theme.surfaceHi
                        foregroundColor: Theme.fg
                        hoverForegroundColor: Theme.onAccentColor
                        onClicked: {
                            root.menuOpen = false
                            DockApps.toggleMinimizeWindow(root.windowEntry)
                            AppBarPreviewService.dismiss(true)
                        }
                        Text {
                            anchors.centerIn: parent
                            text: root.isMinimized ? "Restore" : "Minimize"
                            color: parent.foreground
                            font.family: Theme.fontFamily
                            font.pixelSize: Math.max(11, Theme.fontSize - 1)
                        }
                    }

                    Motion.MorphButton {
                        width: parent.width
                        height: 24
                        radius: Math.max(4, Theme.radius - 4)
                        idleColor: Theme.surface
                        hoverColor: Theme.dangerFill
                        foregroundColor: Theme.fg
                        hoverForegroundColor: Theme.onAccentColor
                        onClicked: {
                            root.menuOpen = false
                            root.closeRequested()
                        }
                        Text {
                            anchors.centerIn: parent
                            text: "Close"
                            color: parent.foreground
                            font.family: Theme.fontFamily
                            font.pixelSize: Math.max(11, Theme.fontSize - 1)
                        }
                    }
                }
            }
        }

        Row {
            id: badgeRow
            spacing: 6
            height: 16
            visible: root.statusBadge.length > 0 || root.workspaceBadge.length > 0

            Rectangle {
                visible: root.statusBadge.length > 0
                height: 16
                width: statusLbl.implicitWidth + 10
                radius: 4
                color: root.isMinimized ? Theme.hoverMuted : Theme.surfaceHi

                Text {
                    id: statusLbl
                    anchors.centerIn: parent
                    text: root.statusBadge
                    textFormat: Text.PlainText
                    color: root.isMinimized ? Theme.fg : Theme.onAccentColor
                    font.family: Theme.fontFamily
                    font.pixelSize: 9
                }
            }

            Rectangle {
                visible: root.workspaceBadge.length > 0
                height: 16
                width: wsLbl.implicitWidth + 10
                radius: 4
                color: Theme.hoverMuted

                Text {
                    id: wsLbl
                    anchors.centerIn: parent
                    text: root.workspaceBadge
                    textFormat: Text.PlainText
                    color: Theme.fg
                    font.family: Theme.fontFamily
                    font.pixelSize: 9
                }
            }
        }
    }

    Accessible.role: Accessible.Button
    Accessible.name: (app ? app.name : "Window") + ": " + ((windowEntry && windowEntry.title) ? windowEntry.title : "")
    Accessible.onPressAction: chosen()
}
