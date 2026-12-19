import QtQuick
import QtQuick.Controls
import Quickshell.Io
import "../../services"
import "../motion" as Motion

Item {
    id: root
    property string highlightedId: ""
    property Item shortcutTarget: null
    property bool nightLightEnabled: false
    property bool nightLightBusy: false
    property int _lastAppliedTemp: -1
    readonly property string activeSection: "Display"
    readonly property var actionLabels: []
    readonly property string footerStatus: ""
    readonly property bool footerDirty: false
    readonly property bool footerError: false
    function canActivate(label) { return false }
    function activateAction(label) { }
    function reveal(id, section) {
        var row = nightLightForm.reveal(id)
        if (row) {
            scroll.contentY = Math.max(0, Math.min(row.mapToItem(body, 0, 0).y, scroll.contentHeight - scroll.height))
            return row
        }
        return null
    }

    function refreshNightLight() {
        if (!nlCheck.running) nlCheck.running = true
    }

    function setNightLight(enabled) {
        if (nightLightBusy) return
        nightLightBusy = true
        nlAction.command = [Env.binDir + "/nightlight_toggle.sh", enabled ? "--on" : "--off"]
        nlAction.running = true
    }

    Component.onCompleted: {
        Brightness.acquire()
        _lastAppliedTemp = Number(SettingsStore.savedValues.NIGHT_LIGHT_TEMPERATURE || -1)
        refreshNightLight()
    }
    Component.onDestruction: Brightness.release()

    Connections {
        target: SettingsStore
        function onSavedValuesChanged() {
            var nextTemp = Number(SettingsStore.savedValues.NIGHT_LIGHT_TEMPERATURE || -1)
            if (nextTemp > 0 && nextTemp !== root._lastAppliedTemp) {
                root._lastAppliedTemp = nextTemp
                if (root.nightLightEnabled && !nlAction.running) {
                    root.nightLightBusy = true
                    nlAction.command = [Env.binDir + "/nightlight_toggle.sh", "--restore"]
                    nlAction.running = true
                }
            }
        }
    }

    Process {
        id: nlCheck
        command: [Env.binDir + "/nightlight_toggle.sh", "--check"]
        onExited: code => {
            root.nightLightEnabled = (code === 0)
        }
    }

    Process {
        id: nlAction
        onExited: {
            root.nightLightBusy = false
            root.refreshNightLight()
        }
    }

    Column {
        anchors.fill: parent
        spacing: Theme.spaceMd

        Text {
            text: "Display"
            color: Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize + 5
            font.weight: Font.DemiBold
        }

        Flickable {
            id: scroll
            width: parent.width
            height: Math.max(0, parent.height - y)
            contentWidth: width
            contentHeight: body.implicitHeight + Theme.spaceLg
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: Motion.HScrollBar {}

            Column {
                id: body
                width: Math.min(760, scroll.width - 12)
                x: Math.max(0, (scroll.width - width) / 2)
                spacing: Theme.sectionGap

                SettingsSectionCard {
                    width: body.width
                    title: "Brightness"
                    Text {
                        visible: Brightness.level < 0
                        width: parent.width
                        text: "No built-in display backlight detected."
                        color: Theme.fgDescription
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                    Row {
                        visible: Brightness.level >= 0
                        width: parent.width
                        spacing: Theme.spaceMd
                        SettingsSlider {
                            width: Math.max(120, parent.width - 64 - parent.spacing)
                            from: 1
                            to: 100
                            stepSize: 1
                            value: Math.max(1, Brightness.level)
                            onMoved: Brightness.change("brightnessctl set " + Math.round(value) + "%")
                        }
                        Text {
                            width: 56
                            anchors.verticalCenter: parent.verticalCenter
                            horizontalAlignment: Text.AlignRight
                            text: Brightness.level + "%"
                            color: Theme.fg
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize
                            font.weight: Font.Medium
                        }
                    }
                }

                SettingsSectionCard {
                    width: body.width
                    title: "Night Light"
                    Row {
                        width: parent.width
                        spacing: Theme.spaceMd
                        Column {
                            width: Math.max(0, parent.width - nlSwitch.width - parent.spacing)
                            spacing: 2
                            Text {
                                width: parent.width
                                text: "Night Light"
                                color: Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize + 1
                                font.weight: Font.DemiBold
                            }
                            Text {
                                width: parent.width
                                text: "Reduce blue light using hyprsunset or gammastep."
                                color: Theme.fgDescription
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 1
                                wrapMode: Text.Wrap
                            }
                        }
                        SettingsSwitch {
                            id: nlSwitch
                            width: 64
                            anchors.verticalCenter: parent.verticalCenter
                            enabled: !root.nightLightBusy
                            checked: root.nightLightEnabled
                            shortcutTarget: root.shortcutTarget
                            Accessible.name: "Night Light"
                            onToggled: value => root.setNightLight(value)
                        }
                    }
                    GeneralSettingsForm {
                        id: nightLightForm
                        width: parent.width
                        category: "Display"
                        group: "Night Light"
                        shortcutTarget: root.shortcutTarget
                        highlightedId: root.highlightedId
                    }
                }
            }
        }
    }
}
