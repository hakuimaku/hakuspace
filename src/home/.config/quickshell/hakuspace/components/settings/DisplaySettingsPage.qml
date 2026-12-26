import QtQuick
import QtQuick.Controls
import "../../services"
import "../motion" as Motion
import "../../config/UiCatalog.js" as UiCatalog

Item {
    id: root
    property string highlightedId: ""
    property Item shortcutTarget: null
    readonly property var selectedMonitor: DisplayService.selectedMonitor
    readonly property var scaleOptions: {
        const values = [1, 1.25, 1.5, 1.75, 2]
        if (selectedMonitor && !values.includes(Number(selectedMonitor.scale))) values.push(Number(selectedMonitor.scale))
        return values.sort((a, b) => a - b).map(v => ({value: v, label: v.toFixed(2).replace(/0$/, "") + "×"}))
    }
    readonly property bool monitorEditable: WM.supportsDynamicDisplay && DisplayService.available && !DisplayService.anyBusy
    readonly property bool projectionEditable: !!DisplayService.projectionStatus.ok && !!DisplayService.projectionStatus.connected
        && !DisplayService.anyBusy
    readonly property string activeSection: "Display"
    readonly property var actionLabels: []
    readonly property string footerStatus: ""
    readonly property bool footerDirty: DisplayService.dirty
    readonly property bool footerError: !!DisplayService.anyError

    function canActivate(label) { return false }
    function activateAction(label) { }
    function reveal(id, section) {
        const row = nightLightForm.reveal(id)
        if (row) {
            scroll.contentY = Math.max(0, Math.min(row.mapToItem(body, 0, 0).y, scroll.contentHeight - scroll.height))
            return row
        }
        return null
    }

    function refreshDisplay() {
        if (!visible) return
        DisplayService.refresh()
        DisplayService.refreshProjection()
        DisplayService.refreshNightLight()
    }

    onVisibleChanged: refreshDisplay()
    Component.onCompleted: {
        Brightness.acquire()
        refreshDisplay()
    }
    Component.onDestruction: Brightness.release()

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
                    title: "Monitor"
                    Text {
                        visible: !root.selectedMonitor
                        width: parent.width
                        text: DisplayService.loading
                            ? "Loading…"
                            : (WM.labwcSession
                                ? "Monitor settings on LabWC are not managed by Hikai. Classic mode is recommended on LabWC."
                                : "No monitor available")
                        color: Theme.fgDescription
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize
                        wrapMode: Text.Wrap
                    }
                    SettingsChoiceRow {
                        visible: DisplayService.monitors.length > 1
                        width: parent.width
                        options: DisplayService.monitors.map(m => ({value: m.name, label: m.name, subtitle: m.description || ""}))
                        value: DisplayService.draftMonitorName
                        enabled: root.monitorEditable && !DisplayService.monitorDirty
                        disabledOpacity: 1
                        shortcutTarget: root.shortcutTarget
                        Accessible.name: "Monitor"
                        onChosen: value => DisplayService.selectMonitor(value)
                    }
                    Text {
                        visible: DisplayService.monitors.length === 1
                        width: parent.width
                        text: root.selectedMonitor ? root.selectedMonitor.name + " · " + root.selectedMonitor.width + "×" + root.selectedMonitor.height + " @ " + Number(root.selectedMonitor.refreshRate).toFixed(2).replace(/\.?0+$/, "") + " Hz" : ""
                        color: Theme.fg
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }
                    Column {
                        visible: !!root.selectedMonitor
                        width: parent.width
                        spacing: Theme.spaceSm
                        Text {
                            text: "Resolution & Refresh"
                            color: Theme.fgDescription
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 1
                        }
                        SettingsChoiceRow {
                            width: parent.width
                            options: root.selectedMonitor ? root.selectedMonitor.modes : []
                            value: DisplayService.draftMode
                            enabled: root.monitorEditable
                            disabledOpacity: 1
                            shortcutTarget: root.shortcutTarget
                            Accessible.name: "Resolution & Refresh"
                            onChosen: value => DisplayService.setDraftMode(value)
                        }
                        Text {
                            text: "Scale"
                            color: Theme.fgDescription
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 1
                        }
                        SettingsChoiceRow {
                            width: parent.width
                            options: root.scaleOptions
                            value: DisplayService.draftScale
                            enabled: root.monitorEditable
                            disabledOpacity: 1
                            shortcutTarget: root.shortcutTarget
                            Accessible.name: "Scale"
                            onChosen: value => DisplayService.setDraftScale(Number(value))
                        }
                        SettingsActionButton {
                            width: Math.max(108, implicitWidth)
                            height: Theme.controlHeight
                            text: DisplayService.busy ? "Applying…" : "Apply"
                            idleColor: Theme.surfaceControl
                            selected: enabled
                            activeFocusOnTab: enabled
                            focused: activeFocus
                            Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                            enabled: root.monitorEditable && DisplayService.canApplyMonitor
                            disabledOpacity: DisplayService.canApplyMonitor ? 1 : Theme.disabledOpacity
                            onClicked: DisplayService.applyMonitorDraft()
                            Keys.onReturnPressed: clicked()
                            Keys.onSpacePressed: clicked()
                        }
                    }
                    Text {
                        visible: DisplayService.error.length > 0
                        width: parent.width
                        text: DisplayService.error
                        color: Theme.danger
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                        wrapMode: Text.Wrap
                    }
                }
                SettingsSectionCard {
                    width: body.width
                    title: "Display Projection"
                    SettingsChoiceRow {
                        width: parent.width
                        options: UiCatalog.actionMenuDisplayShareModes
                            .filter(m => m.id === DisplayService.draftProjectionMode || DisplayService.projectionModeAvailable(m.id))
                            .map(m => ({value: m.id, label: m.label, icon: m.icon}))
                        value: DisplayService.draftProjectionMode
                        enabled: root.projectionEditable
                        disabledOpacity: DisplayService.projectionStatus.connected ? 1 : Theme.disabledOpacity
                        shortcutTarget: root.shortcutTarget
                        Accessible.name: "Display Projection"
                        onChosen: value => DisplayService.setDraftProjectionMode(value)
                    }
                    SettingsActionButton {
                        width: Math.max(108, implicitWidth)
                        height: Theme.controlHeight
                        text: DisplayService.projectionBusy ? "Applying…" : "Apply"
                        idleColor: Theme.surfaceControl
                        selected: enabled
                        activeFocusOnTab: enabled
                        focused: activeFocus
                        Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                        enabled: root.projectionEditable && DisplayService.projectionDirty && DisplayService.projectionDraftAvailable
                        disabledOpacity: DisplayService.projectionDirty ? 1 : Theme.disabledOpacity
                        onClicked: DisplayService.applyProjectionDraft()
                        Keys.onReturnPressed: clicked()
                        Keys.onSpacePressed: clicked()
                    }
                    Text {
                        visible: text.length > 0
                        width: parent.width
                        text: DisplayService.projectionError || (DisplayService.projectionLoading ? "Loading…"
                            : !DisplayService.projectionStatus.connected ? "No external display" : "")
                        color: DisplayService.projectionError ? Theme.danger : Theme.fgDescription
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                        wrapMode: Text.Wrap
                    }
                }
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
                            enabled: !DisplayService.nightLightBusy
                            disabledOpacity: 1
                            checked: DisplayService.nightLightEnabled
                            shortcutTarget: root.shortcutTarget
                            Accessible.name: "Night Light"
                            onToggled: value => DisplayService.setNightLight(value)
                        }
                    }
                    Text {
                        visible: text.length > 0
                        width: parent.width
                        text: DisplayService.nightLightError
                        color: Theme.danger
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                        wrapMode: Text.Wrap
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
