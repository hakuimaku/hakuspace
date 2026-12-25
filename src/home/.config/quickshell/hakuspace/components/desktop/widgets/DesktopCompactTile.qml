import QtQuick
import QtQuick.Controls.impl as ControlsImpl
import "../../ui" as UI
import "../../../services"

UI.Button {
    id: root
    property bool previewMode: false
    property bool hiddenByFullscreen: false
    readonly property bool active: !previewMode && !hiddenByFullscreen
    property var service: null
    property bool ready: false
    property var subscription: null
    readonly property bool subscribed: subscription !== null
    property string titleText: ""
    property string valueText: ""
    property string glyph: ""
    property url iconSource
    readonly property bool hasIconSource: iconSource.toString().length > 0
    property int badgeCount: 0
    property bool chromeVisible: false
    property bool actionAvailable: true
    property bool actionable: true
    property bool wheelEnabled: false
    property bool accentTile: false
    signal scrolled(real delta)

    function syncSubscription() {
        if (!ready) return
        const wanted = active ? service : null
        if (subscription === wanted) return
        if (subscription) subscription.release()
        subscription = wanted
        if (subscription) subscription.acquire()
    }
    onActiveChanged: syncSubscription()
    onServiceChanged: syncSubscription()
    Component.onCompleted: { ready = true; syncSubscription() }
    Component.onDestruction: {
        if (subscription) {
            subscription.release()
            subscription = null
        }
    }

    variant: "ghost"
    color: Qt.alpha(Theme.surface, 0)
    border.width: 0
    interactive: active && actionable && actionAvailable
    reducedMotion: !active
    hoverScaleDelta: 0
    pressScaleDelta: 0
    disabledOpacity: previewMode ? 1 : Theme.disabledOpacity
    Accessible.role: actionable ? Accessible.Button : Accessible.StaticText
    Accessible.name: titleText + (valueText ? ", " + valueText : "") + (badgeCount > 0 ? ", " + badgeCount + " notifications" : "")

    Column {
        anchors.centerIn: parent
        anchors.alignWhenCentered: !root.hasIconSource
        width: Math.max(0, parent.width - Theme.spaceSm * 2)
        spacing: Theme.spaceXs

        Rectangle {
            id: iconContainer
            objectName: "tile-icon-container"
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.alignWhenCentered: !root.hasIconSource
            width: Math.min(parent.width, Math.max(0, root.height - Theme.spaceSm * 2
                - (valueLabel.visible ? valueLabel.implicitHeight + parent.spacing : 0)),
                root.accentTile ? Theme.iconXl * 2 : Theme.spaceXl + Theme.spaceMd)
            height: width
            radius: width / 2
            antialiasing: true
            color: root.accentTile ? Qt.alpha(Theme.surface, 0)
                : root.selected ? Theme.accent
                : Qt.tint(Theme.surfaceControl, Qt.alpha(Theme.accent, root.hovered ? 0.22 : 0.10))
            border.width: root.focused ? Theme.borderWidthHairline : 0
            border.color: root.selected ? Theme.onAccentColor : Theme.borderFocus
            scale: root.pressed ? 1 - Theme.controlPressScaleDelta : 1
            Behavior on color {
                enabled: root.active
                ColorAnimation { duration: HAnimation.fast }
            }
            Behavior on scale {
                enabled: root.active
                NumberAnimation { duration: HAnimation.buttonPressDuration }
            }

            TextMetrics {
                id: glyphMetrics
                text: glyphText.text
                font: glyphText.font
            }
            Text {
                id: glyphText
                objectName: "tile-icon"
                anchors.centerIn: parent
                text: root.glyph
                visible: !root.hasIconSource
                color: root.accentTile || root.selected ? Theme.onAccentColor : Theme.fg
                font {
                    family: Theme.iconFontFamily
                    pixelSize: Math.max(1, Math.min(root.accentTile ? Theme.iconXl : Theme.iconLg,
                        Math.floor(parent.width * (root.accentTile ? 0.72 : 0.58))))
                }
                // Nerd Font advance widths can include uneven side bearings.
                transform: Translate {
                    x: glyphText.width / 2 - glyphMetrics.tightBoundingRect.x - glyphMetrics.tightBoundingRect.width / 2
                    y: glyphText.height / 2 - glyphText.baselineOffset - glyphMetrics.tightBoundingRect.y - glyphMetrics.tightBoundingRect.height / 2
                }
            }

            ControlsImpl.ColorImage {
                objectName: "tile-svg-icon"
                readonly property real dpr: Screen.devicePixelRatio
                anchors.centerIn: parent
                anchors.alignWhenCentered: false
                width: Math.min(parent.width, root.accentTile ? Theme.spaceXl + Theme.spaceSm : Theme.iconLg)
                height: width
                visible: root.hasIconSource
                source: root.iconSource
                sourceSize: Qt.size(Math.max(1, Math.ceil(width * dpr)), Math.max(1, Math.ceil(height * dpr)))
                fillMode: Image.PreserveAspectFit
                color: root.accentTile || root.selected ? Theme.onAccentColor : Theme.fg
            }

            Rectangle {
                objectName: "notification-badge"
                visible: root.badgeCount > 0 && !root.chromeVisible
                anchors { top: parent.top; right: parent.right }
                width: Math.max(height, badgeLabel.implicitWidth + Theme.spaceXs)
                height: badgeLabel.implicitHeight + Theme.spaceXs
                radius: height / 2
                color: root.selected ? Theme.surface : Theme.accent
                Text {
                    id: badgeLabel
                    anchors.centerIn: parent
                    text: root.badgeCount > 99 ? "99+" : root.badgeCount
                    color: root.selected ? Theme.fg : Theme.onAccentColor
                    font { family: Theme.fontFamily; pixelSize: Theme.fontXs; weight: Font.Bold }
                }
            }
        }

        Text {
            id: valueLabel
            objectName: "tile-value"
            visible: text.length > 0
            width: parent.width
            text: root.valueText
            color: Theme.fg
            font { family: Theme.fontFamily; pixelSize: Theme.fontXs; weight: Font.DemiBold }
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
        }
    }

    WheelHandler {
        enabled: root.interactive && root.wheelEnabled
        onWheel: event => {
            if (event.angleDelta.y !== 0) root.scrolled(event.angleDelta.y)
        }
    }
}
