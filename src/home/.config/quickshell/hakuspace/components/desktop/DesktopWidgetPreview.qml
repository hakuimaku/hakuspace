import QtQuick
import "./widgets" as Widgets

DesktopWidgetFrame {
    id: root
    required property string type
    previewMode: true
    Loader {
        anchors.fill: parent
        sourceComponent: root.type === "clock" ? clock : root.type === "calendar" ? calendar : root.type === "sticky_note" ? note : root.type === "media" ? media : root.type === "cava" ? cava : root.type === "performance" ? performance : root.type === "storage" ? storage : null
    }
    Component { id: media; Widgets.DesktopMediaWidget { previewMode: true } }
    Component { id: cava; Widgets.DesktopCavaWidget { previewMode: true } }
    Component { id: storage; Widgets.DesktopStorageWidget { previewMode: true } }
    Component { id: performance; Widgets.DesktopPerformanceWidget { previewMode: true } }
    Component { id: clock; Widgets.DesktopClockWidget { previewMode: true } }
    Component { id: calendar; Widgets.DesktopCalendarWidget { previewMode: true } }
    Component { id: note; Widgets.DesktopStickyNoteWidget { previewMode: true } }
}
