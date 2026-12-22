import QtQuick
import QtQuick.Controls
import Quickshell.Io
import "../../services"
import "../../config/UiCatalog.js" as UiCatalog
import "../motion" as Motion
import "../ui" as UI

FocusScope {
    id: root
    signal closeRequested()
    signal actionRequested(string key)
    signal powerActionRequested(string id)
    signal settingsRequested(string category)

    property int selectedIndex: 0
    property int preferredColumn: 0
    property bool keyboardCursor: false
    property var toggleStates: ({})
    property string errorMessage: ""
    property string statusOutput: ""
    property bool powerMenuOpen: false
    property bool wifiMenuOpen: false
    readonly property bool menuOpen: powerMenuOpen || wifiMenuOpen
    readonly property string wifiTooltip: "Wi-Fi · " + (NetworkService.active ? NetworkService.active.ssid : NetworkService.enabled ? "On" : "Off")
    property Item hoveredTooltipTarget: null
    property string hoveredTooltipText: ""

    readonly property var actions: UiCatalog.controlCenterActions
    readonly property var powerActions: UiCatalog.actionMenuPowerActions

    readonly property int columnCount: 8
    readonly property int actionColumns: columnCount / 2
    readonly property real halfWidth: (width - cellSpacing) / 2
    readonly property int rowCount: 3
    readonly property real cellSpacing: Theme.spaceMd
    readonly property real cellWidth: Math.max(1, (width - (columnCount - 1) * cellSpacing) / columnCount)
    readonly property real cellHeight: Math.max(1, (height - (rowCount - 1) * cellSpacing) / rowCount)

    property bool servicesSubscribed: false
    property int displayBrightness: 0
    property bool brightnessWriting: false
    property int pendingBrightness: -1
    property int lastWrittenBrightness: -1
    property int displayVolume: 0
    property bool volumeWriting: false
    property int pendingVolume: -1
    property int lastWrittenVolume: -1

    readonly property int backendBrightness: Brightness.level
    readonly property int backendVolume: Audio.volume
    readonly property bool backlightAvailable: backendBrightness >= 0
    readonly property bool audioAvailable: backendVolume >= 0
    readonly property var brightnessIcons: ["", "", "", "", "", "", "", "", ""]
    readonly property string brightnessIcon: brightnessIcons[Math.max(0, Math.min(8, Math.floor((displayBrightness / 100) * 9)))]
    readonly property string volumeIcon: Audio.muted ? "󰝟"
        : displayVolume > 60 ? "" : (displayVolume > 30 ? "" : "")
    readonly property var powerProfileIcons: ({performance: "", balanced: "", "power-saver": ""})
    readonly property string powerProfileLabel: PpdProfile.profile === "performance" ? "Performance"
        : PpdProfile.profile === "balanced" ? "Balanced"
        : PpdProfile.profile === "power-saver" ? "Power Saver"
        : "Power Profile"

    component ControlTile: UI.Button {
        id: controlTile
        property string tileIcon: ""
        property string tileLabel: ""
        property string settingsCategory: ""
        property real iconOffset: 0
        text: ""
        width: root.cellWidth
        height: root.cellHeight
        radius: Theme.radius
        idleColor: Theme.hoverMuted
        foregroundColor: Theme.accent
        hoverColor: selected ? selectedColor : idleColor
        hoverForegroundColor: selected ? selectedForegroundColor : foregroundColor
        pressedColor: Qt.darker(Theme.accent, 1.16)
        pressedForegroundColor: Theme.onAccentColor
        selectedColor: Theme.accent
        selectedForegroundColor: Theme.onAccentColor
        focusColor: Theme.accent
        focusForegroundColor: Theme.onAccentColor
        border.width: 0
        hoverScaleDelta: Theme.controlHoverScaleDelta
        pressScaleDelta: Theme.controlPressScaleDelta
        activeFocusOnTab: false
        focused: false
        interactive: !root.menuOpen

        Text {
            anchors.centerIn: parent
            anchors.horizontalCenterOffset: controlTile.iconOffset
            text: controlTile.tileIcon
            font.family: Theme.iconFontFamily
            font.pixelSize: Math.max(32, Math.round(Theme.fontSize * 2.4))
            color: controlTile.foreground
        }

        // Track hover passively so disabled tiles (e.g. Dockbar in Taskbar mode) still show tooltips.
        HoverHandler {
            id: tileHover
            enabled: !root.menuOpen
            onHoveredChanged: {
                if (hovered) root.setHoverTooltip(controlTile, controlTile.tileLabel)
                else root.clearHoverTooltip(controlTile)
            }
        }

        TapHandler {
            acceptedButtons: Qt.RightButton
            enabled: controlTile.settingsCategory.length > 0 && !root.menuOpen
            onTapped: root.settingsRequested(controlTile.settingsCategory)
        }

        Accessible.name: tileLabel
        onTileLabelChanged: {
            if (tileHover.hovered && root.hoveredTooltipTarget === controlTile)
                root.hoveredTooltipText = tileLabel
        }
    }

    function setHoverTooltip(item, label) {
        hoveredTooltipTarget = item
        hoveredTooltipText = label || ""
    }

    function clearHoverTooltip(item) {
        if (hoveredTooltipTarget === item) {
            hoveredTooltipTarget = null
            hoveredTooltipText = ""
        }
    }

    function forceFocus() { root.forceActiveFocus() }

    function stateFor(key) {
        if (key === "wifi") return {available: NetworkService.available, enabled: NetworkService.enabled}
        if (key === "bluetooth") return {available: BluetoothService.available, enabled: BluetoothService.powered}
        if (key === "dnd") return {available: true, enabled: NotificationStore.dnd}
        if (key === "dockbar" && ChromeLayout.taskbarMode)
            return {available: false, enabled: AppState.dockbarManualState}
        return toggleStates[key] || { available: false, enabled: false }
    }

    function syncSubscriptions() {
        var active = visible
        if (active === servicesSubscribed) return
        servicesSubscribed = active
        if (active) {
            Brightness.acquire()
            Audio.acquire()
            PpdProfile.acquire()
            NetworkService.acquire()
            BluetoothService.acquire()
        } else {
            Brightness.release()
            Audio.release()
            PpdProfile.release()
            NetworkService.release()
            BluetoothService.release()
        }
    }

    onVisibleChanged: {
        syncSubscriptions()
        if (!visible) {
            powerMenuOpen = false
            closeWifiMenu(false)
            hoveredTooltipTarget = null
            hoveredTooltipText = ""
            controlTooltip.resetImmediate()
        }
    }

    onBackendBrightnessChanged: {
        if (!brightnessSlider.dragging && !brightnessWriting && backendBrightness >= 0)
            displayBrightness = Math.max(0, Math.min(100, backendBrightness))
    }

    onBackendVolumeChanged: {
        if (!volumeSlider.dragging && !volumeWriting && backendVolume >= 0)
            displayVolume = Math.max(0, Math.min(100, backendVolume))
    }

    // Refresh toggle states from system owners after each completed toggle.
    function refresh() {
        statusOutput = ""
        statusProc.running = true
    }

    function levelCommand(kind, target) {
        return kind === "brightness"
            ? ["brightnessctl", "-n2", "set", target + "%"]
            : ["wpctl", "set-volume", "-l", "1.0", "@DEFAULT_AUDIO_SINK@", target + "%"]
    }

    // Coalesce continuous slider drags to the latest target without dropping the final step.
    function queueLevel(kind, nextValue) {
        var isBrightness = kind === "brightness"
        if (isBrightness ? !backlightAvailable : !audioAvailable) return
        var target = Math.max(0, Math.min(100, Math.round(nextValue)))
        var proc = isBrightness ? brightnessWriteProc : volumeWriteProc
        if (isBrightness) {
            displayBrightness = target
            brightnessWriting = true
            if (proc.running) { pendingBrightness = target; return }
            pendingBrightness = -1
            lastWrittenBrightness = target
        } else {
            displayVolume = target
            volumeWriting = true
            if (proc.running) { pendingVolume = target; return }
            pendingVolume = -1
            lastWrittenVolume = target
        }
        proc.command = levelCommand(kind, target)
        proc.running = true
    }

    function finishLevel(kind) {
        var isBrightness = kind === "brightness"
        var pending = isBrightness ? pendingBrightness : pendingVolume
        var last = isBrightness ? lastWrittenBrightness : lastWrittenVolume
        if (pending >= 0 && pending !== last) {
            if (isBrightness) { pendingBrightness = -1; lastWrittenBrightness = pending }
            else { pendingVolume = -1; lastWrittenVolume = pending }
            var proc = isBrightness ? brightnessWriteProc : volumeWriteProc
            proc.command = levelCommand(kind, pending)
            proc.running = true
            return
        }
        if (isBrightness) {
            pendingBrightness = -1
            brightnessWriting = false
            Brightness.refresh()
        } else {
            pendingVolume = -1
            volumeWriting = false
            Audio.refresh()
        }
    }

    function toggleMute() {
        if (!audioAvailable || muteProc.running) return
        muteProc.running = true
    }

    function toggleWifiMenu() {
        if (wifiMenuOpen) { closeWifiMenu(true); return }
        closePowerMenu(false)
        hoveredTooltipTarget = null
        wifiMenuOpen = true
        wifiDroplist.forceActiveFocus()
    }

    function closeWifiMenu(restoreFocus) {
        wifiMenuOpen = false
        wifiDroplist.reset()
        if (restoreFocus && visible) forceFocus()
    }

    function actionTooltip(action) {
        if (action.key === "wifi") return wifiTooltip
        if (action.key === "dnd") return "DND · " + (NotificationStore.dnd ? "On" : "Off")
        if (action.key === "bluetooth") {
            var connected = BluetoothService.devices.filter(device => device.connected)
            return "Bluetooth · " + (BluetoothService.powered ? (connected.length ? String(connected.length) + " connected" : "On") : "Off")
        }
        if (action.key === "nightLight") return "Night Light · " + (stateFor(action.key).enabled ? "On" : "Off")
        if (action.key === "dockbar" && ChromeLayout.taskbarMode) return "Dockbar (TopBar only)"
        return action.label
    }

    function openPowerMenu() {
        closeWifiMenu(false)
        clearHoverTooltip(powerAnchor)
        powerList.currentIndex = 0
        powerList.forceLayout()
        powerPill.syncTarget(true)
        powerMenuOpen = true
        powerList.forceActiveFocus()
    }

    function closePowerMenu(restoreFocus) {
        if (!powerMenuOpen) return
        powerMenuOpen = false
        if (restoreFocus && root.visible) root.forceFocus()
    }

    function triggerPowerIndex(index) {
        if (index < 0 || index >= powerActions.length) return
        var action = powerActions[index]
        closePowerMenu(false)
        powerActionRequested(action.id)
    }

    function activate(index) {
        if (index >= 0 && index < actions.length) {
            var action = actions[index]
            if (action.key === "wifiExpand") { toggleWifiMenu(); return }
            if (action.key === "wifi") { if (NetworkService.available && !NetworkService.busy && !NetworkService.scanning) NetworkService.setEnabled(!NetworkService.enabled); return }
            if (action.key === "bluetooth") { if (BluetoothService.available) BluetoothService.setPowered(!BluetoothService.powered); return }
            if (action.key === "dnd") { NotificationStore.toggleDnd(); return }
            if (!action.toggle) { actionRequested(action.key); return }
            if (!stateFor(action.key).available || toggleProc.running || statusProc.running) return
            errorMessage = ""
            toggleProc.command = [Env.binDir + "/quick_actions_ctl.py", "toggle", action.key]
            toggleProc.running = true
            return
        }
        if (index === 9) { toggleMute(); return }
        if (index === 10) { powerMenuOpen ? closePowerMenu(true) : openPowerMenu(); return }
        if (index === 11) { if (PpdProfile.profile !== "") PpdProfile.cycle(); return }
        if (index === 12) { actionRequested("settings"); return }
    }

    // The sliders span the right half. Keep left/right for level changes.
    function moveSelection(dx, dy) {
        keyboardCursor = true
        if (selectedIndex < 8) {
            const row = Math.floor(selectedIndex / actionColumns)
            const col = selectedIndex % actionColumns
            preferredColumn = col
            if (dx > 0 && col === actionColumns - 1) selectedIndex = 8 + row
            else if (dx !== 0) {
                preferredColumn = Math.max(0, col + dx)
                selectedIndex = row * actionColumns + preferredColumn
            } else if (row + dy === 2) selectedIndex = 10
            else if (row + dy >= 0) selectedIndex += dy * actionColumns
        } else if (selectedIndex < 10) {
            if (dy < 0) selectedIndex = 8
            else if (dy > 0) selectedIndex = selectedIndex === 8 ? 9 : 11
            else if (selectedIndex === 8) queueLevel("brightness", displayBrightness + dx * 5)
            else queueLevel("volume", displayVolume + dx * 5)
        } else if (dy < 0) {
            selectedIndex = selectedIndex === 10 ? actionColumns + preferredColumn : 9
        } else if (dx !== 0) {
            selectedIndex = Math.max(10, Math.min(12, selectedIndex + dx))
        }
    }

    Component.onCompleted: {
        refresh()
        syncSubscriptions()
        if (backendBrightness >= 0) displayBrightness = Math.max(0, Math.min(100, backendBrightness))
        if (backendVolume >= 0) displayVolume = Math.max(0, Math.min(100, backendVolume))
    }
    Component.onDestruction: {
        powerMenuOpen = false
        if (servicesSubscribed) {
            Brightness.release()
            Audio.release()
            PpdProfile.release()
            NetworkService.release()
            BluetoothService.release()
            servicesSubscribed = false
        }
    }

    Keys.onLeftPressed: event => { moveSelection(-1, 0); event.accepted = true }
    Keys.onRightPressed: event => { moveSelection(1, 0); event.accepted = true }
    Keys.onUpPressed: event => { moveSelection(0, -1); event.accepted = true }
    Keys.onDownPressed: event => { moveSelection(0, 1); event.accepted = true }
    Keys.onReturnPressed: event => { keyboardCursor = true; activate(selectedIndex); event.accepted = true }
    Keys.onEnterPressed: event => { keyboardCursor = true; activate(selectedIndex); event.accepted = true }
    Keys.onSpacePressed: event => { keyboardCursor = true; activate(selectedIndex); event.accepted = true }
    Keys.onEscapePressed: event => {
        if (wifiMenuOpen) { closeWifiMenu(true); event.accepted = true; return }
        if (powerMenuOpen) { closePowerMenu(true); event.accepted = true; return }
        closeRequested()
        event.accepted = true
    }

    Process {
        id: statusProc
        command: [Env.binDir + "/quick_actions_ctl.py", "status"]
        stdout: SplitParser { onRead: data => root.statusOutput += data }
        onExited: (code, status) => {
            if (code !== 0) { root.errorMessage = "Could not read control states"; return }
            try { root.toggleStates = JSON.parse(root.statusOutput.trim()) }
            catch (error) { root.errorMessage = "Invalid control states" }
        }
    }
    Process {
        id: toggleProc
        onExited: (code, status) => {
            if (code !== 0) root.errorMessage = "Could not change action"
            root.refresh()
        }
    }
    Process { id: brightnessWriteProc; onExited: root.finishLevel("brightness") }
    Process { id: volumeWriteProc; onExited: root.finishLevel("volume") }
    Process {
        id: muteProc
        command: ["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"]
        onExited: Audio.refresh()
    }

    Item {
        anchors.fill: parent
        z: root.wifiMenuOpen ? 46 : 0

        Item {
            width: root.halfWidth
            height: root.cellHeight * 2 + root.cellSpacing

            Repeater {
                model: root.actions
                delegate: Item {
                    id: actionCell
                    required property int index
                    required property var modelData
                    x: (index % root.actionColumns) * (root.cellWidth + root.cellSpacing)
                    y: Math.floor(index / root.actionColumns) * (root.cellHeight + root.cellSpacing)
                    width: index === 0 ? root.cellWidth * 2 + root.cellSpacing : root.cellWidth
                    height: root.cellHeight
                    visible: index !== 1

                    ControlTile {
                        id: actionTile
                        anchors.fill: parent
                        readonly property bool cursor: root.keyboardCursor && root.activeFocus && root.selectedIndex === actionCell.index
                        tileIcon: actionCell.modelData.icon
                        tileLabel: root.actionTooltip(actionCell.modelData)
                        iconOffset: actionCell.index === 0 ? -(root.cellWidth + root.cellSpacing) / 2 : 0
                        settingsCategory: ({wifi: "Wi-Fi", bluetooth: "Bluetooth", nightLight: "Display", wallpaper: "Wallpaper"})[actionCell.modelData.key] || ""
                        enabled: !actionCell.modelData.toggle || Boolean(root.stateFor(actionCell.modelData.key).available)
                        selected: Boolean(actionCell.modelData.toggle && root.stateFor(actionCell.modelData.key).enabled) || cursor
                        focused: cursor
                        onClicked: {
                            root.selectedIndex = actionCell.index
                            root.preferredColumn = actionCell.index % root.actionColumns
                            root.activate(actionCell.index)
                        }
                    }

                    UI.Button {
                        visible: actionCell.index === 0
                        anchors.right: parent.right
                        width: root.cellWidth
                        height: parent.height
                        text: ""
                        variant: "ghost"
                        idleColor: "transparent"
                        hoverColor: idleColor
                        focusColor: idleColor
                        foregroundColor: actionTile.foreground
                        hoverForegroundColor: foregroundColor
                        focusForegroundColor: foregroundColor
                        focused: root.keyboardCursor && root.activeFocus && root.selectedIndex === 1
                        border.width: focused ? Theme.controlBorderWidth : 0
                        border.color: foregroundColor
                        interactive: !root.powerMenuOpen
                        activeFocusOnTab: false
                        hoverScaleDelta: Theme.controlHoverScaleDelta
                        Accessible.name: "Wi-Fi networks"
                        onClicked: { root.selectedIndex = 1; root.toggleWifiMenu() }
                        Text {
                            anchors.centerIn: parent
                            text: "󰍝"
                            font.family: Theme.iconFontFamily
                            font.pixelSize: Theme.iconLg * 3
                            font.bold: true
                            color: parent.foreground
                            rotation: root.wifiMenuOpen ? 180 : 0
                            Behavior on rotation { NumberAnimation { duration: HAnimation.fast; easing.type: Easing.OutCubic } }
                        }
                        TapHandler {
                            acceptedButtons: Qt.RightButton
                            enabled: !root.menuOpen
                            onTapped: root.settingsRequested("Wi-Fi")
                        }
                    }
                }
            }
        }

        ControlSlider {
            id: brightnessSlider
            anchors.right: parent.right
            width: root.halfWidth
            height: root.cellHeight
            title: "Backlight"
            onSettingsRequested: root.settingsRequested("Display")
            icon: root.backlightAvailable ? root.brightnessIcon : ""
            valueText: root.backlightAvailable ? root.displayBrightness + "%" : "Unavailable"
            value: root.displayBrightness
            available: root.backlightAvailable
            hoverEnabled: !root.menuOpen
            focused: root.keyboardCursor && root.activeFocus && root.selectedIndex === 8
            onMovedValue: nextValue => {
                root.selectedIndex = 8
                root.queueLevel("brightness", nextValue)
            }
        }

        ControlSlider {
            id: volumeSlider
            anchors.right: parent.right
            y: root.cellHeight + root.cellSpacing
            width: root.halfWidth
            height: root.cellHeight
            title: "Volume"
            onSettingsRequested: root.settingsRequested("Sound")
            icon: root.volumeIcon
            valueText: root.audioAvailable ? (Audio.muted ? "Muted · " + root.displayVolume + "%" : root.displayVolume + "%") : "Unavailable"
            value: root.displayVolume
            available: root.audioAvailable
            hoverEnabled: !root.menuOpen
            focused: root.keyboardCursor && root.activeFocus && root.selectedIndex === 9
            iconInteractive: true
            onIconClicked: {
                root.selectedIndex = 9
                root.toggleMute()
            }
            onMovedValue: nextValue => {
                root.selectedIndex = 9
                root.queueLevel("volume", nextValue)
            }
        }

        Row {
            id: bottomRow
            anchors.bottom: parent.bottom
            width: parent.width
            height: root.cellHeight
            spacing: root.cellSpacing

            Item {
                id: powerAnchor
                width: root.halfWidth
                height: root.cellHeight

                UI.Button {
                    id: powerButton
                    readonly property bool cursor: root.keyboardCursor && root.activeFocus && root.selectedIndex === 10
                    anchors.fill: parent
                    text: ""
                    radius: Theme.radius
                    idleColor: Theme.hoverMuted
                    foregroundColor: Theme.accent
                    hoverColor: selected ? selectedColor : idleColor
                    hoverForegroundColor: selected ? selectedForegroundColor : foregroundColor
                    pressedColor: Qt.darker(Theme.accent, 1.16)
                    pressedForegroundColor: Theme.onAccentColor
                    selectedColor: Theme.accent
                    selectedForegroundColor: Theme.onAccentColor
                    selected: root.powerMenuOpen || cursor
                    focused: cursor
                    focusColor: Theme.accent
                    focusForegroundColor: Theme.onAccentColor
                    border.width: 0
                    hoverScaleDelta: Theme.controlHoverScaleDelta
                    pressScaleDelta: Theme.controlPressScaleDelta
                    activeFocusOnTab: false
                    Accessible.name: "Power"
                    onHoveredChanged: {
                        if (hovered) root.setHoverTooltip(powerAnchor, "Power")
                        else root.clearHoverTooltip(powerAnchor)
                    }
                    onClicked: {
                        root.selectedIndex = 10
                        root.preferredColumn = 0
                        root.powerMenuOpen ? root.closePowerMenu(false) : root.openPowerMenu()
                    }

                    Row {
                        anchors.centerIn: parent
                        // Offset slightly right so the heavier power glyph stays optically centered.
                        anchors.horizontalCenterOffset: Math.round(Theme.fontSize * 0.55)
                        spacing: 10
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "󰐥"
                            font.family: Theme.iconFontFamily
                            font.pixelSize: Math.max(32, Math.round(Theme.fontSize * 2.4))
                            color: powerButton.foreground
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.verticalCenterOffset: 1
                            text: "󰅀"
                            font.family: Theme.iconFontFamily
                            font.pixelSize: Math.max(22, Math.round(Theme.fontSize * 1.65))
                            color: powerButton.foreground
                            transformOrigin: Item.Center
                            rotation: root.powerMenuOpen ? 180 : 0

                            Behavior on rotation {
                                NumberAnimation {
                                    duration: HAnimation.fast
                                    easing.type: Easing.OutCubic
                                }
                            }
                        }
                    }
                }
            }

            ControlTile {
                width: root.cellWidth * 2 + root.cellSpacing
                readonly property bool cursor: root.keyboardCursor && root.activeFocus && root.selectedIndex === 11
                tileIcon: root.powerProfileIcons[PpdProfile.profile] || ""
                tileLabel: "Power · " + root.powerProfileLabel
                settingsCategory: "Power & Session"
                enabled: PpdProfile.profile !== ""
                selected: cursor
                focused: cursor
                onClicked: {
                    root.selectedIndex = 11
                    root.preferredColumn = 2
                    root.activate(11)
                }
            }

            ControlTile {
                width: root.cellWidth * 2 + root.cellSpacing
                readonly property bool cursor: root.keyboardCursor && root.activeFocus && root.selectedIndex === 12
                tileIcon: "󰒓"
                tileLabel: "Settings"
                selected: cursor
                focused: cursor
                onClicked: {
                    root.selectedIndex = 12
                    root.preferredColumn = 3
                    root.activate(12)
                }
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        z: 45
        visible: root.wifiMenuOpen
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: root.closeWifiMenu(true)
    }

    HubWifiDroplist {
        id: wifiDroplist
        z: 50
        y: root.cellHeight + root.cellSpacing
        width: root.width
        height: Math.max(0, root.height - y)
        open: root.wifiMenuOpen
        onCloseRequested: root.closeWifiMenu(true)
    }

    MouseArea {
        id: powerMenuBackdrop
        anchors.fill: parent
        z: 45
        visible: root.powerMenuOpen
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: root.closePowerMenu(false)
    }

    Rectangle {
        id: powerMenu
        z: 50
        x: bottomRow.x + powerAnchor.x
        y: bottomRow.y - height - root.cellSpacing
        width: root.width
        height: Math.min(Theme.actionLayerPowerHeight, bottomRow.y - root.cellSpacing) * 0.60
        color: Theme.isLight ? Theme.hoverMuted : Theme.surfaceSubtle(1.18)
        radius: Theme.largeRadius
        border.width: 2
        border.color: Theme.accent
        transformOrigin: Item.BottomLeft
        opacity: root.powerMenuOpen ? 1 : 0
        scale: root.powerMenuOpen ? 1 : 0.96
        visible: root.powerMenuOpen || opacity > 0.001
        enabled: root.powerMenuOpen

        Behavior on opacity {
            NumberAnimation {
                duration: root.powerMenuOpen ? HAnimation.fast : 120
                easing.type: Easing.OutCubic
            }
        }
        Behavior on scale {
            NumberAnimation {
                duration: root.powerMenuOpen ? HAnimation.fast : 120
                easing.type: Easing.OutCubic
            }
        }

        // Keep hover off the underlying tiles between power actions.
        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.NoButton
            z: 0
        }

        ListView {
            id: powerList
            objectName: "control-center-power-list"
            orientation: ListView.Horizontal
            z: 1
            anchors {
                fill: parent
                margins: Theme.spaceSm
            }
            clip: true
            focus: root.powerMenuOpen
            spacing: Theme.actionLayerPowerSpacing
            model: root.powerActions
            currentIndex: 0
            boundsBehavior: Flickable.StopAtBounds

            Keys.onLeftPressed: event => { decrementCurrentIndex(); event.accepted = true }
            Keys.onRightPressed: event => { incrementCurrentIndex(); event.accepted = true }
            Keys.onUpPressed: event => { event.accepted = true }
            Keys.onDownPressed: event => { event.accepted = true }
            Keys.onEscapePressed: event => { root.closePowerMenu(true); event.accepted = true }
            Keys.onReturnPressed: event => { root.triggerPowerIndex(currentIndex); event.accepted = true }
            Keys.onEnterPressed: event => { root.triggerPowerIndex(currentIndex); event.accepted = true }
            Keys.onSpacePressed: event => { root.triggerPowerIndex(currentIndex); event.accepted = true }

            Motion.SelectionPill {
                id: powerPill
                parent: powerList.contentItem
                coordinateSpace: powerList.contentItem
                targetItem: powerList.currentItem
                normalColor: (powerList.currentIndex >= 0 && root.powerActions[powerList.currentIndex].danger)
                    ? Theme.dangerFill : Theme.accent
                z: 0
            }

            delegate: UI.Button {
                id: powerItem
                required property var modelData
                required property int index
                z: 1
                variant: "ghost"
                text: ""
                width: Math.max(1, (powerList.width - (powerList.count - 1) * powerList.spacing) / powerList.count)
                height: powerList.height
                Accessible.name: modelData.label
                radius: Theme.radius
                selected: powerList.currentIndex === index
                focused: selected
                selectedOverridesHover: true
                idleColor: "transparent"
                hoverColor: "transparent"
                pressedColor: "transparent"
                selectedColor: "transparent"
                focusColor: "transparent"
                foregroundColor: modelData.danger ? Theme.danger : Theme.fg
                hoverForegroundColor: selected ? (modelData.danger ? "#ffffff" : Theme.onAccentColor)
                    : (modelData.danger ? Theme.danger : Theme.fg)
                pressedForegroundColor: hoverForegroundColor
                focusForegroundColor: selectedForegroundColor
                selectedForegroundColor: modelData.danger ? "#ffffff" : Theme.onAccentColor
                border.width: 0
                hoverScaleDelta: Theme.controlHoverScaleDelta
                pressScaleDelta: Theme.controlPressScaleDelta
                activeFocusOnTab: false
                onHoveredChanged: if (hovered) powerList.currentIndex = index
                onClicked: root.triggerPowerIndex(index)

                Column {
                    anchors.centerIn: parent
                    width: parent.width
                    spacing: Theme.actionLayerPowerTileSpacing

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: powerItem.modelData.icon
                        font.family: Theme.iconFontFamily
                        font.pixelSize: Theme.fontSize * Theme.actionLayerPowerIconFactor
                        color: powerItem.foreground
                    }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: powerItem.modelData.label
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize + 1
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: Theme.fontSize - 2
                        elide: Text.ElideRight
                        font.weight: powerItem.selected ? Font.DemiBold : Font.Normal
                        color: powerItem.foreground
                    }
                }
            }
        }
    }

    ControlTooltip {
        id: controlTooltip
        boundsItem: root
        target: root.hoveredTooltipTarget
        text: root.hoveredTooltipText
        active: root.visible && !root.menuOpen && root.hoveredTooltipTarget !== null && root.hoveredTooltipText.length > 0
    }

    Text {
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
        visible: root.errorMessage.length > 0
        text: root.errorMessage
        color: Theme.accent
        font.family: Theme.fontFamily
        font.pixelSize: Math.max(9, Theme.fontSize - 3)
        z: 20
    }
}
