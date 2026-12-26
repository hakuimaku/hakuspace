import QtQuick
import QtQuick.Controls
import Quickshell.Io
import "../../services"
import "../motion" as Motion
import "../../config/UiCatalog.js" as UiCatalog

Item {
    id: root
    property string highlightedId: ""
    property Item shortcutTarget: null
    property bool _displayAcquired: false
    property string monitorName: ""
    property string draftMode: ""
    property real draftScale: 1
    property var projectionStatus: ({})
    property string projectionMode: ""
    property string projectionError: ""
    property bool projectionBusy: false
    readonly property var selectedMonitor: DisplayService.monitors.find(m => m.name === monitorName) || null
    readonly property string liveMode: selectedMonitor && selectedMonitor.width
        ? selectedMonitor.width + "x" + selectedMonitor.height + "@" + Number(selectedMonitor.refreshRate).toFixed(2) + "Hz" : ""
    readonly property var scaleOptions: {
        var values = [1, 1.25, 1.5, 1.75, 2]
        if (selectedMonitor && !values.includes(Number(selectedMonitor.scale))) values.push(Number(selectedMonitor.scale))
        return values.sort((a, b) => a - b).map(v => ({value: v, label: v.toFixed(2).replace(/0$/, "") + "×"}))
    }
    function resetDraft() {
        draftMode = liveMode || (selectedMonitor && selectedMonitor.modes[0]) || ""
        draftScale = selectedMonitor ? Number(selectedMonitor.scale) : 1
    }
    function syncDisplay() {
        if (visible && !_displayAcquired) {
            _displayAcquired = true
            DisplayService.acquire()
            refreshProjection()
        } else if (!visible && _displayAcquired) {
            _displayAcquired = false
            DisplayService.release()
        }
    }
    function refreshProjection() {
        if (!projectionCheck.running && !projectionBusy) projectionCheck.running = true
    }
    onVisibleChanged: syncDisplay()
    onSelectedMonitorChanged: resetDraft()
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
        syncDisplay()
        _lastAppliedTemp = Number(SettingsStore.savedValues.NIGHT_LIGHT_TEMPERATURE || -1)
        refreshNightLight()
    }
    Component.onDestruction: {
        Brightness.release()
        if (_displayAcquired) DisplayService.release()
    }
    Connections {
        target: DisplayService
        function onMonitorsChanged() {
            if (!DisplayService.monitors.some(m => m.name === root.monitorName)) {
                var monitor = DisplayService.monitors.find(m => m.focused) || DisplayService.monitors[0]
                root.monitorName = monitor ? monitor.name : ""
            }
            root.resetDraft()
        }
    }
    Process {
        id: projectionCheck
        command: ["python3", Env.binDir + "/display_share_ctl.py", "status", "--json"]
        stdout: StdioCollector { id: projectionStatusOut }
        stderr: StdioCollector { id: projectionStatusErr }
        onExited: code => {
            try {
                root.projectionStatus = JSON.parse(projectionStatusOut.text)
                root.projectionMode = root.projectionStatus.activeMode || ""
                if (code !== 0) root.projectionError = root.projectionStatus.error || "Projection unavailable"
            } catch (e) { root.projectionError = projectionStatusErr.text.trim() || "Projection unavailable" }
        }
    }
    Process {
        id: projectionApply
        stdout: StdioCollector { id: projectionApplyOut }
        stderr: StdioCollector { id: projectionApplyErr }
        onExited: code => {
            root.projectionBusy = false
            root.projectionError = code === 0 ? "" : projectionApplyErr.text.trim() || projectionApplyOut.text.trim() || "Projection failed"
            root.refreshProjection()
            DisplayService.refresh()
        }
    }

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
                        value: root.monitorName
                        enabled: !DisplayService.busy && !DisplayService.loading && !root.projectionBusy
                        disabledOpacity: 1
                        shortcutTarget: root.shortcutTarget
                        Accessible.name: "Monitor"
                        onChosen: value => root.monitorName = value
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
                            value: root.draftMode
                            enabled: !DisplayService.busy && !DisplayService.loading && !root.projectionBusy
                            disabledOpacity: 1
                            shortcutTarget: root.shortcutTarget
                            Accessible.name: "Resolution & Refresh"
                            onChosen: value => root.draftMode = value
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
                            value: root.draftScale
                            enabled: !DisplayService.busy && !DisplayService.loading && !root.projectionBusy
                            disabledOpacity: 1
                            shortcutTarget: root.shortcutTarget
                            Accessible.name: "Scale"
                            onChosen: value => root.draftScale = Number(value)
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
                            enabled: !!root.selectedMonitor && !!root.draftMode && !DisplayService.busy && !DisplayService.loading && !root.projectionBusy
                                && (root.draftMode !== root.liveMode || root.draftScale !== Number(root.selectedMonitor.scale))
                            disabledOpacity: root.selectedMonitor && root.draftMode
                                && (root.draftMode !== root.liveMode || root.draftScale !== Number(root.selectedMonitor.scale)) ? 1 : Theme.disabledOpacity
                            onClicked: DisplayService.apply(root.monitorName, root.draftMode, root.draftScale)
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
                        options: UiCatalog.actionMenuDisplayShareModes.map(m => ({value: m.id, label: m.label, icon: m.icon}))
                        value: root.projectionMode
                        enabled: !!root.projectionStatus.ok && !!root.projectionStatus.connected && !root.projectionBusy && !projectionCheck.running && !DisplayService.busy
                        disabledOpacity: (!!root.projectionStatus.ok && !!root.projectionStatus.connected) ? 1 : Theme.disabledOpacity
                        shortcutTarget: root.shortcutTarget
                        Accessible.name: "Display Projection"
                        onChosen: value => root.projectionMode = value
                    }
                    SettingsActionButton {
                        width: Math.max(108, implicitWidth)
                        height: Theme.controlHeight
                        text: root.projectionBusy ? "Applying…" : "Apply"
                        idleColor: Theme.surfaceControl
                        selected: enabled
                        activeFocusOnTab: enabled
                        focused: activeFocus
                        Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                        enabled: !root.projectionBusy && !DisplayService.busy && !DisplayService.loading && !projectionCheck.running
                            && root.projectionMode !== root.projectionStatus.activeMode
                            && (root.projectionStatus.modes || []).some(m => m.id === root.projectionMode && m.available)
                        disabledOpacity: root.projectionMode !== root.projectionStatus.activeMode
                            && (root.projectionStatus.modes || []).some(m => m.id === root.projectionMode && m.available) ? 1 : Theme.disabledOpacity
                        onClicked: {
                            root.projectionBusy = true
                            root.projectionError = ""
                            projectionApply.command = ["python3", Env.binDir + "/display_share_ctl.py", "apply", root.projectionMode]
                            projectionApply.running = true
                        }
                        Keys.onReturnPressed: clicked()
                        Keys.onSpacePressed: clicked()
                    }
                    Text {
                        visible: root.projectionError.length > 0 || !root.projectionStatus.connected
                        width: parent.width
                        text: root.projectionError || "No external display"
                        color: root.projectionError ? Theme.danger : Theme.fgDescription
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
                            enabled: !root.nightLightBusy
                            disabledOpacity: 1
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
