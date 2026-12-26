import QtQuick
import Quickshell
import Quickshell.Wayland
import "base" as Base
import "../services"
import "appbar"

// Floating preview tooltip positioned cleanly above Dock/Taskbar hover headroom.
Base.LayerWindow {
    id: root
    required property var modelData
    property bool texturesFlushed: true
    readonly property bool panelOpen: AppBarPreviewService.open && !!modelData && AppBarPreviewService.screenName === modelData.name
    readonly property bool releaseReady: !panelOpen && texturesFlushed
    readonly property var anchorRect: AppBarPreviewService.anchorRect
    readonly property real layerPadding: 16
    readonly property real iconHeadroom: Math.ceil(ShellSettingsStore.dockHoverLift + ShellSettingsStore.dockIconSize * ShellSettingsStore.dockHoverScale / 100) + 10
    readonly property real barReserve: ChromeLayout.taskbarMode ? ScreenGeometry.taskbarHeight : (ScreenGeometry.dockbarHeight + ScreenGeometry.bottomInset)
    readonly property real maxStripWidth: Math.max(232, (modelData ? modelData.width : 800) - ScreenGeometry.leftInset - ScreenGeometry.rightInset - layerPadding * 2 - 24)
    readonly property real cardBoxWidth: Math.min(maxStripWidth + layerPadding * 2, strip.implicitWidth + layerPadding * 2)
    readonly property real cardBoxHeight: strip.implicitHeight + layerPadding * 2
    readonly property real anchorCenterX: anchorRect ? (anchorRect.x + anchorRect.width / 2) : (width / 2)
    readonly property real minX: ScreenGeometry.leftInset + 12
    readonly property real maxX: Math.max(minX, width - ScreenGeometry.rightInset - 12 - cardBoxWidth)
    readonly property real boxX: Math.round(Math.max(minX, Math.min(maxX, anchorCenterX - cardBoxWidth / 2)))
    readonly property real boxY: Math.round(Math.max(ScreenGeometry.topBorderThickness + 12, height - barReserve - iconHeadroom - cardBoxHeight))

    screen: root.modelData
    anchors { top: true; bottom: true; left: true; right: true }
    WlrLayershell.layer: ShellTransitionState.chromeOverlayLayer
    WlrLayershell.namespace: "hakuspace-appbar-preview"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0
    color: "transparent"
    visible: !!root.modelData && (root.panelOpen || !root.texturesFlushed || cardContainer.opacity > 0.01)

    mask: Region {
        x: root.boxX
        y: root.boxY
        width: root.panelOpen ? root.cardBoxWidth : 0
        height: root.panelOpen ? root.cardBoxHeight + 10 : 0
    }

    onPanelOpenChanged: {
        if (panelOpen) {
            flushTimer.stop()
            texturesFlushed = false
        } else {
            flushTimer.restart()
        }
    }

    // Keep the window mapped briefly after ScreencopyView unloads so Qt flushes
    // dmabuf scene-graph textures while its OpenGL context is still live.
    Timer {
        id: flushTimer
        interval: 120
        repeat: false
        onTriggered: root.texturesFlushed = true
    }

    Item {
        x: root.boxX
        y: root.boxY
        width: root.cardBoxWidth
        height: root.cardBoxHeight + 10

        HoverHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onHoveredChanged: AppBarPreviewService.setOverlayHovered(hovered)
        }

        Rectangle {
            id: cardContainer
            x: 0
            y: 0
            width: root.cardBoxWidth
            height: root.cardBoxHeight
            radius: Theme.largeRadius + 2
            color: Theme.surface
            border.width: 1
            border.color: Theme.border
            opacity: root.panelOpen ? 1 : 0

            Behavior on opacity {
                NumberAnimation { duration: HAnimation.fast }
            }

            AppBarPreviewStrip {
                id: strip
                anchors.centerIn: parent
                maxStripWidth: root.maxStripWidth
            }
        }
    }
}
