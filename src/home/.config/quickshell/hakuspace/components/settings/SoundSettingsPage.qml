import QtQuick
import QtQuick.Controls
import Quickshell
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"
import "../motion" as Motion

Item {
    id: root
    property string highlightedId: ""
    property Item shortcutTarget: null
    readonly property string activeSection: "Sound"
    readonly property var actionLabels: []
    readonly property string footerStatus: ""
    readonly property bool footerDirty: false
    readonly property bool footerError: false
    function canActivate(label) { return false }
    function activateAction(label) { }
    function reveal(id, section) {
        var row = soundEffectsForm.reveal(id)
        if (row) {
            scroll.contentY = Math.max(0, Math.min(row.mapToItem(body, 0, 0).y, scroll.contentHeight - scroll.height))
            return row
        }
        return null
    }

    property bool subscribed: false
    function syncSubscription() {
        if (visible === subscribed) return
        subscribed = visible
        if (subscribed) DeviceHubService.acquire()
        else DeviceHubService.release()
    }
    onVisibleChanged: syncSubscription()
    Component.onCompleted: syncSubscription()
    Component.onDestruction: if (subscribed) DeviceHubService.release()

    function nextOutput(stream) {
        var sinks = DeviceHubService.sinks
        var index = sinks.findIndex(sink => String(sink.id) === String(stream.sinkId))
        if (sinks.length > 1) DeviceHubService.moveStreamToSink(stream.id, sinks[(index + 1) % sinks.length].name)
    }

    Column {
        anchors.fill: parent
        spacing: Theme.spaceMd

        Text {
            text: "Sound"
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
                    title: "Output Devices"
                    Text {
                        visible: DeviceHubService.sinks.length === 0
                        width: parent.width
                        text: DeviceHubService.error || "No audio output devices found."
                        color: Theme.fgDescription
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                        wrapMode: Text.Wrap
                    }
                    Repeater {
                        model: DeviceHubService.sinks
                        delegate: Column {
                            id: sinkRow
                            required property var modelData
                            width: parent.width
                            spacing: Theme.spaceSm
                            Row {
                                width: parent.width
                                spacing: Theme.spaceSm
                                SettingsActionButton {
                                    width: Math.max(100, parent.width - 160 - parent.spacing * 2)
                                    height: 36
                                    icon: sinkRow.modelData.isDefault ? UiCatalog.icons.check : ""
                                    text: sinkRow.modelData.description
                                    fontSize: Math.max(10, Theme.fontSize - 1)
                                    idleColor: Theme.surfaceSubtle(1.2)
                                    selectedColor: Theme.accent
                                    selectedForegroundColor: Theme.onAccentColor
                                    selected: !!sinkRow.modelData.isDefault
                                    onClicked: DeviceHubService.setDefaultSink(sinkRow.modelData.name)
                                }
                                SettingsActionButton {
                                    width: 72
                                    height: 36
                                    text: sinkRow.modelData.muted ? "Muted" : "Mute"
                                    fontSize: Math.max(10, Theme.fontSize - 2)
                                    selected: !!sinkRow.modelData.muted
                                    onClicked: DeviceHubService.toggleSinkMute(sinkRow.modelData.name)
                                }
                                Text {
                                    width: 48
                                    height: 36
                                    horizontalAlignment: Text.AlignRight
                                    verticalAlignment: Text.AlignVCenter
                                    text: (sinkRow.modelData.volumePercent || 0) + "%"
                                    color: Theme.fgDim
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSize - 1
                                }
                            }
                            SettingsSlider {
                                width: parent.width
                                from: 0
                                to: 150
                                stepSize: 1
                                value: sinkRow.modelData.volumePercent || 0
                                onPressedChanged: if (pressed) DeviceHubService.beginDrag(); else DeviceHubService.endDrag()
                                onMoved: DeviceHubService.setSinkVolume(sinkRow.modelData.name, value)
                            }
                        }
                    }
                }

                SettingsSectionCard {
                    width: body.width
                    title: "Input Devices"
                    Text {
                        visible: DeviceHubService.sources.length === 0
                        width: parent.width
                        text: "No audio input devices found."
                        color: Theme.fgDescription
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }
                    Repeater {
                        model: DeviceHubService.sources
                        delegate: Column {
                            id: sourceRow
                            required property var modelData
                            width: parent.width
                            spacing: Theme.spaceSm
                            Row {
                                width: parent.width
                                spacing: Theme.spaceSm
                                SettingsActionButton {
                                    width: Math.max(100, parent.width - 160 - parent.spacing * 2)
                                    height: 36
                                    icon: sourceRow.modelData.isDefault ? UiCatalog.icons.check : ""
                                    text: sourceRow.modelData.description
                                    fontSize: Math.max(10, Theme.fontSize - 1)
                                    idleColor: Theme.surfaceSubtle(1.2)
                                    selectedColor: Theme.accent
                                    selectedForegroundColor: Theme.onAccentColor
                                    selected: !!sourceRow.modelData.isDefault
                                    onClicked: DeviceHubService.setDefaultSource(sourceRow.modelData.name)
                                }
                                SettingsActionButton {
                                    width: 72
                                    height: 36
                                    text: sourceRow.modelData.muted ? "Muted" : "Mute"
                                    fontSize: Math.max(10, Theme.fontSize - 2)
                                    selected: !!sourceRow.modelData.muted
                                    onClicked: DeviceHubService.toggleSourceMute(sourceRow.modelData.name)
                                }
                                Text {
                                    width: 48
                                    height: 36
                                    horizontalAlignment: Text.AlignRight
                                    verticalAlignment: Text.AlignVCenter
                                    text: (sourceRow.modelData.volumePercent || 0) + "%"
                                    color: Theme.fgDim
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSize - 1
                                }
                            }
                            SettingsSlider {
                                width: parent.width
                                from: 0
                                to: 150
                                stepSize: 1
                                value: sourceRow.modelData.volumePercent || 0
                                onPressedChanged: if (pressed) DeviceHubService.beginDrag(); else DeviceHubService.endDrag()
                                onMoved: DeviceHubService.setSourceVolume(sourceRow.modelData.name, value)
                            }
                        }
                    }
                }

                SettingsSectionCard {
                    width: body.width
                    title: "Applications"
                    Text {
                        visible: DeviceHubService.streams.length === 0
                        width: parent.width
                        text: DeviceHubService.error || "No active audio streams"
                        color: Theme.fgDescription
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                        wrapMode: Text.Wrap
                    }
                    Repeater {
                        model: DeviceHubService.streams
                        delegate: Column {
                            id: streamRow
                            required property var modelData
                            width: parent.width
                            spacing: Theme.spaceSm
                            Row {
                                width: parent.width
                                spacing: Theme.spaceSm
                                Column {
                                    width: Math.max(100, parent.width - 136 - parent.spacing * 2)
                                    spacing: 1
                                    Text {
                                        width: parent.width
                                        text: streamRow.modelData.appName
                                        color: Theme.fg
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize
                                        font.weight: Font.Medium
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        visible: !!(streamRow.modelData.mediaName)
                                        width: parent.width
                                        text: streamRow.modelData.mediaName || ""
                                        color: Theme.fgDescription
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize - 2
                                        elide: Text.ElideRight
                                    }
                                }
                                SettingsActionButton {
                                    width: 72
                                    height: 32
                                    text: streamRow.modelData.muted ? "Muted" : "Mute"
                                    fontSize: Math.max(10, Theme.fontSize - 2)
                                    selected: !!streamRow.modelData.muted
                                    onClicked: DeviceHubService.toggleStreamMute(streamRow.modelData.id)
                                }
                                Text {
                                    width: 48
                                    height: 32
                                    horizontalAlignment: Text.AlignRight
                                    verticalAlignment: Text.AlignVCenter
                                    text: (streamRow.modelData.volumePercent || 0) + "%"
                                    color: Theme.fgDim
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSize - 1
                                }
                            }
                            SettingsSlider {
                                width: parent.width
                                from: 0
                                to: 150
                                stepSize: 1
                                value: streamRow.modelData.volumePercent || 0
                                onPressedChanged: if (pressed) DeviceHubService.beginDrag(); else DeviceHubService.endDrag()
                                onMoved: DeviceHubService.setStreamVolume(streamRow.modelData.id, value)
                            }
                            SettingsActionButton {
                                width: Math.min(parent.width, implicitWidth)
                                height: Theme.controlHeight
                                icon: UiCatalog.icons.volumeHigh
                                text: streamRow.modelData.sinkName || "Output"
                                tooltip: "Switch output"
                                enabled: DeviceHubService.sinks.length > 1 && !DeviceHubService.actionBusy
                                disabledOpacity: (DeviceHubService.sinks.length > 1) ? 1 : Theme.disabledOpacity
                                onClicked: root.nextOutput(streamRow.modelData)
                            }
                        }
                    }
                }

                SettingsSectionCard {
                    width: body.width
                    title: "Sound Effects"
                    GeneralSettingsForm {
                        id: soundEffectsForm
                        width: parent.width
                        category: "Sound"
                        group: "Sound Effects"
                        shortcutTarget: root.shortcutTarget
                        highlightedId: root.highlightedId
                    }
                }

                SettingsActionButton {
                    width: 190
                    height: 38
                    icon: UiCatalog.icons.volumeHigh
                    text: "Open Pavucontrol"
                    fontSize: Math.max(10, Theme.fontSize - 1)
                    activeFocusOnTab: true
                    focused: activeFocus
                    onClicked: UiState.runExternalFromSettings("Sound", ["pavucontrol"])
                    Keys.onReturnPressed: clicked()
                    Keys.onSpacePressed: clicked()
                }
            }
        }
    }
}
