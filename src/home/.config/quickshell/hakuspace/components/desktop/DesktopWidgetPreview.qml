import QtQuick
import "../../services"
import "./widgets" as Widgets

DesktopWidgetFrame {
    id: root
    required property string type
    previewMode: true
    widgetType: type
    frameless: type === "logo" || type === "clock_frameless" || type === "clock_only" || type === "cava_frameless"
    compact: !!DesktopWidgetService.catalog[type] && DesktopWidgetService.catalog[type].colSpan === 1 && DesktopWidgetService.catalog[type].rowSpan === 1
    Loader {
        anchors.fill: parent
        sourceComponent: root.type === "audio" ? audio : root.type === "wifi" ? wifi : root.type === "bluetooth" ? bluetooth
            : root.type === "dnd" ? dnd : root.type === "power_profile" ? powerProfile : root.type === "logo" ? logo
            : root.type === "clock_frameless" ? clockFrameless : root.type === "clock_only" ? clockOnly
            : root.type === "clock" ? clock : root.type === "calendar" ? calendar : root.type === "sticky_note" ? note
            : root.type === "media" ? media : root.type === "cava" ? cava : root.type === "cava_frameless" ? cavaFrameless
            : root.type === "performance" ? performance : root.type === "storage" ? storage : null
    }
    Component { id: audio; Widgets.DesktopAudioWidget { previewMode: true } }
    Component { id: wifi; Widgets.DesktopWifiWidget { previewMode: true } }
    Component { id: bluetooth; Widgets.DesktopBluetoothWidget { previewMode: true } }
    Component { id: dnd; Widgets.DesktopDndWidget { previewMode: true } }
    Component { id: powerProfile; Widgets.DesktopPowerProfileWidget { previewMode: true } }
    Component { id: logo; Widgets.DesktopLogoWidget { previewMode: true } }
    Component { id: clockFrameless; Widgets.DesktopClockFramelessWidget { previewMode: true } }
    Component { id: clockOnly; Widgets.DesktopClockOnlyWidget { previewMode: true } }
    Component { id: media; Widgets.DesktopMediaWidget { previewMode: true } }
    Component { id: cava; Widgets.DesktopCavaWidget { previewMode: true } }
    Component { id: cavaFrameless; Widgets.DesktopCavaFramelessWidget { previewMode: true } }
    Component { id: storage; Widgets.DesktopStorageWidget { previewMode: true } }
    Component { id: performance; Widgets.DesktopPerformanceWidget { previewMode: true } }
    Component { id: clock; Widgets.DesktopClockWidget { previewMode: true } }
    Component { id: calendar; Widgets.DesktopCalendarWidget { previewMode: true } }
    Component { id: note; Widgets.DesktopStickyNoteWidget { previewMode: true } }
}
