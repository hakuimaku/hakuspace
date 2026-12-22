import QtQuick
import "../../services"

Rectangle {
    id: root

    property string text: ""
    property string icon: ""
    property string tone: "neutral"
    property bool emphasized: false
    property bool pill: true
    property bool bordered: false
    property int borderWidth: Theme.controlBorderWidth
    property color borderColor: Theme.borderSubtle
    property int horizontalPadding: Theme.spaceSm
    property int verticalPadding: 3

    readonly property color badgeBgColor: emphasized
        ? (tone === "accent" ? Theme.accent
            : tone === "danger" ? Theme.dangerFill
            : tone === "warning" ? Theme.warning
            : tone === "success" ? Theme.success
            : tone === "info" ? Theme.info
            : Theme.hoverMuted)
        : (tone === "accent" ? Qt.alpha(Theme.accent, 0.16)
            : tone === "danger" ? Theme.dangerBg
            : tone === "warning" ? Theme.warningBg
            : tone === "success" ? Theme.successBg
            : tone === "info" ? Theme.infoBg
            : Theme.surfaceControl)

    readonly property color badgeFgColor: emphasized
        ? (tone === "accent" ? Theme.onAccentColor
            : tone === "danger" ? Theme.onDangerColor
            : tone === "warning" ? Theme.onWarningColor
            : tone === "success" ? Theme.onSuccessColor
            : tone === "info" ? Theme.onInfoColor
            : Theme.fg)
        : (tone === "accent" ? Theme.accent
            : tone === "danger" ? Theme.danger
            : tone === "warning" ? Theme.warning
            : tone === "success" ? Theme.success
            : tone === "info" ? Theme.info
            : Theme.fgDim)

    radius: pill ? height / 2 : Theme.radiusSm
    color: badgeBgColor
    border.width: bordered ? borderWidth : 0
    border.color: borderColor
    implicitWidth: contentRow.implicitWidth + horizontalPadding * 2
    implicitHeight: Math.max(20, contentRow.implicitHeight + verticalPadding * 2)

    Row {
        id: contentRow
        anchors.centerIn: parent
        spacing: (root.icon.length > 0 && root.text.length > 0) ? Theme.spaceXs : 0

        Text {
            visible: root.icon.length > 0
            anchors.verticalCenter: parent.verticalCenter
            text: root.icon
            color: root.badgeFgColor
            font.family: Theme.iconFontFamily
            font.pixelSize: Theme.iconXs
        }

        Text {
            visible: root.text.length > 0
            anchors.verticalCenter: parent.verticalCenter
            text: root.text
            color: root.badgeFgColor
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontXs
            font.weight: Font.DemiBold
        }
    }
}
