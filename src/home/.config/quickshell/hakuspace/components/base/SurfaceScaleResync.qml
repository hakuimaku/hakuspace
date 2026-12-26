import QtQuick

// Under QSG_RENDER_LOOP=basic with multiple PanelWindows, monitor scale or size changes can
// leave a surface rendering into a stale EGL/swapchain viewport until a follow-up QSG render.
QtObject {
    id: resync
    required property var surface
    readonly property var screen: surface ? surface.screen : null
    readonly property var backingWindow: surface && surface.contentItem ? surface.contentItem.Window.window : null
    readonly property real windowDpr: backingWindow ? backingWindow.devicePixelRatio : 1
    property bool pending: false

    function flush() {
        if (surface && surface.visible && backingWindow) backingWindow.update()
    }

    function schedule() {
        if (!surface || !surface.visible) return
        pending = true
        Qt.callLater(flush)
    }

    onWindowDprChanged: schedule()

    property Connections surfaceEvents: Connections {
        target: resync.surface
        function onWidthChanged() { resync.schedule() }
        function onHeightChanged() { resync.schedule() }
    }

    property Connections windowEvents: Connections {
        target: resync.backingWindow
        function onFrameSwapped() {
            if (!resync.pending) return
            resync.pending = false
            Qt.callLater(resync.flush)
        }
    }

    property Connections screenEvents: Connections {
        target: resync.screen
        function onDevicePixelRatioChanged() { resync.schedule() }
    }
}
