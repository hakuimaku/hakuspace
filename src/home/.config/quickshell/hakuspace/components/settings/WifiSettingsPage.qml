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
    property string pendingSsid: ""
    property bool showPassword: false
    property bool hiddenExpanded: false
    property bool showHiddenPassword: false
    readonly property string activeSection: "Wi-Fi"
    readonly property var actionLabels: []
    readonly property string footerStatus: ""
    readonly property bool footerDirty: false
    readonly property bool footerError: false
    readonly property var otherNetworks: NetworkService.networks.filter(function(n) { return !n.inUse })
    readonly property var inactiveSavedProfiles: NetworkService.savedProfiles.filter(function(p) {
        return !NetworkService.active || (p.name !== NetworkService.active.profileName && p.ssid !== NetworkService.active.ssid)
    })
    function canActivate(label) { return false }
    function activateAction(label) { }
    function reveal(id, section) { return null }

    Component.onCompleted: NetworkService.acquire()
    Component.onDestruction: NetworkService.release()

    function signalIcon(signal) {
        if (signal >= 75) return UiCatalog.icons.wifi
        if (signal >= 50) return UiCatalog.icons.wifiHigh
        if (signal >= 25) return UiCatalog.icons.wifiMedium
        return UiCatalog.icons.wifiLow
    }

    function requestConnect(net) {
        if (!net || NetworkService.busy) return
        if (net.inUse) return
        if (net.secured && !net.saved) {
            pendingSsid = net.ssid
            showPassword = false
            passwordField.text = ""
            Qt.callLater(function() { if (passwordField) passwordField.forceActiveFocus() })
            return
        }
        pendingSsid = ""
        NetworkService.connect(net.ssid, "")
    }

    Column {
        anchors.fill: parent
        spacing: Theme.spaceMd

        Text {
            text: "Wi-Fi"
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
                    title: "Radio"
                    Row {
                        width: parent.width
                        spacing: Theme.spaceMd
                        Column {
                            width: Math.max(0, parent.width - wifiSwitch.width - wifiScanBtn.width - Theme.spaceMd * 2)
                            spacing: 4
                            Text {
                                width: parent.width
                                text: !NetworkService.available ? "Wi-Fi unavailable"
                                    : NetworkService.enabled ? "Wi-Fi is turned on"
                                    : "Wi-Fi is turned off"
                                color: Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize + 1
                                font.weight: Font.DemiBold
                            }
                            Text {
                                width: parent.width
                                text: NetworkService.device ? ("Interface: " + NetworkService.device) : "Requires NetworkManager (nmcli)"
                                color: Theme.fgDescription
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 1
                                wrapMode: Text.Wrap
                            }
                        }
                        SettingsSwitch {
                            id: wifiSwitch
                            width: 64
                            anchors.verticalCenter: parent.verticalCenter
                            enabled: NetworkService.available && !NetworkService.busy
                            disabledOpacity: (NetworkService.available) ? 1 : Theme.disabledOpacity
                            checked: NetworkService.enabled
                            shortcutTarget: root.shortcutTarget
                            Accessible.name: "Wi-Fi radio"
                            onToggled: value => {
                                root.pendingSsid = ""
                                NetworkService.setEnabled(value)
                            }
                        }
                        SettingsActionButton {
                            id: wifiScanBtn
                            anchors.verticalCenter: parent.verticalCenter
                            width: 100
                            height: 36
                            icon: UiCatalog.icons.refresh
                            text: NetworkService.scanning ? "Scanning…" : "Scan"
                            fontSize: Math.max(10, Theme.fontSize - 1)
                            enabled: NetworkService.available && NetworkService.enabled && !NetworkService.busy && !NetworkService.scanning
                            disabledOpacity: (NetworkService.available && NetworkService.enabled) ? 1 : Theme.disabledOpacity
                            activeFocusOnTab: true
                            focused: activeFocus
                            onClicked: NetworkService.scan()
                            Keys.onReturnPressed: clicked()
                            Keys.onSpacePressed: clicked()
                        }
                    }

                    Text {
                        visible: NetworkService.error.length > 0
                        width: parent.width
                        text: NetworkService.error
                        color: Theme.danger
                        font.family: Theme.fontFamily
                        font.pixelSize: Math.max(10, Theme.fontSize - 1)
                        wrapMode: Text.Wrap
                    }
                }

                SettingsSectionCard {
                    width: body.width
                    title: "Connected"
                    visible: NetworkService.available && NetworkService.enabled && NetworkService.active !== null
                    Row {
                        width: parent.width
                        spacing: Theme.spaceMd
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.signalIcon(NetworkService.active ? NetworkService.active.signal : 0)
                            color: Theme.accent
                            font.family: Theme.iconFontFamily
                            font.pixelSize: Theme.fontSize + 10
                        }
                        Column {
                            width: Math.max(0, parent.width - 230 - Theme.spaceMd * 2)
                            spacing: 2
                            Text {
                                width: parent.width
                                text: NetworkService.active ? NetworkService.active.ssid : ""
                                color: Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize + 1
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }
                            Text {
                                width: parent.width
                                text: {
                                    if (!NetworkService.active) return ""
                                    var parts = []
                                    if (NetworkService.active.ipv4) parts.push("IP: " + NetworkService.active.ipv4)
                                    if (NetworkService.active.gateway) parts.push("GW: " + NetworkService.active.gateway)
                                    if (NetworkService.active.signal > 0) parts.push(NetworkService.active.signal + "%")
                                    if (NetworkService.active.band) parts.push(NetworkService.active.band)
                                    if (NetworkService.active.rate) parts.push(NetworkService.active.rate)
                                    if (NetworkService.active.security) parts.push(NetworkService.active.security)
                                    return parts.join(" · ") || "Connected"
                                }
                                color: Theme.fgDescription
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 2
                                wrapMode: Text.Wrap
                            }
                        }
                        SettingsActionButton {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 100
                            height: 34
                            text: "Disconnect"
                            fontSize: Math.max(10, Theme.fontSize - 2)
                            enabled: !NetworkService.busy
                            disabledOpacity: 1
                            onClicked: NetworkService.disconnect(NetworkService.active ? NetworkService.active.device : "")
                            Keys.onReturnPressed: clicked()
                            Keys.onSpacePressed: clicked()
                        }
                        SettingsActionButton {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 78
                            height: 34
                            text: "Forget"
                            fontSize: Math.max(10, Theme.fontSize - 2)
                            enabled: !NetworkService.busy && !!(NetworkService.active && NetworkService.active.saved)
                            disabledOpacity: (!!(NetworkService.active && NetworkService.active.saved)) ? 1 : Theme.disabledOpacity
                            onClicked: NetworkService.forget(NetworkService.active.profileName || NetworkService.active.ssid)
                            Keys.onReturnPressed: clicked()
                            Keys.onSpacePressed: clicked()
                        }
                    }
                }

                SettingsSectionCard {
                    width: body.width
                    title: "Available Networks"
                    visible: NetworkService.available && NetworkService.enabled

                    Rectangle {
                        visible: root.pendingSsid.length > 0
                        width: parent.width
                        height: passwordCol.implicitHeight + Theme.spaceMd * 2
                        radius: Theme.radius
                        color: Theme.hoverMuted
                        border.width: 1
                        border.color: Theme.accent
                        Column {
                            id: passwordCol
                            x: Theme.spaceMd
                            y: Theme.spaceMd
                            width: parent.width - Theme.spaceMd * 2
                            spacing: Theme.spaceSm
                            Text {
                                width: parent.width
                                text: "Password for \"" + root.pendingSsid + "\""
                                color: Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 1
                                font.weight: Font.DemiBold
                            }
                            Row {
                                width: parent.width
                                spacing: Theme.spaceSm
                                TextField {
                                    id: passwordField
                                    ContextMenu.menu: null
                                    width: Math.max(120, parent.width - 230 - parent.spacing * 3)
                                    height: Theme.comfortableControlHeight
                                    echoMode: root.showPassword ? TextInput.Normal : TextInput.Password
                                    placeholderText: "Enter Wi-Fi password"
                                    color: Theme.fg
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSize - 1
                                    background: Rectangle { radius: Theme.radius; color: Theme.surface; border.width: passwordField.activeFocus ? 1 : 0; border.color: Theme.accent }
                                    onAccepted: {
                                        if (text.length > 0) {
                                            var target = root.pendingSsid
                                            var pw = text
                                            root.pendingSsid = ""
                                            text = ""
                                            NetworkService.connect(target, pw)
                                        }
                                    }
                                }
                                SettingsActionButton {
                                    width: 64
                                    height: Theme.comfortableControlHeight
                                    text: root.showPassword ? "Hide" : "Show"
                                    fontSize: Math.max(10, Theme.fontSize - 2)
                                    onClicked: root.showPassword = !root.showPassword
                                }
                                SettingsActionButton {
                                    width: 82
                                    height: Theme.comfortableControlHeight
                                    text: "Connect"
                                    fontSize: Math.max(10, Theme.fontSize - 2)
                                    idleColor: Theme.accent
                                    foregroundColor: Theme.onAccentColor
                                    enabled: !NetworkService.busy && passwordField.text.length > 0
                                    disabledOpacity: (passwordField.text.length > 0) ? 1 : Theme.disabledOpacity
                                    onClicked: {
                                        var target = root.pendingSsid
                                        var pw = passwordField.text
                                        root.pendingSsid = ""
                                        passwordField.text = ""
                                        NetworkService.connect(target, pw)
                                    }
                                }
                                SettingsActionButton {
                                    width: 72
                                    height: Theme.comfortableControlHeight
                                    text: "Cancel"
                                    fontSize: Math.max(10, Theme.fontSize - 2)
                                    onClicked: { root.pendingSsid = ""; passwordField.text = "" }
                                }
                            }
                        }
                    }

                    Text {
                        visible: root.otherNetworks.length === 0
                        width: parent.width
                        text: NetworkService.scanning ? "Scanning for networks…" : "No other Wi-Fi networks found. Click Scan to search again."
                        color: Theme.fgDescription
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                        wrapMode: Text.Wrap
                    }

                    Repeater {
                        model: root.otherNetworks
                        delegate: Rectangle {
                            id: netRow
                            required property var modelData
                            width: parent.width
                            height: 54
                            radius: Theme.radius
                            color: "transparent"
                            scale: rowHover.hovered ? 1.01 : 1.0
                            Behavior on scale { NumberAnimation { duration: HAnimation.fast; easing.type: Easing.OutCubic } }
                            HoverHandler { id: rowHover }
                            Row {
                                anchors.fill: parent
                                anchors.leftMargin: Theme.spaceMd
                                anchors.rightMargin: Theme.spaceMd
                                spacing: Theme.spaceMd
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.signalIcon(netRow.modelData.signal)
                                    color: netRow.modelData.saved ? Theme.accent : Theme.fg
                                    font.family: Theme.iconFontFamily
                                    font.pixelSize: Theme.fontSize + 6
                                }
                                Column {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.max(0, parent.width - (netRow.modelData.saved ? 210 : 120))
                                    spacing: 2
                                    Text {
                                        width: parent.width
                                        text: netRow.modelData.ssid
                                        color: Theme.fg
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize
                                        font.weight: Font.Medium
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        width: parent.width
                                        text: [netRow.modelData.signal + "%", netRow.modelData.band || "", netRow.modelData.secured ? netRow.modelData.security : "Open", netRow.modelData.saved ? "Saved" : ""].filter(Boolean).join(" · ")
                                        color: Theme.fgDescription
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontSize - 2
                                    }
                                }
                                SettingsActionButton {
                                    visible: netRow.modelData.saved
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 72
                                    height: 32
                                    text: "Forget"
                                    fontSize: Math.max(10, Theme.fontSize - 2)
                                    enabled: !NetworkService.busy
                                    disabledOpacity: 1
                                    onClicked: NetworkService.forget(netRow.modelData.ssid)
                                }
                                SettingsActionButton {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 84
                                    height: 32
                                    text: "Connect"
                                    fontSize: Math.max(10, Theme.fontSize - 2)
                                    enabled: !NetworkService.busy
                                    disabledOpacity: 1
                                    onClicked: root.requestConnect(netRow.modelData)
                                }
                            }
                        }
                    }

                    SettingsActionButton {
                        width: 210
                        height: 34
                        text: root.hiddenExpanded ? "Hide hidden network" : "+ Connect to hidden network"
                        fontSize: Math.max(10, Theme.fontSize - 2)
                        onClicked: root.hiddenExpanded = !root.hiddenExpanded
                    }

                    Rectangle {
                        visible: root.hiddenExpanded
                        width: parent.width
                        height: hiddenCol.implicitHeight + Theme.spaceMd * 2
                        radius: Theme.radius
                        color: Theme.hoverMuted
                        Column {
                            id: hiddenCol
                            x: Theme.spaceMd
                            y: Theme.spaceMd
                            width: parent.width - Theme.spaceMd * 2
                            spacing: Theme.spaceSm
                            TextField {
                                id: hiddenSsidField
                                ContextMenu.menu: null
                                width: parent.width
                                height: Theme.comfortableControlHeight
                                placeholderText: "Hidden network name (SSID)"
                                color: Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 1
                                background: Rectangle { radius: Theme.radius; color: Theme.surface; border.width: hiddenSsidField.activeFocus ? 1 : 0; border.color: Theme.accent }
                            }
                            Row {
                                width: parent.width
                                spacing: Theme.spaceSm
                                TextField {
                                    id: hiddenPassField
                                    ContextMenu.menu: null
                                    width: Math.max(120, parent.width - 158 - parent.spacing * 2)
                                    height: Theme.comfortableControlHeight
                                    echoMode: root.showHiddenPassword ? TextInput.Normal : TextInput.Password
                                    placeholderText: "Password (optional for open network)"
                                    color: Theme.fg
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSize - 1
                                    background: Rectangle { radius: Theme.radius; color: Theme.surface; border.width: hiddenPassField.activeFocus ? 1 : 0; border.color: Theme.accent }
                                }
                                SettingsActionButton {
                                    width: 64
                                    height: Theme.comfortableControlHeight
                                    text: root.showHiddenPassword ? "Hide" : "Show"
                                    fontSize: Math.max(10, Theme.fontSize - 2)
                                    onClicked: root.showHiddenPassword = !root.showHiddenPassword
                                }
                                SettingsActionButton {
                                    width: 86
                                    height: Theme.comfortableControlHeight
                                    text: "Connect"
                                    fontSize: Math.max(10, Theme.fontSize - 2)
                                    idleColor: Theme.accent
                                    foregroundColor: Theme.onAccentColor
                                    enabled: !NetworkService.busy && hiddenSsidField.text.trim().length > 0
                                    disabledOpacity: (hiddenSsidField.text.trim().length > 0) ? 1 : Theme.disabledOpacity
                                    onClicked: {
                                        var ssid = hiddenSsidField.text.trim()
                                        var pw = hiddenPassField.text
                                        hiddenSsidField.text = ""
                                        hiddenPassField.text = ""
                                        root.hiddenExpanded = false
                                        NetworkService.connectHidden(ssid, pw)
                                    }
                                }
                            }
                        }
                    }
                }

                SettingsSectionCard {
                    width: body.width
                    title: "Saved Networks"
                    visible: NetworkService.available && root.inactiveSavedProfiles.length > 0
                    Repeater {
                        model: root.inactiveSavedProfiles
                        delegate: Row {
                            id: savedRow
                            required property var modelData
                            width: parent.width
                            spacing: Theme.spaceMd
                            Column {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.max(0, parent.width - 210)
                                spacing: 2
                                Text {
                                    width: parent.width
                                    text: savedRow.modelData.ssid
                                    color: Theme.fg
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSize
                                    font.weight: Font.Medium
                                    elide: Text.ElideRight
                                }
                                Text {
                                    width: parent.width
                                    text: savedRow.modelData.autoconnect ? "Auto-connect on" : "Auto-connect off"
                                    color: Theme.fgDescription
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontSize - 2
                                }
                            }
                            SettingsActionButton {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 108
                                height: 32
                                text: savedRow.modelData.autoconnect ? "Disable auto" : "Enable auto"
                                fontSize: Math.max(10, Theme.fontSize - 2)
                                enabled: !NetworkService.busy
                                disabledOpacity: 1
                                onClicked: NetworkService.setAutoconnect(savedRow.modelData.name, !savedRow.modelData.autoconnect)
                            }
                            SettingsActionButton {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 72
                                height: 32
                                text: "Forget"
                                fontSize: Math.max(10, Theme.fontSize - 2)
                                enabled: !NetworkService.busy
                                disabledOpacity: 1
                                onClicked: NetworkService.forget(savedRow.modelData.name)
                            }
                        }
                    }
                }

                SettingsActionButton {
                    width: 240
                    height: 38
                    icon: UiCatalog.icons.settings
                    text: "Advanced Network Settings"
                    fontSize: Math.max(10, Theme.fontSize - 1)
                    activeFocusOnTab: true
                    focused: activeFocus
                    onClicked: UiState.runExternalFromSettings("Wi-Fi", ["nm-connection-editor"])
                    Keys.onReturnPressed: clicked()
                    Keys.onSpacePressed: clicked()
                }
            }
        }
    }
}
