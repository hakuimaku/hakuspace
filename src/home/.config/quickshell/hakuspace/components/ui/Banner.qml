import QtQuick
import QtQuick.Layouts
import "../../services"

Rectangle {
    id: root

    property string tone: "info"
    property string variant: "inline"
    property bool emphasized: false
    property string icon: ""
    property bool showIcon: true
    property string title: ""
    property string message: ""
    property string actionText: ""
    property bool dismissible: false
    property bool clickable: false
    property bool reducedMotion: false
    property string hoverScale: "normal"
    property bool bordered: false
    property int borderWidth: Theme.controlBorderWidth
    property color borderColor: Qt.alpha(toneColor, 0.30)

    default property alias extraContent: extraSlot.data

    signal actionClicked()
    signal dismissed()
    signal clicked()

    readonly property color toneColor: tone === "danger" ? Theme.danger
        : tone === "warning" ? Theme.warning
        : tone === "success" ? Theme.success
        : Theme.info

    readonly property color emphasizedFill: tone === "danger" ? Theme.dangerFill
        : tone === "warning" ? Theme.warning
        : tone === "success" ? Theme.success
        : Theme.info

    readonly property color softBg: tone === "danger" ? Theme.dangerBg
        : tone === "warning" ? Theme.warningBg
        : tone === "success" ? Theme.successBg
        : Theme.infoBg

    readonly property color toneTextColor: tone === "danger" ? Theme.onDangerColor
        : tone === "warning" ? Theme.onWarningColor
        : tone === "success" ? Theme.onSuccessColor
        : Theme.onInfoColor

    readonly property color foregroundColor: emphasized ? toneTextColor : Theme.fg
    readonly property color mutedForegroundColor: emphasized ? Qt.alpha(toneTextColor, 0.82) : Theme.fgDescription
    readonly property color iconColor: emphasized ? toneTextColor : toneColor
    readonly property color inlineTextColor: emphasized ? toneTextColor
        : (tone === "danger" ? Theme.danger : Theme.fg)

    readonly property string resolvedIcon: icon.length > 0 ? icon
        : tone === "danger" ? ""
        : tone === "warning" ? ""
        : tone === "success" ? "󰄬"
        : ""

    radius: Theme.radiusMd
    color: emphasized ? emphasizedFill : softBg
    border.width: bordered ? borderWidth : 0
    border.color: borderColor
    scale: (clickable && !reducedMotion && bannerHit.containsMouse) ? (1 + Theme.hoverScaleDelta(hoverScale)) : 1.0

    Behavior on scale {
        enabled: !root.reducedMotion
        NumberAnimation {
            duration: bannerHit.containsMouse ? HAnimation.buttonHoverDuration : HAnimation.buttonReleaseDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: bannerHit.containsMouse ? HAnimation.buttonHoverCurve : HAnimation.buttonReleaseCurve
        }
    }

    implicitHeight: variant === "card"
        ? (cardCol.implicitHeight + Theme.cardPadding * 2)
        : Math.max(30, inlineRow.implicitHeight + Theme.spaceXs * 2)
    height: visible ? implicitHeight : 0

    Behavior on color {
        enabled: !root.reducedMotion
        ColorAnimation {
            duration: HAnimation.fast
            easing.type: Easing.BezierSpline
            easing.bezierCurve: HAnimation.moduleCurve
        }
    }

    // Keep banner-wide click target beneath content so inline buttons stay isolated.
    MouseArea {
        id: bannerHit
        z: 0
        anchors.fill: parent
        enabled: root.clickable
        hoverEnabled: root.clickable
        cursorShape: root.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: root.clicked()
    }

    RowLayout {
        id: inlineRow
        z: 1
        visible: root.variant !== "card"
        anchors {
            fill: parent
            leftMargin: Theme.spaceSm
            rightMargin: Theme.spaceSm
            topMargin: Theme.spaceXs
            bottomMargin: Theme.spaceXs
        }
        spacing: Theme.spaceXs

        Text {
            visible: root.showIcon && root.resolvedIcon.length > 0
            text: root.resolvedIcon
            font.family: Theme.iconFontFamily
            font.pixelSize: Theme.iconSm
            color: root.iconColor
            Layout.alignment: Qt.AlignVCenter
        }

        Text {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            text: root.message.length > 0 ? root.message : root.title
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSm
            font.weight: Font.Medium
            color: root.inlineTextColor
            elide: Text.ElideRight
        }

        Button {
            visible: root.actionText.length > 0
            Layout.alignment: Qt.AlignVCenter
            Layout.preferredHeight: 22
            size: "sm"
            variant: "ghost"
            horizontalPadding: Theme.spaceXs
            text: root.actionText
            fontWeight: Font.DemiBold
            reducedMotion: root.reducedMotion
            idleColor: root.emphasized ? Qt.alpha(root.toneTextColor, 0.16) : "transparent"
            hoverColor: idleColor
            pressedColor: root.emphasized ? Qt.alpha(root.toneTextColor, 0.38) : Qt.alpha(root.toneColor, 0.18)
            foregroundColor: root.emphasized ? root.toneTextColor : root.toneColor
            hoverForegroundColor: foregroundColor
            onClicked: root.actionClicked()
        }

        Button {
            visible: root.dismissible
            Layout.alignment: Qt.AlignVCenter
            Layout.preferredWidth: 22
            Layout.preferredHeight: 22
            size: "sm"
            variant: "ghost"
            text: "×"
            reducedMotion: root.reducedMotion
            foregroundColor: root.foregroundColor
            hoverForegroundColor: root.foregroundColor
            Accessible.name: "Dismiss"
            onClicked: root.dismissed()
        }
    }

    ColumnLayout {
        id: cardCol
        z: 1
        visible: root.variant === "card"
        anchors {
            fill: parent
            margins: Theme.cardPadding
        }
        spacing: Theme.spaceSm

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spaceSm

            Text {
                visible: root.showIcon && root.resolvedIcon.length > 0
                text: root.resolvedIcon
                font.family: Theme.iconFontFamily
                font.pixelSize: Theme.iconLg
                font.weight: Font.Bold
                color: root.iconColor
                Layout.alignment: Qt.AlignVCenter
            }

            Text {
                visible: root.title.length > 0
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                text: root.title
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontLg
                font.weight: Font.Bold
                color: root.foregroundColor
                elide: Text.ElideRight
            }

            Button {
                visible: root.actionText.length > 0
                Layout.alignment: Qt.AlignVCenter
                size: "sm"
                variant: "ghost"
                horizontalPadding: Theme.spaceMd
                text: root.actionText
                fontWeight: Font.Bold
                reducedMotion: root.reducedMotion
                idleColor: root.emphasized ? Qt.alpha(root.toneTextColor, 0.16) : Qt.alpha(root.toneColor, 0.12)
                hoverColor: idleColor
                pressedColor: root.emphasized ? Qt.alpha(root.toneTextColor, 0.38) : Qt.alpha(root.toneColor, 0.28)
                foregroundColor: root.emphasized ? root.toneTextColor : root.toneColor
                hoverForegroundColor: foregroundColor
                onClicked: root.actionClicked()
            }

            Button {
                visible: root.dismissible
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: Theme.compactControlHeight
                Layout.preferredHeight: Theme.compactControlHeight
                size: "sm"
                variant: "ghost"
                text: "×"
                reducedMotion: root.reducedMotion
                foregroundColor: root.foregroundColor
                hoverForegroundColor: root.foregroundColor
                Accessible.name: "Dismiss"
                onClicked: root.dismissed()
            }
        }

        Text {
            visible: root.message.length > 0
            Layout.fillWidth: true
            text: root.message
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMd
            font.weight: Font.Medium
            color: root.foregroundColor
            wrapMode: Text.Wrap
        }

        ColumnLayout {
            id: extraSlot
            Layout.fillWidth: true
            visible: visibleChildren.length > 0
            spacing: Theme.spaceXs
        }
    }
}
