pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../../services"
import "../../config/UiCatalog.js" as UiCatalog
import "../motion" as Motion
import "../ui" as UI

Item {
    id: root

    property string query: ""
    property real leftColumnWidth: width
    property real stateColumnWidth: 0
    property real columnGap: Theme.gap * 2
    property color rowHoverColor: Theme.hoverMuted
    property color rowSelectedColor: Theme.accent
    property var currentControl: null
    readonly property bool hikaiBackend: AppState.shellBackend === "hikai"
    readonly property var swatches: UiCatalog.accentPresetsForMode(Theme.isLight).filter(item => !item.isPicker && item.hex)
    readonly property string search: query.trim().replace(/^~/, "").trim().toLowerCase()
    readonly property bool runtimeReady: !SettingsCoordinator.busy && !SettingsCoordinator.runtimeError
    readonly property real controlHeight: Theme.controlHeight
    property string actionError: ""

    signal launched(bool closeMenu)
    signal wallpaperRequested()
    signal highlightedLabelChanged(string label)

    function matches(labels) { return !search || labels.toLowerCase().indexOf(search) >= 0 }
    function controls(item, result) {
        if (!item.visible || !item.enabled) return
        if (item.themeControl === true) result.push(item)
        for (let i = 0; i < item.children.length; i++) controls(item.children[i], result)
    }
    function availableControls() {
        var result = []
        controls(cards, result)
        return result
    }
    function select(control) {
        currentControl = control
        if (visible) highlightedLabelChanged(control ? control.Accessible.name : "")
        if (control) {
            const y = control.mapToItem(cards, 0, 0).y
            if (y < scroll.contentY) scroll.contentY = y
            else if (y + control.height > scroll.contentY + scroll.height)
                scroll.contentY = Math.min(scroll.contentHeight - scroll.height, y + control.height - scroll.height)
        }
    }
    function resetSelection() {
        select(availableControls()[0] || null)
        scroll.contentY = 0
    }
    function moveSelection(delta) {
        var items = availableControls()
        var index = items.indexOf(currentControl)
        select(items[Math.max(0, Math.min(items.length - 1, index < 0 ? 0 : index + delta))] || null)
    }
    function activateCurrent() {
        var items = availableControls()
        if (items.indexOf(currentControl) < 0) resetSelection()
        if (currentControl) currentControl.clicked()
    }
    function runAction(action) {
        if (actionProcess.running) return
        actionError = ""
        actionProcess.command = [Env.binDir + "/hm_theme.sh", action]
        actionProcess.running = true
        launched(false)
    }
    function applyAccent(hex) {
        if (accentProcess.running || !/^#[0-9a-fA-F]{6}$/.test(hex)) return
        actionError = ""
        if (SettingsCoordinator.read("ACCENT_COLOR_BASED_ON_WALLPAPER") === true)
            SettingsCoordinator.set("ACCENT_COLOR_BASED_ON_WALLPAPER", false, false)
        accentProcess.command = [Env.binDir + "/theme_ctl.sh", "set-accent", hex]
        accentProcess.running = true
    }
    function setPosition(value) {
        SettingsCoordinator.set("cava-dynamic", value === "auto", false)
        if (value !== "auto") SettingsCoordinator.set("cava-position", value, false)
    }
    onSearchChanged: Qt.callLater(resetSelection)
    onVisibleChanged: {
        if (visible) {
            iconsState.reload()
            randomState.reload()
            Qt.callLater(resetSelection)
        } else highlightedLabelChanged("")
    }
    Component.onCompleted: Qt.callLater(resetSelection)

    FileView {
        id: iconsState
        path: Env.stateDesktopIconsEnabled
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
    }
    FileView {
        id: randomState
        path: "/tmp/random_wallpaper_status"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
    }
    Process {
        id: actionProcess
        stderr: StdioCollector { id: actionStderr }
        onExited: code => { if (code !== 0) root.actionError = actionStderr.text.trim() || "Action failed" }
    }
    Process {
        id: accentProcess
        stderr: StdioCollector { id: accentStderr }
        onExited: code => { if (code !== 0) root.actionError = accentStderr.text.trim() || "Accent failed" }
    }

    component BentoButton: UI.Button {
        id: button
        property bool themeControl: true
        size: "sm"
        fontSize: Theme.fontSize - 1
        height: root.controlHeight
        Layout.preferredHeight: root.controlHeight
        hoverScaleDelta: Theme.controlHoverScaleDelta
        hoverColor: idleColor
        focused: activeFocus || root.currentControl === this
        onHoveredChanged: if (hovered) root.select(this)
        onActiveFocusChanged: if (activeFocus) root.select(this)
    }
    component BentoSegment: Item {
        id: segment
        property var options: []
        property string value: ""
        signal chosen(string value)
        implicitHeight: root.controlHeight
        height: implicitHeight
        Rectangle {
            anchors.fill: parent
            radius: Theme.radius
            color: Theme.surfaceQuiet
        }
        Motion.SelectionPill {
            targetIndex: segment.options.map(item => item.value).indexOf(segment.value)
            slotCount: segment.options.length
            slotSpacing: Theme.spaceXs
            duration: HAnimation.spatial
        }
        Repeater {
            model: segment.options
            BentoButton {
                required property var modelData
                required property int index
                x: index * (width + Theme.spaceXs)
                width: Math.max(0, (segment.width - Theme.spaceXs * (segment.options.length - 1)) / segment.options.length)
                height: segment.height
                text: modelData.label
                icon: modelData.icon || ""
                iconSize: Theme.iconSm
                selected: segment.value === modelData.value
                idleColor: "transparent"
                selectedColor: "transparent"
                focusColor: "transparent"
                selectedForegroundColor: Theme.onAccentColor
                disabledOpacity: 1
                Accessible.name: modelData.label
                Accessible.selected: selected
                onClicked: segment.chosen(modelData.value)
            }
        }
    }
    component BentoCard: Rectangle {
        radius: Theme.largeRadius
        color: Theme.surfaceSubtle(2.05)
    }
    component BentoCaption: Text {
        color: Theme.fgMuted
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSize - 2
        font.weight: Font.Medium
    }

    Flickable {
        id: scroll
        anchors.fill: parent
        contentWidth: width
        contentHeight: cards.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        clip: true
        ScrollBar.vertical: Motion.HScrollBar { id: scrollbar }
        Column {
            id: cards
            width: scroll.width - scrollbar.reservedGutter
            spacing: Theme.spaceMd

            BentoCard {
                width: parent.width
                height: appearance.implicitHeight + Theme.cardPadding * 2
                visible: root.matches("Appearance Dark Light Accent Color Eyedropper Wallpaper Font Theme")
                ColumnLayout {
                    id: appearance
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.cardPadding }
                    spacing: Theme.spaceMd
                    RowLayout {
                        Layout.fillWidth: true
                        BentoCaption { text: "Appearance"; Layout.fillWidth: true }
                        BentoSegment {
                            Layout.preferredWidth: Math.min(260, appearance.width * 0.48)
                            options: [{value: "dark", label: "Dark", icon: UiCatalog.icons.moon}, {value: "light", label: "Light", icon: UiCatalog.icons.sun}]
                            value: Theme.isLight ? "light" : "dark"
                            enabled: ShellSettingsStore.ready && !ShellSettingsStore.loading && !ShellSettingsStore.saving
                            onChosen: value => ShellSettingsStore.applyColorMode(value)
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spaceMd
                        Repeater {
                            model: root.swatches
                            BentoButton {
                                id: swatchButton
                                required property var modelData
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.preferredWidth: root.controlHeight
                                Layout.preferredHeight: root.controlHeight
                                radius: height / 2
                                idleColor: "transparent"
                                enabled: !accentProcess.running
                                tooltip: modelData.label
                                Accessible.name: modelData.label
                                readonly property bool activeSwatch: String(Theme.accentSeed || Theme.accent).toLowerCase() === modelData.hex.toLowerCase()
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: Math.max(1, Math.min(parent.width - Theme.spaceXs, root.controlHeight - Theme.spaceSm))
                                    height: width
                                    radius: width / 2
                                    color: swatchButton.modelData.hex
                                    border.width: 1
                                    border.color: Qt.alpha(Theme.fg, 0.3)
                                }
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: Math.max(1, Math.min(parent.width - 1, root.controlHeight - 2))
                                    height: width
                                    radius: width / 2
                                    color: "transparent"
                                    border.width: parent.activeSwatch ? 2 : 0
                                    border.color: Theme.fg
                                }
                                onClicked: root.applyAccent(modelData.hex)
                            }
                        }
                        BentoButton {
                            icon: UiCatalog.icons.eyedropper; tooltip: "Eyedropper"
                            Layout.preferredWidth: root.controlHeight
                            onClicked: {
                                if (SettingsCoordinator.read("ACCENT_COLOR_BASED_ON_WALLPAPER") === true)
                                    SettingsCoordinator.set("ACCENT_COLOR_BASED_ON_WALLPAPER", false, false)
                                Quickshell.execDetached(["setsid", "-f", Env.binDir + "/accent_color_picker.sh"])
                                root.launched(true)
                            }
                        }
                        BentoButton {
                            icon: UiCatalog.icons.wallpaper; tooltip: "Wallpaper"
                            Layout.preferredWidth: root.controlHeight
                            onClicked: root.wallpaperRequested()
                        }
                        BentoButton {
                            icon: UiCatalog.icons.font; tooltip: "Font / Theme"
                            Layout.preferredWidth: root.controlHeight
                            onClicked: {
                                var screenName = UiState.hakuMenuScreenName
                                root.launched(true)
                                UiState.openActionMenu(screenName, "theme")
                            }
                        }
                    }
                }
            }

            BentoCard {
                width: parent.width
                height: layoutControls.implicitHeight + Theme.cardPadding * 2
                visible: root.matches("Layout Shell Topbar Leftbar Taskbar Dockbar Desktop Icons Random Wallpaper")
                ColumnLayout {
                    id: layoutControls
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.cardPadding }
                    spacing: Theme.spaceMd
                    RowLayout {
                        Layout.fillWidth: true
                        BentoCaption { text: "Shell Layout"; Layout.fillWidth: true }
                        BentoSegment {
                            Layout.preferredWidth: Math.min(420, layoutControls.width * 0.68)
                            options: UiCatalog.statusBarLayouts
                            value: ChromeLayout.taskbarMode ? "taskbar" : ChromeLayout.leftBarMode ? "leftbar" : "topbar"
                            enabled: root.hikaiBackend && root.runtimeReady && ShellSettingsStore.ready
                            opacity: enabled ? 1 : 0.45
                            onChosen: value => SettingsCoordinator.set("layout", value)
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spaceMd
                        BentoButton {
                            Layout.fillWidth: true
                            icon: UiCatalog.icons.dockbar; text: "Dockbar"
                            enabled: root.hikaiBackend && !ChromeLayout.taskbarMode && root.runtimeReady
                            selected: AppState.dockbarManualState
                            onClicked: SettingsCoordinator.set("dockbar", !AppState.dockbarManualState, false)
                        }
                        BentoButton {
                            Layout.fillWidth: true
                            icon: UiCatalog.icons.display; text: "Desktop Icons"
                            selected: iconsState.text().trim() === "1"
                            enabled: !actionProcess.running
                            onClicked: root.runAction("Desktop Icons")
                        }
                        BentoButton {
                            Layout.fillWidth: true
                            icon: UiCatalog.icons.shuffle; text: "Random Wallpaper"
                            selected: randomState.text().trim() === "1"
                            enabled: !actionProcess.running
                            onClicked: root.runAction("Auto Random Wallpaper")
                        }
                    }
                }
            }

            BentoCard {
                width: parent.width
                height: root.controlHeight + Theme.cardPadding * 2
                visible: root.matches("Cava Underbar Position Top Bottom Left Right Auto Dynamic Color Surface Accent")
                RowLayout {
                    anchors.fill: parent
                    anchors.margins: Theme.cardPadding
                    spacing: Theme.spaceMd
                    BentoButton {
                        icon: UiCatalog.icons.music; text: "Cava"
                        Layout.preferredWidth: Theme.fontSize * 6
                        selected: AppState.cavaLayerState
                        enabled: root.runtimeReady
                        onClicked: SettingsCoordinator.set("cava", !AppState.cavaLayerState, false)
                    }
                    BentoSegment {
                        Layout.fillWidth: true
                        Layout.preferredWidth: Theme.fontSize * 22
                        options: [{value: "top", label: "Top"}, {value: "bottom", label: "Bottom"}, {value: "left", label: "Left"}, {value: "right", label: "Right"}, {value: "auto", label: "Auto"}]
                        value: AppState.cavaDynamicPosition ? "auto" : AppState.cavaPosition
                        enabled: AppState.cavaLayerState && root.hikaiBackend && root.runtimeReady
                        opacity: enabled ? 1 : 0.45
                        onChosen: value => root.setPosition(value)
                    }
                    BentoSegment {
                        Layout.fillWidth: true
                        Layout.preferredWidth: Theme.fontSize * 12
                        options: [{value: "surface", label: "Surface"}, {value: "accent", label: "Accent"}]
                        value: AppState.cavaColorMode
                        enabled: AppState.cavaLayerState && root.runtimeReady
                        opacity: enabled ? 1 : 0.45
                        onChosen: value => SettingsCoordinator.set("cava-color", value, false)
                    }
                }
            }
            UI.Banner {
                width: parent.width
                visible: message.length > 0
                variant: "inline"
                tone: "danger"
                message: root.actionError || ShellSettingsStore.error || SettingsCoordinator.runtimeError
            }
            BentoCaption {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: !root.matches("Appearance Dark Light Accent Color Eyedropper Wallpaper Font Theme")
                    && !root.matches("Layout Shell Topbar Leftbar Taskbar Dockbar Desktop Icons Random Wallpaper")
                    && !root.matches("Cava Underbar Position Top Bottom Left Right Auto Dynamic Color Surface Accent")
                text: "No Theme actions"
            }
        }
    }
}
