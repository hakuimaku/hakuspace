import QtQuick
import QtQuick.Controls
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"
import "../ui" as UI
import "../motion" as Motion

FocusScope {
    id: root
    property bool open: false
    property bool subscribed: false
    signal closeRequested()
    readonly property var entries: BluetoothService.powered ? BluetoothService.devices.filter(d => d.paired)
        .concat(BluetoothService.devices.filter(d => !d.paired)) : []
    readonly property string status: {
        var connected = BluetoothService.devices.filter(d => d.connected)
        return BluetoothService.powered ? (connected.length ? connected.map(d => d.name).join(", ") : "On") : "Off"
    }

    opacity: open ? 1 : 0
    scale: open ? 1 : 0.96
    visible: open || opacity > 0.001
    enabled: open
    transformOrigin: Item.TopLeft
    Behavior on opacity { NumberAnimation { duration: HAnimation.fast; easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: HAnimation.fast; easing.type: Easing.OutCubic } }

    function release() {
        if (!subscribed) return
        if (BluetoothService.discovering || BluetoothService._scanRequested) BluetoothService.stopScan()
        BluetoothService.release()
        subscribed = false
    }

    function requestConnect(device) {
        if (!device || device.connected || BluetoothService.busy || !BluetoothService.powered) return
        if (device.paired) BluetoothService.connect(device.address)
        else BluetoothService.pair(device.address)
    }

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

    onOpenChanged: {
        if (open) {
            BluetoothService.acquire()
            subscribed = true
            devices.currentIndex = 0
            devices.forceActiveFocus()
        } else release()
    }
    Component.onDestruction: release()
    Keys.onEscapePressed: event => { root.closeRequested(); event.accepted = true }
    Keys.onLeftPressed: event => { event.accepted = true }
    Keys.onRightPressed: event => { event.accepted = true }
    Keys.onUpPressed: event => { devices.decrementCurrentIndex(); event.accepted = true }
    Keys.onDownPressed: event => { devices.incrementCurrentIndex(); event.accepted = true }
    Keys.onReturnPressed: event => { root.requestConnect(root.entries[devices.currentIndex]); event.accepted = true }
    Keys.onEnterPressed: event => { root.requestConnect(root.entries[devices.currentIndex]); event.accepted = true }
    Keys.onSpacePressed: event => { event.accepted = true }

    component CompactButton: UI.Button {
        size: "sm"
        height: Theme.compactControlHeight
        hoverScaleDelta: Math.min(Theme.controlHoverScaleDelta, 8 / Math.max(1, width, height))
        maximumScale: 1 + hoverScaleDelta
        pressScaleDelta: Theme.controlPressScaleDelta
        focused: activeFocus
        hoverColor: idleColor
        hoverForegroundColor: foregroundColor
    }

    Rectangle {
        anchors.fill: parent
        color: Qt.tint(Theme.surfaceElevated, Qt.alpha(Theme.accent, Theme.isLight ? 0.04 : 0.06))
        radius: Theme.largeRadius
        border.width: Theme.controlBorderWidth
        border.color: Theme.border !== "transparent" ? Theme.border : Theme.borderSubtle
    }
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        hoverEnabled: true
    }

    Column {
        anchors.fill: parent
        anchors.margins: Theme.cardPadding
        spacing: Theme.spaceMd

        Row {
            id: header
            width: parent.width
            height: Theme.compactControlHeight
            spacing: Theme.spaceSm
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: UiCatalog.icons.bluetooth
                font.family: Theme.iconFontFamily
                font.pixelSize: Theme.iconMd
                color: Theme.accent
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, parent.width - scanButton.width - closeButton.width - Theme.iconMd - parent.spacing * 3)
                text: root.status
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize
                color: Theme.fg
            }
            CompactButton {
                id: scanButton
                icon: UiCatalog.icons.refresh
                tooltip: BluetoothService.discovering ? "Stop" : "Scan"
                enabled: BluetoothService.powered && (!BluetoothService.busy || BluetoothService.discovering || BluetoothService._scanRequested)
                disabledOpacity: BluetoothService.powered ? 1 : Theme.disabledOpacity
                onClicked: BluetoothService.discovering || BluetoothService._scanRequested ? BluetoothService.stopScan() : BluetoothService.startScan()
                RotationAnimator on rotation {
                    from: 0
                    to: 360
                    duration: 1000
                    loops: Animation.Infinite
                    running: root.open && BluetoothService.discovering
                }
                Connections {
                    target: BluetoothService
                    function onDiscoveringChanged() { if (!BluetoothService.discovering) scanButton.rotation = 0 }
                }
            }
            CompactButton {
                id: closeButton
                icon: UiCatalog.icons.close
                tooltip: "Close"
                onClicked: root.closeRequested()
            }
        }

        Text {
            id: errorLabel
            width: parent.width
            visible: BluetoothService.error.length > 0
            text: BluetoothService.error
            textFormat: Text.PlainText
            maximumLineCount: 2
            elide: Text.ElideRight
            wrapMode: Text.Wrap
            color: Theme.danger
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSm
        }

        ListView {
            id: devices
            width: parent.width
            height: Math.max(0, parent.height - y)
            clip: true
            topMargin: Theme.spaceXs
            bottomMargin: Theme.spaceXs
            spacing: Theme.spaceMd
            model: root.entries
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: Motion.HScrollBar { id: scrollBar }
            currentIndex: 0
            delegate: Column {
                id: deviceRow
                required property var modelData
                required property int index
                x: Theme.spaceXs
                width: Math.max(0, devices.width - Theme.spaceXs * 2 - scrollBar.reservedGutter)
                spacing: Theme.spaceMd
                readonly property bool connected: !!modelData.connected
                readonly property bool paired: !!modelData.paired

                Text {
                    visible: deviceRow.index === 0 || !!root.entries[deviceRow.index - 1].paired !== deviceRow.paired
                    text: deviceRow.paired ? "My Devices" : "Nearby"
                    color: Theme.fgMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSm
                    bottomPadding: Theme.spaceXs
                }
                Row {
                    width: parent.width
                    height: Theme.controlHeight
                    spacing: Theme.spaceMd
                    UI.Button {
                        id: deviceButton
                        z: hovered ? 2 : 0
                        width: Math.max(0, parent.width - (disconnectButton.visible ? disconnectButton.width + parent.spacing : 0)
                            - (removeButton.visible ? removeButton.width + parent.spacing : 0))
                        height: parent.height
                        text: ""
                        selected: deviceRow.connected
                        selectedOverridesHover: true
                        hoverColor: idleColor
                        hoverForegroundColor: foregroundColor
                        focused: activeFocus || (devices.activeFocus && devices.currentIndex === deviceRow.index)
                        enabled: !BluetoothService.busy
                        disabledOpacity: 1
                        hoverScaleDelta: Math.min(Theme.controlHoverScaleDelta, 8 / Math.max(1, width, height))
                        maximumScale: 1 + hoverScaleDelta
                        Accessible.name: deviceRow.modelData.name
                        tooltip: deviceRow.connected ? "Connected" : deviceRow.paired ? "Connect" : "Pair & Connect"
                        onClicked: {
                            devices.currentIndex = deviceRow.index
                            root.requestConnect(deviceRow.modelData)
                        }
                        Row {
                            anchors.fill: parent
                            anchors.margins: Theme.spaceSm
                            spacing: Theme.spaceSm
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.deviceIcon(deviceRow.modelData.icon)
                                font.family: Theme.iconFontFamily
                                font.pixelSize: Theme.iconMd
                                color: deviceButton.foreground
                            }
                            Text {
                                id: batteryBadge
                                anchors.verticalCenter: parent.verticalCenter
                                visible: deviceRow.modelData.battery !== null && deviceRow.modelData.battery !== undefined
                                text: String(deviceRow.modelData.battery) + "%"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSm
                                color: deviceButton.foreground
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.max(0, parent.width - Theme.iconMd - parent.spacing - (batteryBadge.visible ? batteryBadge.width + parent.spacing : 0))
                                text: deviceRow.modelData.name
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSm
                                color: deviceButton.foreground
                            }
                        }
                    }
                    CompactButton {
                        id: disconnectButton
                        anchors.verticalCenter: parent.verticalCenter
                        visible: deviceRow.connected
                        text: "Disconnect"
                        enabled: !BluetoothService.busy
                        disabledOpacity: 1
                        onClicked: BluetoothService.disconnect(deviceRow.modelData.address)
                    }
                    CompactButton {
                        id: removeButton
                        anchors.verticalCenter: parent.verticalCenter
                        visible: deviceRow.paired || deviceRow.connected
                        text: "Remove"
                        enabled: !BluetoothService.busy
                        disabledOpacity: 1
                        onClicked: BluetoothService.remove(deviceRow.modelData.address)
                    }
                }
            }
        }
    }
}
