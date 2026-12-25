import QtQuick
import QtQuick.Controls.impl as ControlsImpl
import QtQuick.Effects
import "../../../services"

Item {
    id: root
    property bool previewMode: false
    property bool hiddenByFullscreen: false
    visible: !hiddenByFullscreen
    Accessible.role: Accessible.Graphic
    Accessible.name: "HakuSpace"

    ControlsImpl.ColorImage {
        objectName: "desktop-logo-svg"
        readonly property real dpr: Screen.devicePixelRatio
        anchors.centerIn: parent
        anchors.alignWhenCentered: false
        width: Math.max(0, Math.min(root.width, root.height) * 0.86)
        height: width
        source: Qt.resolvedUrl("../../../assets/logo.svg")
        sourceSize: Qt.size(Math.max(1, Math.ceil(width * dpr)), Math.max(1, Math.ceil(height * dpr)))
        fillMode: Image.PreserveAspectFit
        color: Theme.isLight ? Theme.surface : Theme.accent
        layer.enabled: !root.hiddenByFullscreen && root.GraphicsInfo.api !== GraphicsInfo.Software
        layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: Qt.alpha(Theme.shellTransitionBlack, Theme.isLight ? 0.48 : 0.58)
            shadowBlur: 0.54
            shadowVerticalOffset: Theme.spaceXs / 2
            autoPaddingEnabled: true
        }
    }
}
