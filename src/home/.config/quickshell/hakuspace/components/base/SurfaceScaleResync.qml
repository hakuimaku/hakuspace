import QtQuick

// Under QSG_RENDER_LOOP=basic with multiple PanelWindows, monitor scale or size changes can
// leave a surface rendering into a stale EGL/swapchain viewport until a follow-up QSG render.
QtObject {
    id: resync
    property var targetWindow: null
    property alias surface: resync.targetWindow
    property bool enabled: true
    readonly property var screen: targetWindow ? targetWindow.screen : null
    readonly property bool active: enabled && !!targetWindow && targetWindow.visible && !!screen
    readonly property var backingWindow: active && targetWindow.contentItem ? targetWindow.contentItem.Window.window : null
    readonly property real windowDpr: backingWindow ? backingWindow.devicePixelRatio : 1
    property bool pending: false

    function flush() {
        if (active && backingWindow) backingWindow.update()
    }

    function schedule() {
        if (!active || !backingWindow) return
        pending = true
        Qt.callLater(flush)
    }

    onWindowDprChanged: schedule()
    onActiveChanged: {
        if (!active) pending = false
    }

    property Connections surfaceEvents: Connections {
        target: resync.targetWindow
        enabled: resync.active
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
        enabled: resync.active
        function onDevicePixelRatioChanged() { resync.schedule() }
    }
}
