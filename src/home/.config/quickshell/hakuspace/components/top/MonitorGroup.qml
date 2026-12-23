import QtQuick
import "../../config/UiCatalog.js" as UiCatalog
import "../"
import "../base"
import "../../services"

HDrawer {
    id: root
    leftToRight: false
    open: false
    
    onOpenChanged: {
        if (open) SysStats.acquire()
        else SysStats.release()
    }

    trigger: TopModule {
        icon: root.open ? (UiCatalog.icons.caretRight + UiCatalog.icons.taskManager) : (UiCatalog.icons.caretLeft + UiCatalog.icons.taskManager)
        isAccent: true
        tooltip: "System Monitor"
        onClicked: root.open = !root.open
    }
    
    Row {
        spacing: Theme.gap
        TopModule { 
            text: SysStats.cpu + "%"
            icon: UiCatalog.icons.cpu
            color: Theme.surface
        }
        TopModule { 
            text: SysStats.ram + "%"
            icon: UiCatalog.icons.memory
            color: Theme.surface
        }
        TopModule { 
            text: SysStats.temp + "°C"
            icon: UiCatalog.icons.temperature
            visible: SysStats.hasTemp
            color: Theme.surface
        }
    }
}
