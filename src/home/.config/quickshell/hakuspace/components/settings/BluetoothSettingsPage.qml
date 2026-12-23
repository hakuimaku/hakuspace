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
    property bool showUnnamed: false
    readonly property string activeSection: "Bluetooth"
    readonly property var actionLabels: []
    readonly property string footerStatus: ""
    readonly property bool footerDirty: false
    readonly property bool footerError: false
    function canActivate(label) { return false }
    function activateAction(label) { }
    function reveal(id, section) { return null }

    Component.onCompleted: BluetoothService.acquire()
    Component.onDestruction: BluetoothService.release()

    readonly property var pairedDevices: BluetoothService.devices.filter(function(d) { return d.paired })
    readonly property var allNearbyDevices: BluetoothService.devices.filter(function(d) { return !d.paired })
    readonly property var nearbyDevices: allNearbyDevices.filter(function(d) { return root.showUnnamed || d.hasName !== false })

    function deviceIcon(iconName) {
        var name = String(iconName || "").toLowerCase()
        if (name.indexOf("audio") >= 0 || name.indexOf("head") >= 0) return UiCatalog.icons.headphones
        if (name.indexOf("mouse") >= 0) return UiCatalog.icons.mouse
        if (name.indexOf("keyboard") >= 0) return UiCatalog.icons.keyboard
        if (name.indexOf("phone") >= 0) return UiCatalog.icons.phone
        if (name.indexOf("computer") >= 0) return UiCatalog.icons.laptop
        if (name.indexOf("gaming") >= 0 || name.indexOf("joypad") >= 0) return UiCatalog.icons.gamepad
        return UiCatalog.icons.bluetooth
    }

    Column {
        anchors.fill: parent
        spacing: Theme.spaceMd

        Text {
            text: "Bluetooth"
            color: Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize + 5
            font.weight: Font.DemiBold
        }

        Flickable {
            width: parent.width
            height: Math.max(0, parent.height - y)
            contentWidth: width
            contentHeight: body.implicitHeight + Theme.spaceLg
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: Motion.HScrollBar {}

            Column {
                id: body
                width: Math.min(760, parent.width - 12)
                x: Math.max(0, (parent.width - width) / 2)
                spacing: Theme.sectionGap

                SettingsSectionCard {
                    width: body.width
                    title: "Adapter"
                    Row {
                        width: parent.width
                        spacing: Theme.spaceMd
                        Column {
                            width: Math.max(0, parent.width - btPowerSwitch.width - btScanBtn.width - Theme.spaceMd * 2)
                            spacing: 4
                            Text {
                                width: parent.width
                                text: !BluetoothService.available ? "Bluetooth unavailable"
                                    : BluetoothService.powered ? (BluetoothService.alias || "Bluetooth") + " is on"
                                    : "Bluetooth is turned off"
                                color: Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize + 1
                                font.weight: Font.DemiBold
                            }
                            Text {
                                width: parent.width
                                text: BluetoothService.discovering ? "Scanning for nearby devices (auto-stops in 15s)…"
                                    : "Manage paired devices and quick pairing via BlueZ."
                                color: Theme.fgDescription
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 1
                                wrapMode: Text.Wrap
                            }
                        }
                        SettingsSwitch {
                            id: btPowerSwitch
                            width: 64
                            anchors.verticalCenter: parent.verticalCenter
                            enabled: BluetoothService.available && !BluetoothService.busy
                            disabledOpacity: (BluetoothService.available) ? 1 : Theme.disabledOpacity
                            checked: BluetoothService.powered
                            shortcutTarget: root.shortcutTarget
                            Accessible.name: "Bluetooth adapter power"
                            onToggled: value => BluetoothService.setPowered(value)
                        }
                        SettingsActionButton {
                            id: btScanBtn
                            anchors.verticalCenter: parent.verticalCenter
                            width: 110
                            height: 36
                            icon: UiCatalog.icons.refresh
                            text: BluetoothService.discovering ? "Stop scan" : "Scan"
                            fontSize: Math.max(10, Theme.fontSize - 1)
                            enabled: BluetoothService.available && BluetoothService.powered && !BluetoothService.busy
                            disabledOpacity: (BluetoothService.available && BluetoothService.powered) ? 1 : Theme.disabledOpacity
                            activeFocusOnTab: true
                            focused: activeFocus
                            onClicked: BluetoothService.discovering ? BluetoothService.stopScan() : BluetoothService.startScan()
                            Keys.onReturnPressed: clicked()
                            Keys.onSpacePressed: clicked()
                        }
                    }

                    Row {
                        visible: BluetoothService.available && BluetoothService.powered
                        width: parent.width
                        spacing: Theme.spaceMd
                        Column {
                            width: Math.max(0, parent.width - btDiscoverableSwitch.width - Theme.spaceMd)
                            spacing: 2
                            Text {
                                width: parent.width
                                text: "Discoverable"
                                color: Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize
                                font.weight: Font.Medium
                            }
                            Text {
                                width: parent.width
                                text: "Allow nearby devices to find this computer."
                                color: Theme.fgDescription
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 2
                                wrapMode: Text.Wrap
                            }
                        }
                        SettingsSwitch {
                            id: btDiscoverableSwitch
                            width: 64
                            anchors.verticalCenter: parent.verticalCenter
                            enabled: !BluetoothService.busy
                            disabledOpacity: 1
                            checked: BluetoothService.discoverable
                            shortcutTarget: root.shortcutTarget
                            Accessible.name: "Bluetooth discoverable"
                            onToggled: value => BluetoothService.setDiscoverable(value)
                        }
                    }

                    Text {
                        visible: BluetoothService.error.length > 0
                        width: parent.width
                        text: BluetoothService.error
                        color: Theme.danger
                        font.family: Theme.fontFamily
                        font.pixelSize: Math.max(10, Theme.fontSize - 1)
                        wrapMode: Text.Wrap
                    }
                }

                SettingsSectionCard {
                    width: body.width
                    title: "My Devices"
                    visible: BluetoothService.available && BluetoothService.powered

                    Text {
                        visible: root.pairedDevices.length === 0
                        width: parent.width
                        text: "No paired Bluetooth devices."
                        color: Theme.fgDescription
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                    }

                    Repeater {
                        model: root.pairedDevices
                        delegate: Rectangle {
                            id: devRow
                            required property var modelData
                            width: parent.width
                            height: 58
                            radius: Theme.radius
                            color: "transparent"
                            scale: devHover.hovered ? 1.01 : 1.0
                            Behavior on scale { NumberAnimation { duration: HAnimation.fast; easing.type: Easing.OutCubic } }
                            HoverHandler { id: devHover }

                            Row {
                                anchors.fill: parent
                                anchors.leftMargin: Theme.spaceMd
                                anchors.rightMargin: Theme.spaceMd
                                spacing: Theme.spaceSm
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.deviceIcon(devRow.modelData.icon)
                                    color: devRow.modelData.connected ? Theme.accent : Theme.fg
                                    font.family: Theme.iconFontFamily
                                    font.pixelSize: Theme.fontSize + 7
                                }
                                Column {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.max(0, parent.width - 310)
                                    spacing: 2
                                    Text {
                                        width: parent.width
                                        text: devRow.modelData.name
                                        color: Theme.fg
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize
                                        font.weight: Font.Medium
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        width: parent.width
                                        text: {
                                            var parts = [devRow.modelData.connected ? "Connected" : "Paired"]
                                            if (devRow.modelData.trusted) parts.push("Trusted")
                                            if (devRow.modelData.battery !== null && devRow.modelData.battery !== undefined) {
                                                parts.push(devRow.modelData.battery + "% battery")
                                            }
                                            parts.push(devRow.modelData.address)
                                            return parts.join(" · ")
                                        }
                                        color: devRow.modelData.connected ? Theme.accent : Theme.fgDescription
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize - 2
                                        elide: Text.ElideRight
                                    }
                                }
                                SettingsActionButton {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 78
                                    height: 32
                                    text: devRow.modelData.trusted ? "Untrust" : "Trust"
                                    fontSize: Math.max(10, Theme.fontSize - 2)
                                    enabled: !BluetoothService.busy
                                    disabledOpacity: 1
                                    onClicked: BluetoothService.setTrusted(devRow.modelData.address, !devRow.modelData.trusted)
                                }
                                SettingsActionButton {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 96
                                    height: 32
                                    text: devRow.modelData.connected ? "Disconnect" : "Connect"
                                    fontSize: Math.max(10, Theme.fontSize - 2)
                                    enabled: !BluetoothService.busy
                                    disabledOpacity: 1
                                    onClicked: devRow.modelData.connected
                                        ? BluetoothService.disconnect(devRow.modelData.address)
                                        : BluetoothService.connect(devRow.modelData.address)
                                }
                                SettingsActionButton {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 74
                                    height: 32
                                    text: "Remove"
                                    fontSize: Math.max(10, Theme.fontSize - 2)
                                    enabled: !BluetoothService.busy
                                    disabledOpacity: 1
                                    onClicked: BluetoothService.remove(devRow.modelData.address)
                                }
                            }
                        }
                    }
                }

                SettingsSectionCard {
                    width: body.width
                    title: "Nearby Devices"
                    visible: BluetoothService.available && BluetoothService.powered && (BluetoothService.discovering || root.allNearbyDevices.length > 0)

                    Row {
                        width: parent.width
                        spacing: Theme.spaceMd
                        Text {
                            width: Math.max(0, parent.width - 150 - Theme.spaceMd)
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.nearbyDevices.length === 0
                                ? (BluetoothService.discovering ? "Searching for nearby devices…" : "No named devices found.")
                                : (root.nearbyDevices.length + " device(s) shown")
                            color: Theme.fgDescription
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 1
                        }
                        SettingsActionButton {
                            visible: root.allNearbyDevices.some(function(d) { return d.hasName === false })
                            width: 140
                            height: 30
                            text: root.showUnnamed ? "Hide unnamed" : "Show unnamed"
                            fontSize: Math.max(10, Theme.fontSize - 2)
                            onClicked: root.showUnnamed = !root.showUnnamed
                        }
                    }

                    Repeater {
                        model: root.nearbyDevices
                        delegate: Rectangle {
                            id: nearbyRow
                            required property var modelData
                            width: parent.width
                            height: 54
                            radius: Theme.radius
                            color: "transparent"
                            HoverHandler { id: nearbyHover }

                            Row {
                                anchors.fill: parent
                                anchors.leftMargin: Theme.spaceMd
                                anchors.rightMargin: Theme.spaceMd
                                spacing: Theme.spaceMd
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.deviceIcon(nearbyRow.modelData.icon)
                                    color: Theme.fgDim
                                    font.family: Theme.iconFontFamily
                                    font.pixelSize: Theme.fontSize + 7
                                }
                                Column {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.max(0, parent.width - 170)
                                    spacing: 2
                                    Text {
                                        width: parent.width
                                        text: nearbyRow.modelData.name
                                        color: Theme.fg
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        width: parent.width
                                        text: {
                                            var parts = [nearbyRow.modelData.address]
                                            if (nearbyRow.modelData.rssi !== null && nearbyRow.modelData.rssi !== undefined) {
                                                parts.push(nearbyRow.modelData.rssi + " dBm")
                                            }
                                            return parts.join(" · ")
                                        }
                                        color: Theme.fgDescription
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize - 2
                                    }
                                }
                                SettingsActionButton {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 120
                                    height: 32
                                    text: "Pair & Connect"
                                    fontSize: Math.max(10, Theme.fontSize - 2)
                                    enabled: !BluetoothService.busy
                                    disabledOpacity: 1
                                    onClicked: BluetoothService.pair(nearbyRow.modelData.address)
                                }
                            }
                        }
                    }
                }

                SettingsActionButton {
                    width: 220
                    height: 38
                    icon: UiCatalog.icons.bluetooth
                    text: "Open Blueman Manager"
                    fontSize: Math.max(10, Theme.fontSize - 1)
                    activeFocusOnTab: true
                    focused: activeFocus
                    onClicked: UiState.runExternalFromSettings("Bluetooth", ["blueman-manager"])
                    Keys.onReturnPressed: clicked()
                    Keys.onSpacePressed: clicked()
                }
            }
        }
    }
}
