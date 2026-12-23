import QtQuick
import Quickshell
import Quickshell.Widgets
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"
import "../motion" as Motion

Item {
    id: root
    property var menuHandle: null
    property var parentPage: null
    property var nextHandle: null
    property real maxHeight: 144
    property real topPadding: Theme.spaceXs
    property real bottomPadding: Theme.spaceXs
    property real horizontalInset: Theme.spaceXs
    readonly property real rowHeight: Math.max(30, Theme.fontSize * 2.0)
    readonly property real ownHeight: (parentPage ? rowHeight + topPadding : 0) + entries.implicitHeight + topPadding + bottomPadding
    readonly property var leafPage: childLoader.item ? childLoader.item.leafPage : root
    implicitHeight: Math.min(maxHeight, leafPage.ownHeight)

    signal dismissed()

    // Navigates to a child sub-menu page for the selected entry.
    function openChild(entry) {
        nextHandle = entry
        childLoader.active = true
    }

    // Closes the active child sub-menu page and restores current page view.
    function closeChild() {
        childLoader.active = false
        nextHandle = null
    }

    // Resets menu page hierarchy back to the root level.
    function reset() {
        closeChild()
    }

    QsMenuOpener {
        id: opener
        menu: root.menuHandle
    }

    Column {
        anchors.fill: parent
        visible: !childLoader.active

        Item {
            width: parent.width
            height: visible ? root.rowHeight + root.topPadding : 0
            visible: root.parentPage !== null

            Motion.MorphButton {
                id: backButton
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.leftMargin: root.horizontalInset
                anchors.rightMargin: root.horizontalInset
                anchors.topMargin: root.topPadding
                height: root.rowHeight
                radius: Theme.radius
                idleColor: "transparent"
                hoverColor: Theme.hoverMuted
                pressedColor: Theme.accent
                foregroundColor: Theme.fg
                pressedForegroundColor: Theme.onAccentColor
                hoverScaleDelta: 0.02
                pressScaleDelta: 0.02
                onClicked: root.parentPage.closeChild()

                Text {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.pad
                    verticalAlignment: Text.AlignVCenter
                    text: UiCatalog.icons.back + "  Back"
                    color: backButton.foreground
                    font.family: Theme.iconFontFamily
                    font.pixelSize: Theme.fontSize
                }
            }
        }

        Flickable {
            width: parent.width
            height: Math.max(0, root.height - (root.parentPage ? root.rowHeight + root.topPadding : 0))
            contentWidth: width
            contentHeight: entriesWrap.height
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Item {
                id: entriesWrap
                width: parent.width
                height: entries.implicitHeight + root.topPadding + root.bottomPadding

                Column {
                    id: entries
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.topMargin: root.topPadding
                    Repeater {
                        model: opener.children
                        delegate: Item {
                            id: row
                            required property var modelData
                            width: entries.width
                            height: modelData.isSeparator ? Math.max(10, Theme.gap * 2) : root.rowHeight
                            opacity: modelData.enabled || modelData.isSeparator ? 1 : 0.45

                            // Separator line between distinct menu sections.
                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.leftMargin: Theme.pad + root.horizontalInset
                                anchors.rightMargin: Theme.pad + root.horizontalInset
                                anchors.verticalCenter: parent.verticalCenter
                                height: 1
                                color: Theme.borderSubtle
                                opacity: 0.65
                                visible: row.modelData.isSeparator
                            }

                            Motion.MorphButton {
                                id: rowButton
                                anchors.fill: parent
                                anchors.leftMargin: root.horizontalInset
                                anchors.rightMargin: root.horizontalInset
                                visible: !row.modelData.isSeparator
                                enabled: row.modelData.enabled
                                radius: Theme.radius
                                selected: row.modelData.checkState === Qt.Checked
                                selectedOverridesHover: false
                                idleColor: "transparent"
                                hoverColor: Theme.accent
                                pressedColor: Qt.darker(Theme.accent, 1.08)
                                selectedColor: Qt.alpha(Theme.accent, Theme.isLight ? 0.14 : 0.18)
                                foregroundColor: Theme.fg
                                hoverForegroundColor: Theme.onAccentColor
                                pressedForegroundColor: Theme.onAccentColor
                                selectedForegroundColor: hovered || pressed ? Theme.onAccentColor : Theme.accent
                                disabledOpacity: 1
                                hoverScaleDelta: 0.02
                                pressScaleDelta: 0.02
                                onClicked: {
                                    if (row.modelData.hasChildren) {
                                        root.openChild(row.modelData)
                                    } else {
                                        row.modelData.triggered()
                                        root.dismissed()
                                    }
                                }

                                Row {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.leftMargin: Theme.pad
                                    anchors.rightMargin: Theme.pad
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: Theme.gap

                                    Text {
                                        width: root.rowHeight * 0.8
                                        horizontalAlignment: Text.AlignHCenter
                                        text: row.modelData.buttonType === QsMenuButtonType.CheckBox
                                              ? (row.modelData.checkState === Qt.Checked ? UiCatalog.icons.checkBox : UiCatalog.icons.uncheckedBox)
                                              : row.modelData.buttonType === QsMenuButtonType.RadioButton
                                                ? (row.modelData.checkState === Qt.Checked ? UiCatalog.icons.radioOn : UiCatalog.icons.radioOff) : ""
                                        color: rowButton.foreground
                                        font.family: Theme.iconFontFamily
                                        font.pixelSize: Theme.fontSize
                                    }
                                    IconImage {
                                        width: row.modelData.icon ? root.rowHeight * 0.7 : 0
                                        height: root.rowHeight * 0.7
                                        visible: width > 0
                                        source: row.modelData.icon || ""
                                    }
                                    Text {
                                        width: Math.max(0, rowButton.width - Theme.pad * 2 - root.rowHeight * 1.8
                                                        - (row.modelData.icon ? root.rowHeight * 0.7 + Theme.gap : 0))
                                        text: row.modelData.text || ""
                                        elide: Text.ElideRight
                                        color: rowButton.foreground
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize
                                        verticalAlignment: Text.AlignVCenter
                                    }
                                    Text {
                                        text: row.modelData.hasChildren ? UiCatalog.icons.caretRight : ""
                                        color: rowButton.hovered || rowButton.pressed ? rowButton.foreground : Theme.fgDim
                                        font.family: Theme.iconFontFamily
                                        font.pixelSize: Theme.fontSize

                                        // Animate submenu chevron indicator color on hover/press.
                                        Behavior on color {
                                            ColorAnimation {
                                                duration: HAnimation.buttonHoverDuration
                                                easing.type: Easing.BezierSpline
                                                easing.bezierCurve: HAnimation.buttonHoverCurve
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Loader {
        id: childLoader
        anchors.fill: parent
        active: false
        source: "MenuPage.qml"
        onLoaded: {
            item.parentPage = root
            item.maxHeight = root.maxHeight
            item.menuHandle = root.nextHandle
        }
    }

    Connections {
        target: childLoader.item
        function onDismissed() { root.dismissed() }
    }
}
