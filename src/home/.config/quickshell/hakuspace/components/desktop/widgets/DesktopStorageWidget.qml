pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as Controls
import "../../ui" as UI
import "../../../services"
import "../../../config/UiCatalog.js" as UiCatalog

Item {
    id: root
    property bool previewMode: false
    property bool hiddenByFullscreen: false
    readonly property bool active: !previewMode && !hiddenByFullscreen
    property bool ready: false
    property bool subscribed: false
    readonly property var mounts: previewMode ? [
        {target: "/", fstype: "ext4", used: "42 GiB", size: "120 GiB", percent: 35},
        {target: "/home", fstype: "btrfs", used: "240 GiB", size: "500 GiB", percent: 48},
        {target: "/mnt/Data", fstype: "ext4", used: "870 GiB", size: "1 TiB", percent: 87}
    ] : active ? SysStats.mounts : []

    function syncSubscription() {
        if (!ready || active === subscribed) return;
        subscribed = active;
        if (subscribed) SysStats.acquireExtended();
        else SysStats.releaseExtended();
    }
    onActiveChanged: syncSubscription()
    Component.onCompleted: { ready = true; syncSubscription(); }
    Component.onDestruction: {
        if (subscribed) {
            subscribed = false;
            SysStats.releaseExtended();
        }
    }
    function mountDisplayName(target) {
        if (target === "/") return "Root";
        if (target === "/home") return "Home";
        if (target === "/boot") return "Boot";
        const segments = String(target || "").split("/").filter(part => part.length > 0);
        return segments.length ? segments[segments.length - 1] : "—";
    }

    component DriveCard: Rectangle {
        id: card
        required property var mount
        property bool hero: false
        property bool compact: false
        readonly property real percent: Number.isFinite(Number(mount.percent)) ? Math.max(0, Math.min(100, Number(mount.percent))) : 0
        implicitHeight: cardContent.implicitHeight + (hero ? Theme.spaceLg * 2 : Theme.spaceMd * 2)
        radius: Theme.radius
        color: Qt.alpha(Theme.accent, Theme.isLight ? 0.08 : 0.11)
        border.width: 1
        border.color: Qt.alpha(Theme.accent, Theme.isLight ? 0.14 : 0.18)
        ColumnLayout {
            id: cardContent
            anchors.fill: parent
            anchors.margins: card.hero ? Theme.spaceLg : Theme.spaceMd
            spacing: card.hero ? Theme.spaceSm : Theme.spaceXs
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spaceSm
                Text {
                    Layout.fillWidth: true
                    text: root.mountDisplayName(card.mount.target)
                    elide: Text.ElideRight
                    color: Theme.fg
                    font { family: Theme.fontFamily; pixelSize: card.hero ? Theme.fontLg : Theme.fontSm; weight: Font.DemiBold }
                }
                Rectangle {
                    visible: card.hero
                    implicitWidth: fsLabel.implicitWidth + Theme.spaceSm * 2
                    implicitHeight: fsLabel.implicitHeight + Theme.spaceXs
                    radius: height / 2
                    color: Qt.alpha(Theme.accent, Theme.isLight ? 0.12 : 0.18)
                    Text { id: fsLabel; anchors.centerIn: parent; text: card.mount.fstype || "—"; color: Theme.fgMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontXs }
                }
                Text {
                    visible: !card.hero
                    text: Math.round(card.percent) + "%"
                    color: card.percent >= 85 ? Theme.accent : Theme.fg
                    font { family: Theme.fontFamily; pixelSize: Theme.fontSm; bold: true }
                }
            }
            Text {
                visible: card.hero
                text: Math.round(card.percent) + "%"
                color: card.percent >= 85 ? Theme.accent : Theme.fg
                font { family: Theme.fontFamily; pixelSize: Theme.fontTitle; bold: true }
            }
            Text {
                Layout.fillWidth: true
                text: (card.mount.used || "—") + " / " + (card.mount.size || "—")
                elide: Text.ElideRight
                color: Theme.fgMuted
                font { family: Theme.fontFamily; pixelSize: Theme.fontXs }
            }
            Item { Layout.fillHeight: true }
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 8
                radius: height / 2
                color: Qt.alpha(Theme.accent, Theme.isLight ? 0.16 : 0.20)
                Rectangle {
                    width: parent.width * card.percent / 100
                    height: parent.height
                    radius: height / 2
                    color: Theme.accent
                    opacity: card.percent >= 85 ? 1 : 0.8
                    Behavior on width {
                        enabled: root.active
                        NumberAnimation { duration: HAnimation.fast; easing.type: Easing.OutCubic }
                    }
                }
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.spaceMd
        RowLayout {
            Layout.fillWidth: true
            Rectangle {
                implicitWidth: badge.implicitWidth + Theme.spaceSm * 2
                implicitHeight: badge.implicitHeight + Theme.spaceXs * 2
                radius: height / 2
                color: Qt.alpha(Theme.accent, Theme.isLight ? 0.12 : 0.18)
                Row {
                    id: badge
                    anchors.centerIn: parent
                    spacing: Theme.spaceXs
                    Text { text: UiCatalog.taskManagerIcons.disk; color: Theme.accent; font.family: Theme.iconFontFamily; font.pixelSize: Theme.iconSm }
                    Text { text: "Storage"; color: Theme.fg; font.family: Theme.fontFamily; font.pixelSize: Theme.fontSm; font.weight: Font.DemiBold }
                }
            }
            Item { Layout.fillWidth: true }
            Rectangle {
                implicitWidth: countLabel.implicitWidth + Theme.spaceSm * 2
                implicitHeight: countLabel.implicitHeight + Theme.spaceXs * 2
                radius: height / 2
                color: Qt.alpha(Theme.accent, Theme.isLight ? 0.08 : 0.11)
                Text {
                    id: countLabel
                    anchors.centerIn: parent
                    text: root.mounts.length + (root.mounts.length === 1 ? " drive" : " drives")
                    color: Theme.fgMuted
                    font { family: Theme.fontFamily; pixelSize: Theme.fontXs }
                }
            }
        }
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Text {
                anchors.centerIn: parent
                visible: root.mounts.length === 0
                text: "No mounts"
                color: Theme.fgMuted
                font { family: Theme.fontFamily; pixelSize: Theme.fontSm }
            }
            ColumnLayout {
                anchors.fill: parent
                visible: root.mounts.length > 0 && root.mounts.length <= 2
                spacing: Theme.spaceSm
                Repeater {
                    model: root.mounts.length <= 2 ? root.mounts : []
                    DriveCard {
                        required property var modelData
                        mount: modelData
                        hero: root.mounts.length === 1
                        compact: root.mounts.length === 2
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredHeight: 1
                    }
                }
            }
            Flickable {
                id: scroll
                objectName: "mount-scroll"
                anchors.fill: parent
                visible: root.mounts.length >= 3
                rightMargin: root.mounts.length > 4 ? storageScrollBar.reservedGutter : 0
                contentWidth: width - rightMargin
                contentHeight: drives.height
                interactive: root.mounts.length > 4
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.VerticalFlick
                clip: true
                onContentHeightChanged: contentY = Math.max(0, Math.min(contentY, contentHeight - height))
                Controls.ScrollBar.vertical: UI.ScrollBar {
                    id: storageScrollBar
                    visible: root.mounts.length > 4 && size < 1.0 && size > 0.0
                    opacity: active || hovered || scrollHover.hovered ? 1 : 0
                }
                HoverHandler { id: scrollHover }
                GridLayout {
                    id: drives
                    width: scroll.width - scroll.rightMargin
                    columns: 2
                    rowSpacing: Theme.spaceSm
                    columnSpacing: Theme.spaceSm
                    Repeater {
                        model: root.mounts.length >= 3 ? root.mounts : []
                        DriveCard {
                            required property var modelData
                            mount: modelData
                            compact: true
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            Layout.preferredHeight: Math.max(implicitHeight, root.mounts.length > 4
                                ? (scroll.height - Theme.spaceSm) * 0.44
                                : (scroll.height - Theme.spaceSm) / 2)
                        }
                    }
                }
            }
        }
    }
}
