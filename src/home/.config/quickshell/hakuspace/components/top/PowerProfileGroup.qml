import QtQuick
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"
import ".."

TopModule {
    id: root
    // The shared bar owns preference gating; this module owns daemon availability.
    property bool requested: true
    property bool subscribed: false
    readonly property var icons: ({performance: UiCatalog.icons.bolt, balanced: UiCatalog.icons.balanced, "power-saver": UiCatalog.icons.leaf})
    visible: requested && PpdProfile.profile !== ""
    icon: icons[PpdProfile.profile] || UiCatalog.icons.bolt
    tooltip: "Power profile: " + PpdProfile.profile
    isAccent: false
    // Query while requested so an initially unavailable daemon can appear.
    function syncSubscription() {
        var active = !!parent && parent.visible && requested
        if (active === subscribed) return
        subscribed = active
        if (subscribed) PpdProfile.acquire()
        else PpdProfile.release()
    }
    onRequestedChanged: syncSubscription()
    Connections {
        target: root.parent
        function onVisibleChanged() { root.syncSubscription() }
    }
    Component.onCompleted: syncSubscription()
    Component.onDestruction: if (subscribed) PpdProfile.release()
    onClicked: PpdProfile.cycle()
}
