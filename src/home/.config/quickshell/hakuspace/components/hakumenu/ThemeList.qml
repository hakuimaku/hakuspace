pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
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
    readonly property string targetScreen: UiState.hakuMenuScreenName || (Quickshell.screens.length ? Quickshell.screens[0].name : "")
    readonly property bool hikaiBackend: AppState.shellBackend === "hikai"
    readonly property var swatches: UiCatalog.accentPresetsForMode(Theme.isLight).filter(item => !item.isPicker && item.hex)
    readonly property string search: query.trim().replace(/^~/, "").trim().toLowerCase()
    readonly property bool runtimeReady: !SettingsCoordinator.busy && !SettingsCoordinator.runtimeError
    readonly property bool compactHeight: root.height < 260
    readonly property bool compactWidth: root.width < 680
    readonly property real cardPad: (compactHeight || compactWidth) ? Theme.spaceSm : Theme.cardPadding
    readonly property real gridGap: (compactHeight || compactWidth) ? Theme.spaceSm : Theme.spaceMd
    readonly property real controlHeight: compactHeight ? Math.max(30, Theme.compactControlHeight) : Math.max(42, Theme.comfortableControlHeight)
    readonly property real swatchDiameter: compactHeight ? 24 : (compactWidth ? 28 : 34)
    readonly property real quickBtnSize: compactHeight ? 30 : 36
    readonly property bool showAccent: matches("Accent Color Eyedropper Wallpaper Font Theme")
    readonly property bool showAppearance: matches("Appearance Dark Light Layout Shell Topbar Leftbar Taskbar")
    readonly property bool showBackend: matches("Shell Backend Hikai Classic")
    readonly property bool showSurface: matches("Surface Dockbar Desktop Icons Desktop Widgets Clock Calendar Note Random Wallpaper")
    readonly property bool showCava: matches("Cava Underbar Position Top Bottom Left Right Auto Dynamic Color Surface Accent")
    readonly property bool showWm: WindowModeSettings.supported && matches("WM Window Mode Tiling Floating Hyprbar Titlebar Follow Theme Dark Light Auto")
    readonly property bool wmLeaseActive: root.visible && WindowModeSettings.supported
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
    function setHyprbarColorMode(value) {
        SettingsCoordinator.set("shell.appearance.hyprbarFollowColorMode", value === "auto", false)
        if (value !== "auto") SettingsCoordinator.set("shell.appearance.hyprbarColorMode", value, false)
    }
    onWmLeaseActiveChanged: {
        if (wmLeaseActive) WindowModeSettings.acquire("hakumenu-theme")
        else WindowModeSettings.release("hakumenu-theme")
    }
    onSearchChanged: Qt.callLater(resetSelection)
    onVisibleChanged: {
        if (visible) {
            iconsState.reload()
            randomState.reload()
            Qt.callLater(resetSelection)
        } else highlightedLabelChanged("")
    }
    Component.onCompleted: {
        if (wmLeaseActive) WindowModeSettings.acquire("hakumenu-theme")
        Qt.callLater(resetSelection)
    }
    Component.onDestruction: WindowModeSettings.release("hakumenu-theme")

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
        size: "lg"
        fontSize: root.compactWidth ? Theme.fontSize - 2 : Theme.fontSize + 1
        iconSize: root.compactWidth ? Theme.fontSize : Theme.iconMd
        horizontalPadding: root.compactWidth ? Theme.spaceXs : Theme.spaceMd
        contentSpacing: Theme.spaceXs
        height: root.controlHeight
        Layout.preferredHeight: root.controlHeight
        hoverScaleDelta: Theme.controlHoverScaleDelta
        hoverColor: idleColor
        hoverScaleOnly: true
        disabledOpacity: 1
        bordered: false
        border.width: 0
        expandedBorderWidth: 0
        focused: false
        onHoveredChanged: if (hovered) root.select(this)
        onActiveFocusChanged: if (activeFocus) root.select(this)
    }
    component BentoSegment: Item {
        id: segment
        property var options: []
        property string value: ""
        signal chosen(string value)
        implicitHeight: root.controlHeight
        implicitWidth: (labelMetrics.width + (options.some(item => item.icon) ? (root.compactWidth ? Theme.fontSize : Theme.iconMd) + Theme.spaceXs : 0) + (root.compactWidth ? Theme.spaceXs / 2 : Theme.spaceSm) * 2) * options.length
            + Theme.spaceXs * Math.max(0, options.length - 1)
        height: implicitHeight
        TextMetrics {
            id: labelMetrics
            font.family: Theme.fontFamily
            font.pixelSize: root.compactWidth ? Theme.fontSize - 2 : Theme.fontSize + 1
            font.weight: Font.Medium
            text: segment.options.reduce((longest, item) => item.label.length > longest.length ? item.label : longest, "")
        }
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
                horizontalPadding: root.compactWidth ? Theme.spaceXs / 2 : Theme.spaceSm
                iconSize: root.compactWidth ? Theme.fontSize : Theme.iconMd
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
        clip: true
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
        contentHeight: cards.height
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        clip: true
        Controls.ScrollBar.vertical: Motion.HScrollBar { id: scrollbar }
        ColumnLayout {
            id: cards
            width: scroll.width - scrollbar.reservedGutter
            height: Math.max(scroll.height, cards.implicitHeight)
            spacing: root.gridGap

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredHeight: 52
                Layout.minimumHeight: Math.max(accentCard.visible ? accentCard.Layout.minimumHeight : 0, appearanceCard.visible ? appearanceCard.Layout.minimumHeight : 0)
                visible: root.showAccent || root.showAppearance
                spacing: root.gridGap

                BentoCard {
                    id: accentCard
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 56
                    Layout.minimumWidth: 6 * (root.swatchDiameter + 4) + Theme.spaceXs * 5 + root.cardPad * 2
                    Layout.minimumHeight: accentContents.implicitHeight + root.cardPad * 2
                    visible: root.showAccent
                    ColumnLayout {
                        id: accentContents
                        anchors.fill: parent
                        anchors.margins: root.cardPad
                        spacing: Theme.spaceSm
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spaceXs
                            BentoCaption { text: "Accent"; Layout.fillWidth: true }
                            BentoButton {
                                icon: UiCatalog.icons.eyedropper
                                tooltip: "Eyedropper"
                                Layout.preferredWidth: root.quickBtnSize
                                Layout.preferredHeight: root.quickBtnSize
                                onClicked: {
                                    if (SettingsCoordinator.read("ACCENT_COLOR_BASED_ON_WALLPAPER") === true)
                                        SettingsCoordinator.set("ACCENT_COLOR_BASED_ON_WALLPAPER", false, false)
                                    Quickshell.execDetached(["setsid", "-f", Env.binDir + "/accent_color_picker.sh"])
                                    root.launched(true)
                                }
                            }
                            BentoButton {
                                icon: UiCatalog.icons.wallpaper
                                tooltip: "Wallpaper"
                                Layout.preferredWidth: root.quickBtnSize
                                Layout.preferredHeight: root.quickBtnSize
                                onClicked: root.wallpaperRequested()
                            }
                            BentoButton {
                                icon: UiCatalog.icons.font
                                tooltip: "Font / Theme"
                                Layout.preferredWidth: root.quickBtnSize
                                Layout.preferredHeight: root.quickBtnSize
                                onClicked: {
                                    var screenName = UiState.hakuMenuScreenName
                                    root.launched(true)
                                    UiState.openActionMenu(screenName, "theme")
                                }
                            }
                        }
                        GridLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            columns: 6
                            columnSpacing: Theme.spaceXs
                            rowSpacing: Theme.gap
                            Repeater {
                                model: root.swatches
                                BentoButton {
                                    id: swatchButton
                                    Layout.preferredHeight: root.swatchDiameter + 4
                                    required property var modelData
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    Layout.minimumWidth: root.swatchDiameter + 4
                                    Layout.minimumHeight: root.swatchDiameter + 4
                                    radius: height / 2
                                    idleColor: "transparent"
                                    enabled: !accentProcess.running
                                    tooltip: modelData.label
                                    Accessible.name: modelData.label
                                    Accessible.selected: activeSwatch
                                    readonly property bool activeSwatch: String(Theme.accentSeed || Theme.accent).toLowerCase() === modelData.hex.toLowerCase()
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: root.swatchDiameter
                                        height: width
                                        radius: width / 2
                                        color: swatchButton.modelData.hex
                                        border.width: 1
                                        border.color: Qt.alpha(Theme.fg, 0.3)
                                    }
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: root.swatchDiameter + 4
                                        height: width
                                        radius: width / 2
                                        color: "transparent"
                                        border.width: swatchButton.activeSwatch ? 2 : 0
                                        border.color: Theme.fg
                                    }
                                    onClicked: root.applyAccent(modelData.hex)
                                }
                            }
                        }
                    }
                }

                BentoCard {
                    id: appearanceCard
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 44
                    Layout.minimumWidth: appearanceContents.implicitWidth + root.cardPad * 2
                    Layout.minimumHeight: appearanceContents.implicitHeight + root.cardPad * 2
                    visible: root.showAppearance
                    ColumnLayout {
                        id: appearanceContents
                        anchors.fill: parent
                        anchors.margins: root.cardPad
                        spacing: Theme.spaceSm
                        BentoSegment {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: root.controlHeight
                            options: [{value: "dark", label: "Dark", icon: UiCatalog.icons.moon}, {value: "light", label: "Light", icon: UiCatalog.icons.sun}]
                            value: Theme.isLight ? "light" : "dark"
                            enabled: ShellSettingsStore.ready && !ShellSettingsStore.loading && !ShellSettingsStore.saving
                            opacity: ShellSettingsStore.ready ? 1 : Theme.disabledOpacity
                            onChosen: value => ShellSettingsStore.applyColorMode(value)
                        }
                        BentoSegment {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: root.controlHeight
                            options: UiCatalog.statusBarLayouts
                            value: ChromeLayout.taskbarMode ? "taskbar" : ChromeLayout.leftBarMode ? "leftbar" : "topbar"
                            enabled: root.hikaiBackend && root.runtimeReady && ShellSettingsStore.ready
                            opacity: root.hikaiBackend && ShellSettingsStore.ready ? 1 : Theme.disabledOpacity
                            onChosen: value => SettingsCoordinator.set("layout", value)
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredHeight: 48
                Layout.minimumHeight: Math.max(surfaceCard.visible ? surfaceCard.Layout.minimumHeight : 0, cavaCard.visible ? cavaCard.Layout.minimumHeight : 0)
                visible: root.showSurface || root.showCava
                spacing: root.gridGap

                BentoCard {
                    id: surfaceCard
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 44
                    Layout.minimumWidth: Math.max(dockButton.implicitWidth, desktopButton.implicitWidth, randomButton.implicitWidth, widgetsButton.implicitWidth) + root.cardPad * 2
                    Layout.minimumHeight: surfaceContents.implicitHeight + root.cardPad * 2
                    visible: root.showSurface
                    readonly property bool stacked: width - root.cardPad * 2 < Math.max(dockButton.implicitWidth, widgetsButton.implicitWidth) + Math.max(desktopButton.implicitWidth, randomButton.implicitWidth) + Theme.spaceXs
                    GridLayout {
                        id: surfaceContents
                        anchors.fill: parent
                        anchors.margins: root.cardPad
                        columns: surfaceCard.stacked ? 1 : 2
                        rowSpacing: Theme.spaceSm
                        columnSpacing: Theme.spaceSm
                        BentoButton {
                            id: dockButton
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: root.controlHeight
                            icon: UiCatalog.icons.dockbar
                            text: "Dockbar"
                            enabled: root.hikaiBackend && !ChromeLayout.taskbarMode && root.runtimeReady
                            disabledOpacity: root.hikaiBackend && !ChromeLayout.taskbarMode ? 1 : Theme.disabledOpacity
                            selected: AppState.dockbarManualState
                            onClicked: SettingsCoordinator.set("dockbar", !AppState.dockbarManualState, false)
                        }
                        BentoButton {
                            id: desktopButton
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: root.controlHeight
                            icon: UiCatalog.icons.display
                            text: "Desktop Icons"
                            selected: iconsState.text().trim() === "1"
                            enabled: !actionProcess.running
                            onClicked: root.runAction("Desktop Icons")
                        }
                        BentoButton {
                            id: widgetsButton
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: root.controlHeight
                            text: "Desktop Widgets"
                            icon: UiCatalog.icons.widgets
                            enabled: root.hikaiBackend && DesktopWidgetService.enabled
                            disabledOpacity: Theme.disabledOpacity
                            selected: UiState.desktopWidgetDrawerOpen
                            onClicked: UiState.openDesktopWidgetDrawerFromHakuMenu()
                        }
                        BentoButton {
                            id: randomButton
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: root.controlHeight
                            icon: UiCatalog.icons.shuffle
                            text: "Random Wallpaper"
                            selected: randomState.text().trim() === "1"
                            enabled: !actionProcess.running
                            onClicked: root.runAction("Auto Random Wallpaper")
                        }
                    }
                }

                BentoCard {
                    id: cavaCard
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 56
                    Layout.minimumWidth: cavaContents.implicitWidth + root.cardPad * 2
                    Layout.minimumHeight: cavaContents.implicitHeight + root.cardPad * 2
                    visible: root.showCava
                    ColumnLayout {
                        id: cavaContents
                        anchors.fill: parent
                        anchors.margins: root.cardPad
                        spacing: Theme.spaceSm
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            spacing: Theme.spaceSm
                            BentoButton {
                                Layout.fillHeight: true
                                Layout.minimumHeight: root.controlHeight
                                icon: UiCatalog.icons.music
                                text: "Cava"
                                selected: AppState.cavaLayerState
                                enabled: root.runtimeReady
                                onClicked: SettingsCoordinator.set("cava", !AppState.cavaLayerState, false)
                            }
                            BentoSegment {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.minimumHeight: root.controlHeight
                                options: [{value: "surface", label: "Surface"}, {value: "accent", label: "Accent"}]
                                value: AppState.cavaColorMode
                                enabled: AppState.cavaLayerState && root.runtimeReady
                                opacity: AppState.cavaLayerState && root.hikaiBackend ? 1 : Theme.disabledOpacity
                                onChosen: value => SettingsCoordinator.set("cava-color", value, false)
                            }
                        }
                        BentoSegment {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: root.controlHeight
                            options: [{value: "top", label: "Top"}, {value: "bottom", label: "Bottom"}, {value: "left", label: "Left"}, {value: "right", label: "Right"}, {value: "auto", label: "Auto"}]
                            value: AppState.cavaDynamicPosition ? "auto" : AppState.cavaPosition
                            enabled: AppState.cavaLayerState && root.hikaiBackend && root.runtimeReady
                            opacity: AppState.cavaLayerState && root.hikaiBackend ? 1 : Theme.disabledOpacity
                            onChosen: value => root.setPosition(value)
                        }
                    }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredHeight: root.showWm ? 44 : 24
                Layout.minimumHeight: Math.max(backendCard.visible ? backendCard.Layout.minimumHeight : 0, wmCard.visible ? wmCard.Layout.minimumHeight : 0)
                visible: root.showBackend || root.showWm
                spacing: root.gridGap

                BentoCard {
                    id: backendCard
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 44
                    Layout.minimumWidth: backendButton.implicitWidth + root.cardPad * 2
                    Layout.minimumHeight: backendButton.implicitHeight + root.cardPad * 2
                    visible: root.showBackend
                    BentoButton {
                        id: backendButton
                        anchors.fill: parent
                        anchors.margins: root.cardPad
                        implicitHeight: root.controlHeight
                        icon: UiCatalog.icons.backend
                        text: "Shell Backend · " + (root.hikaiBackend ? "Hikai" : "Classic")
                        onClicked: {
                            var screenName = UiState.hakuMenuScreenName
                            root.launched(true)
                            UiState.openActionMenu(screenName, "backend")
                        }
                    }
                }

                BentoCard {
                    id: wmCard
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 56
                    Layout.minimumWidth: wmContents.implicitWidth + root.cardPad * 2
                    Layout.minimumHeight: wmContents.implicitHeight + root.cardPad * 2
                    visible: root.showWm
                    ColumnLayout {
                        id: wmContents
                        anchors.fill: parent
                        anchors.margins: root.cardPad
                        spacing: Theme.spaceSm
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            spacing: Theme.spaceSm
                            BentoButton {
                                Layout.fillHeight: true
                                Layout.minimumHeight: root.controlHeight
                                icon: UiCatalog.icons.window
                                text: "Hyprbar"
                                tooltip: "Toggle Hyprbar (SUPER + SHIFT + W)"
                                selected: WindowModeSettings.barsEnabled
                                enabled: WindowModeSettings.canToggleBars
                                disabledOpacity: Theme.disabledOpacity
                                onClicked: WindowModeSettings.setBarsVisible(!WindowModeSettings.barsEnabled)
                            }
                            BentoSegment {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.minimumHeight: root.controlHeight
                                options: [{value: "tiling", label: "Tiling"}, {value: "floating", label: "Floating"}]
                                value: WindowModeSettings.displayedMode === "tiling" || WindowModeSettings.displayedMode === "floating"
                                    ? WindowModeSettings.displayedMode : ""
                                enabled: WindowModeSettings.canTiling || WindowModeSettings.canFloating
                                opacity: (WindowModeSettings.canTiling || WindowModeSettings.canFloating) ? 1 : Theme.disabledOpacity
                                onChosen: value => WindowModeSettings.submit(value)
                            }
                        }
                        BentoSegment {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: root.controlHeight
                            options: [
                                {value: "auto", label: "Auto"},
                                {value: "dark", label: "Dark", icon: UiCatalog.icons.moon},
                                {value: "light", label: "Light", icon: UiCatalog.icons.sun}
                            ]
                            value: ShellSettingsStore.hyprbarFollowColorMode ? "auto" : ShellSettingsStore.hyprbarColorMode
                            enabled: root.hikaiBackend && ShellSettingsStore.ready && !ShellSettingsStore.loading && !ShellSettingsStore.saving
                            opacity: root.hikaiBackend && ShellSettingsStore.ready ? 1 : Theme.disabledOpacity
                            onChosen: value => root.setHyprbarColorMode(value)
                        }
                    }
                }
            }
            UI.Banner {
                Layout.fillWidth: true
                visible: message.length > 0
                variant: "inline"
                tone: "danger"
                message: root.actionError || ShellSettingsStore.error || SettingsCoordinator.runtimeError
                    || (WindowModeSettings.supported ? (WindowModeSettings.actionError || WindowModeSettings.readError) : "")
            }
            BentoCaption {
                Layout.alignment: Qt.AlignHCenter
                visible: !root.showAccent && !root.showAppearance && !root.showSurface && !root.showCava && !root.showBackend && !root.showWm
                text: "No Theme actions"
            }
        }
    }
}
