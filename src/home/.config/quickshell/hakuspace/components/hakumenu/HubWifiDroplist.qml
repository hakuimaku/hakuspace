import QtQuick
import QtQuick.Controls
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"
import "../ui" as UI
import "../motion" as Motion

FocusScope {
    id: root
    property bool open: false
    property string pendingSsid: ""
    property bool showPassword: false
    signal closeRequested()
    readonly property var entries: {
        if (!NetworkService.enabled) return []
        var result = []
        var seen = new Set()
        if (NetworkService.active) {
            result.push(Object.assign({}, NetworkService.active, {inUse: true}))
            seen.add(NetworkService.active.ssid)
        }
        NetworkService.networks.forEach(function(net) {
            if (!seen.has(net.ssid)) { result.push(net); seen.add(net.ssid) }
        })
        NetworkService.savedProfiles.forEach(function(profile) {
            if (profile.ssid && !seen.has(profile.ssid)) {
                result.push({ssid: profile.ssid, profileName: profile.name, saved: true, secured: true, signal: 0, inUse: false})
                seen.add(profile.ssid)
            }
        })
        return result
    }

    opacity: open ? 1 : 0
    scale: open ? 1 : 0.96
    visible: open || opacity > 0.001
    enabled: open
    transformOrigin: Item.TopLeft
    Behavior on opacity { NumberAnimation { duration: HAnimation.fast; easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: HAnimation.fast; easing.type: Easing.OutCubic } }

    function reset() {
        pendingSsid = ""
        passwordField.text = ""
        showPassword = false
    }

    function requestConnect(net) {
        if (!net || net.inUse || NetworkService.busy || NetworkService.scanning) return
        if (net.secured && !net.saved) {
            reset()
            pendingSsid = net.ssid
            passwordField.focusInput(false)
        } else {
            reset()
            NetworkService.connect(net.ssid, "")
        }
    }

    function submitPassword() {
        if (!pendingSsid || !passwordField.text || NetworkService.busy || NetworkService.scanning) return
        NetworkService.connect(pendingSsid, passwordField.text)
        reset()
        networks.forceActiveFocus()
    }

    function signalIcon(signal) {
        return signal >= 75 ? UiCatalog.icons.wifi : signal >= 50 ? UiCatalog.icons.wifiHigh : signal >= 25 ? UiCatalog.icons.wifiMedium : UiCatalog.icons.wifiLow
    }

    onOpenChanged: {
        if (open) { networks.currentIndex = 0; networks.forceActiveFocus() }
        else reset()
    }
    Connections {
        target: NetworkService
        function onEnabledChanged() { if (!NetworkService.enabled) root.reset() }
    }
    Keys.onEscapePressed: event => { root.closeRequested(); event.accepted = true }
    Keys.onLeftPressed: event => { event.accepted = true }
    Keys.onRightPressed: event => { event.accepted = true }
    Keys.onUpPressed: event => { networks.decrementCurrentIndex(); event.accepted = true }
    Keys.onDownPressed: event => { networks.incrementCurrentIndex(); event.accepted = true }
    Keys.onReturnPressed: event => { root.requestConnect(root.entries[networks.currentIndex]); event.accepted = true }
    Keys.onEnterPressed: event => { root.requestConnect(root.entries[networks.currentIndex]); event.accepted = true }
    Keys.onSpacePressed: event => { event.accepted = true }

    component CompactButton: UI.Button {
        size: "sm"
        height: Theme.compactControlHeight
        hoverScaleDelta: Math.min(Theme.controlHoverScaleDelta, 8 / Math.max(1, width, height))
        maximumScale: 1 + hoverScaleDelta
        pressScaleDelta: Theme.controlPressScaleDelta
        focused: activeFocus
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
                text: NetworkService.enabled ? UiCatalog.icons.wifi : UiCatalog.icons.wifiOff
                font.family: Theme.iconFontFamily
                font.pixelSize: Theme.iconMd
                color: Theme.accent
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, parent.width - scanButton.width - closeButton.width - Theme.iconMd - parent.spacing * 3)
                text: NetworkService.active ? NetworkService.active.ssid : NetworkService.enabled ? "Not connected" : "Off"
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize
                color: Theme.fg
            }
            CompactButton {
                id: scanButton
                icon: UiCatalog.icons.refresh
                tooltip: NetworkService.scanning ? "Scanning" : "Scan"
                enabled: NetworkService.enabled && !NetworkService.busy && !NetworkService.scanning
                disabledOpacity: (NetworkService.enabled) ? 1 : Theme.disabledOpacity
                onClicked: NetworkService.scan()
                RotationAnimator on rotation {
                    from: 0
                    to: 360
                    duration: 1000
                    loops: Animation.Infinite
                    running: root.open && NetworkService.scanning
                }
                onEnabledChanged: if (enabled) rotation = 0
            }
            CompactButton {
                id: closeButton
                icon: UiCatalog.icons.close
                tooltip: "Close"
                onClicked: root.closeRequested()
            }
        }

        Row {
            id: passwordRow
            width: parent.width
            height: visible ? Theme.compactControlHeight : 0
            visible: root.pendingSsid.length > 0
            spacing: Theme.spaceSm
            UI.TextField {
                id: passwordField
                compact: true
                width: Math.max(0, parent.width - eyeButton.width - connectButton.width - parent.spacing * 2)
                height: parent.height
                placeholderText: root.pendingSsid
                accessibleName: "Wi-Fi password"
                echoMode: root.showPassword ? TextInput.Normal : TextInput.Password
                onAccepted: root.submitPassword()
                onEscapeRequested: root.closeRequested()
            }
            CompactButton {
                id: eyeButton
                icon: root.showPassword ? UiCatalog.icons.eyeOff : UiCatalog.icons.eye
                tooltip: root.showPassword ? "Hide password" : "Show password"
                onClicked: root.showPassword = !root.showPassword
            }
            CompactButton {
                id: connectButton
                text: "Connect"
                enabled: passwordField.text.length > 0 && !NetworkService.busy && !NetworkService.scanning
                disabledOpacity: (passwordField.text.length > 0) ? 1 : Theme.disabledOpacity
                onClicked: root.submitPassword()
            }
        }

        Text {
            id: errorLabel
            width: parent.width
            visible: NetworkService.error.length > 0
            text: NetworkService.error
            textFormat: Text.PlainText
            maximumLineCount: 2
            elide: Text.ElideRight
            wrapMode: Text.Wrap
            color: Theme.danger
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSm
        }

        ListView {
            id: networks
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
            delegate: Row {
                id: networkRow
                required property var modelData
                required property int index
                x: Theme.spaceXs
                width: Math.max(0, networks.width - Theme.spaceXs * 2 - scrollBar.reservedGutter)
                height: Theme.controlHeight
                spacing: Theme.spaceMd
                readonly property bool connected: !!modelData.inUse
                readonly property bool saved: !!modelData.saved

                UI.Button {
                    id: networkButton
                    z: hovered ? 2 : 0
                    width: Math.max(0, parent.width - (disconnectButton.visible ? disconnectButton.width + parent.spacing : 0)
                        - (forgetButton.visible ? forgetButton.width + parent.spacing : 0))
                    height: parent.height
                    text: ""
                    selected: networkRow.connected
                    selectedOverridesHover: true
                    focused: activeFocus || (networks.activeFocus && networks.currentIndex === networkRow.index)
                    enabled: !NetworkService.busy && !NetworkService.scanning
                    disabledOpacity: 1
                    hoverScaleDelta: Math.min(Theme.controlHoverScaleDelta, 8 / Math.max(1, width, height))
                    maximumScale: 1 + hoverScaleDelta
                    Accessible.name: networkRow.modelData.ssid
                    onClicked: {
                        networks.currentIndex = networkRow.index
                        root.requestConnect(networkRow.modelData)
                    }
                    Row {
                        anchors.fill: parent
                        anchors.margins: Theme.spaceSm
                        spacing: Theme.spaceSm
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.signalIcon(networkRow.modelData.signal)
                            font.family: Theme.iconFontFamily
                            font.pixelSize: Theme.iconMd
                            color: networkButton.foreground
                        }
                        Text {
                            id: lockIcon
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !!networkRow.modelData.secured
                            text: UiCatalog.icons.lock
                            font.family: Theme.iconFontFamily
                            font.pixelSize: Theme.iconSm
                            color: networkButton.foreground
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(0, parent.width - Theme.iconMd - parent.spacing - (lockIcon.visible ? lockIcon.width + parent.spacing : 0))
                            text: networkRow.modelData.ssid
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSm
                            color: networkButton.foreground
                        }
                    }
                }
                CompactButton {
                    id: disconnectButton
                    anchors.verticalCenter: parent.verticalCenter
                    visible: networkRow.connected
                    text: "Disconnect"
                    enabled: !NetworkService.busy && !NetworkService.scanning
                    disabledOpacity: 1
                    onClicked: NetworkService.disconnect(NetworkService.device)
                }
                CompactButton {
                    id: forgetButton
                    anchors.verticalCenter: parent.verticalCenter
                    visible: networkRow.saved || networkRow.connected
                    text: "Forget"
                    enabled: networkRow.saved && !NetworkService.busy && !NetworkService.scanning
                    disabledOpacity: (networkRow.saved) ? 1 : Theme.disabledOpacity
                    onClicked: NetworkService.forget(networkRow.modelData.profileName || networkRow.modelData.ssid)
                }
            }
        }
    }
}
