import QtQuick
import Quickshell.Services.UPower
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"

SettingsCategoryPage {
    id: root
    readonly property var battery: UPower.displayDevice
    readonly property int batteryState: battery ? battery.state : 0
    readonly property real remaining: !battery ? 0 : batteryState === 1 ? battery.timeToFull : batteryState === 2 ? battery.timeToEmpty : 0
    readonly property var batteryMetrics: {
        var values = []
        if (!battery) return values
        if (isFinite(battery.changeRate) && battery.changeRate > 0) values.push(battery.changeRate.toFixed(1) + " W")
        if (isFinite(remaining) && remaining > 0) {
            var minutes = Math.max(1, Math.round(remaining / 60))
            values.push(Math.floor(minutes / 60) + "h " + (minutes % 60) + "m")
        }
        if (battery.healthSupported && isFinite(battery.healthPercentage) && battery.healthPercentage > 0)
            values.push("Health " + Math.round(battery.healthPercentage * 100) + "%")
        return values
    }
    category: "Power & Session"
    excludedGroups: ["Keep Awake", "Idle timeline"]
    Component.onCompleted: PpdProfile.acquire()
    Component.onDestruction: PpdProfile.release()
    leadingContent: Component {
        Column {
            // Search reaches specialized milestones through their catalog IDs.
            function reveal(id) {
                if (id === "idle-keep-awake") return awake.reveal(id)
                return timeline.reveal(id)
            }
            spacing: Theme.sectionGap
            SettingsSectionCard {
                width: parent.width
                visible: !!root.battery && root.battery.isPresent
                title: "Battery"
                Text {
                    width: parent.width
                    readonly property real pct: root.battery && isFinite(root.battery.percentage) ? Math.round(root.battery.percentage * 100) : NaN
                    text: UiCatalog.batteryIcon(pct, root.batteryState) + "  "
                        + (isFinite(pct) ? pct + "%" : "—")
                        + " · " + (UiCatalog.batteryStateLabel(root.batteryState) || "Unknown")
                    color: Theme.fg
                    font.family: Theme.iconFontFamily
                    font.pixelSize: Theme.fontLg
                    font.weight: Font.Medium
                    wrapMode: Text.Wrap
                }
                Flow {
                    width: parent.width
                    spacing: Theme.spaceSm
                    visible: root.batteryMetrics.length > 0
                    Repeater {
                        model: root.batteryMetrics
                        delegate: Rectangle {
                            required property string modelData
                            width: metric.implicitWidth + Theme.spaceLg * 2
                            height: Theme.controlHeight
                            radius: Theme.radiusSm
                            color: Theme.surfaceQuiet
                            Text {
                                id: metric
                                anchors.centerIn: parent
                                text: modelData
                                color: Theme.fgDim
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSm
                            }
                        }
                    }
                }
            }
            SettingsSectionCard {
                width: parent.width
                visible: PpdProfile.profile !== ""
                title: "Power Profile"
                SettingsSegmentedControl {
                    width: parent.width
                    options: [
                        {value: "power-saver", label: "Power Saver"},
                        {value: "balanced", label: "Balanced"},
                        {value: "performance", label: "Performance"}
                    ]
                    value: PpdProfile.profile
                    shortcutTarget: root.shortcutTarget
                    onChosen: value => PpdProfile.setProfile(value)
                }
            }
            GeneralSettingsForm { id: awake; width: parent.width; category: root.category; group: "Keep Awake"; shortcutTarget: root.shortcutTarget }
            SettingsSectionCard { width: parent.width; title: "Idle timeline"; IdleTimeline { id: timeline; width: parent.width; shortcutTarget: root.shortcutTarget } }
        }
    }
}
