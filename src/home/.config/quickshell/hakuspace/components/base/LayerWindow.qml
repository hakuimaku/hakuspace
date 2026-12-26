import Quickshell
import Quickshell.Wayland

// Quickshell's platform plugin supplies the creatable implementation at runtime.
PanelWindow { // qmllint disable uncreatable-type
    id: root

    property bool scaleResyncEnabled: true

    SurfaceScaleResync {
        targetWindow: root
        enabled: root.scaleResyncEnabled
    }
}
