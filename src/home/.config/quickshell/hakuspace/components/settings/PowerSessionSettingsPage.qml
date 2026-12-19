import QtQuick
import "../../services"

SettingsCategoryPage {
    id: root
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
            Loader {
                width: parent.width
                active: WindowModeSettings.supported && root.visible
                sourceComponent: WindowManagementCard {}
            }
            GeneralSettingsForm { id: awake; width: parent.width; category: root.category; group: "Keep Awake"; shortcutTarget: root.shortcutTarget }
            SettingsSectionCard { width: parent.width; title: "Idle timeline"; IdleTimeline { id: timeline; width: parent.width; shortcutTarget: root.shortcutTarget } }
        }
    }
}
