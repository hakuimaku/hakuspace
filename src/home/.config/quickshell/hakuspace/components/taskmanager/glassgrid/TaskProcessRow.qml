import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../../../services"
import "../TaskManagerLogic.js" as Logic
import "../../../config/UiCatalog.js" as Catalog

RowLayout {
    id: root
    property bool header: false
    property var process: ({})
    property bool selected: false
    property bool isPinned: false
    property string sortKey: "cpu"
    property bool descending: true

    signal sortRequested(string key)
    signal toggleGroupRequested(string groupKey)

    readonly property bool isGroupHeader: !root.header && root.process.isGroupHeader === true
    readonly property bool isGroupChild: !root.header && root.process.isGroupChild === true
    readonly property bool groupExpanded: root.isGroupHeader && root.process.expanded === true
    readonly property int groupCount: root.isGroupHeader ? (root.process.groupCount || 0) : 0
    readonly property bool compactColumns: width > 0 && width < 440
    readonly property int rowFontSize: root.header ? (Theme.fontSize - 1) : (root.isGroupChild ? Theme.fontSize - 1 : Theme.fontSize)
    readonly property int slotSize: Math.max(16, Theme.fontSize + 4)
    readonly property int cpuColumnWidth: compactColumns ? 78 : 98
    readonly property int memColumnWidth: compactColumns ? 88 : 108

    spacing: compactColumns ? Theme.spaceSm : Theme.spaceMd

    function headerSuffix(colKey) {
        if (!root.header || root.sortKey !== colKey) return ""
        return root.descending ? " ↓" : " ↑"
    }

    Item {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.fillHeight: true

        RowLayout {
            anchors.fill: parent
            spacing: Theme.spaceXs

            Item {
                Layout.preferredWidth: root.slotSize
                Layout.minimumWidth: root.slotSize
                Layout.maximumWidth: root.slotSize
                Layout.fillHeight: true

                Label {
                    visible: root.isGroupHeader
                    anchors.centerIn: parent
                    text: Catalog.icons.caretRight
                    color: root.selected ? Theme.onAccentColor : Theme.fgMuted
                    font.family: Theme.iconFontFamily
                    font.pixelSize: Math.max(10, root.rowFontSize - 2)
                    rotation: root.groupExpanded ? 90 : 0
                    Behavior on rotation {
                        NumberAnimation {
                            duration: HAnimation.fast
                            easing.type: Easing.OutCubic
                        }
                    }
                }

                Rectangle {
                    visible: root.isGroupChild
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: 1
                    color: root.selected ? Qt.alpha(Theme.onAccentColor, 0.35) : Theme.borderSubtle
                }

                MouseArea {
                    visible: root.isGroupHeader
                    enabled: root.isGroupHeader
                    anchors.fill: parent
                    anchors.margins: -6
                    cursorShape: Qt.PointingHandCursor
                    acceptedButtons: Qt.LeftButton
                    onClicked: mouse => {
                        mouse.accepted = true
                        root.toggleGroupRequested(root.process.groupKey)
                    }
                }
            }

            Item {
                Layout.preferredWidth: root.slotSize
                Layout.minimumWidth: root.slotSize
                Layout.maximumWidth: root.slotSize
                Layout.fillHeight: true

                Label {
                    objectName: "taskManagerProcessPin"
                    anchors.centerIn: parent
                    visible: !root.header && root.isPinned && !root.isGroupChild
                    text: Catalog.taskManagerIcons.pin
                    color: root.selected ? Theme.onAccentColor : Theme.accent
                    font.family: Theme.iconFontFamily
                    font.pixelSize: Theme.fontSize
                }
            }

            Label {
                objectName: "taskManagerProcessName"
                Layout.fillWidth: !root.isGroupHeader && !root.isGroupChild
                Layout.minimumWidth: 0
                Layout.leftMargin: root.isGroupChild ? Theme.spaceXs : 0
                font.family: Theme.fontFamily
                font.pixelSize: root.rowFontSize
                font.bold: (root.header && root.sortKey === "name") || (!root.header && (root.selected || (root.isPinned && !root.isGroupChild)))
                text: root.header
                    ? ("Process" + root.headerSuffix("name"))
                    : root.isGroupChild
                        ? ("PID " + String(root.process.pid))
                        : String(root.process.name || "—")
                color: root.header
                    ? (root.sortKey === "name" ? Theme.accent : Theme.fgMuted)
                    : (root.selected ? Theme.onAccentColor : (root.isGroupChild ? Theme.fgMuted : Theme.fg))
                elide: Text.ElideRight
            }

            Label {
                visible: root.isGroupHeader
                text: "(" + root.groupCount + ")"
                color: root.selected ? Qt.alpha(Theme.onAccentColor, 0.85) : Theme.fgMuted
                font.family: Theme.fontFamily
                font.pixelSize: Math.max(10, root.rowFontSize - 1)
            }

            Label {
                visible: root.isGroupChild
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: String(root.process.name || "")
                color: root.selected ? Qt.alpha(Theme.onAccentColor, 0.85) : Theme.fgDim
                font.family: Theme.fontFamily
                font.pixelSize: Math.max(10, root.rowFontSize - 1)
                elide: Text.ElideRight
            }

            Item {
                visible: root.isGroupHeader
                Layout.fillWidth: true
            }
        }

        MouseArea {
            enabled: root.header
            anchors.fill: parent
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: root.sortRequested("name")
        }
    }

    Item {
        Layout.minimumWidth: root.cpuColumnWidth
        Layout.preferredWidth: root.cpuColumnWidth
        Layout.maximumWidth: root.cpuColumnWidth
        Layout.fillHeight: true

        Label {
            objectName: "taskManagerProcessCpu"
            anchors.fill: parent
            verticalAlignment: Text.AlignVCenter
            horizontalAlignment: Text.AlignRight
            font.family: Theme.fontFamily
            font.pixelSize: root.rowFontSize
            font.bold: (root.header && root.sortKey === "cpu") || (!root.header && root.selected)
            text: root.header
                ? ("CPU" + root.headerSuffix("cpu"))
                : (Number.isFinite(root.process.cpuTotalPercent) ? Logic.metric(root.process.cpuTotalPercent, "%") : "—")
            color: root.header
                ? (root.sortKey === "cpu" ? Theme.accent : Theme.fgMuted)
                : (root.selected ? Theme.onAccentColor : Theme.accent)
            elide: Text.ElideRight
        }

        MouseArea {
            enabled: root.header
            anchors.fill: parent
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: root.sortRequested("cpu")
        }
    }

    Item {
        Layout.minimumWidth: root.memColumnWidth
        Layout.preferredWidth: root.memColumnWidth
        Layout.maximumWidth: root.memColumnWidth
        Layout.fillHeight: true

        Label {
            objectName: "taskManagerProcessMemory"
            anchors.fill: parent
            verticalAlignment: Text.AlignVCenter
            horizontalAlignment: Text.AlignRight
            font.family: Theme.fontFamily
            font.pixelSize: root.rowFontSize
            font.bold: root.header && root.sortKey === "memory"
            text: root.header ? ("RAM" + root.headerSuffix("memory")) : Logic.bytes(root.process.rss)
            color: root.header
                ? (root.sortKey === "memory" ? Theme.accent : Theme.fgMuted)
                : (root.selected ? Theme.onAccentColor : Theme.fg)
            elide: Text.ElideRight
        }

        MouseArea {
            enabled: root.header
            anchors.fill: parent
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: root.sortRequested("memory")
        }
    }
}
