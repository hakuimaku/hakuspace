import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"

Item {
    id: root
    required property var windowEntry
    required property int generation
    // Destroy ScreencopyView immediately when closing while the overlay stays
    // mapped long enough for Qt to flush dmabuf textures on a live GL context.
    Loader {
        id: previewLoader
        anchors.fill: parent
        active: WindowNavigator.active && !!root.windowEntry && !!root.windowEntry.waylandToplevel
        sourceComponent: previewComponent
    }
    Component {
        id: previewComponent
        ScreencopyView {
            anchors.centerIn: parent
            width: sourceSize.width > 0 ? Math.min(parent.width, parent.height * sourceSize.width / Math.max(1, sourceSize.height)) : parent.width
            height: sourceSize.height > 0 ? Math.min(parent.height, parent.width * sourceSize.height / Math.max(1, sourceSize.width)) : parent.height
            captureSource: root.windowEntry.waylandToplevel || null
            live: false
            paintCursor: false
        }
    }
    onGenerationChanged: if (previewLoader.item && previewLoader.item.hasContent) previewLoader.item.captureFrame()
    Image {
        sourceSize: Qt.size(Math.max(1, Math.ceil(width * 2)), Math.max(1, Math.ceil(height * 2)))
        anchors.centerIn: parent
        width: Math.min(64, parent.width * 0.4); height: width
        source: Quickshell.iconPath(root.windowEntry.icon, "application-x-executable")
        fillMode: Image.PreserveAspectFit
        visible: !(previewLoader.item && previewLoader.item.hasContent)
    }
}
