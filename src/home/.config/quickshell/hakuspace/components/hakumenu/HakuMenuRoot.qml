import QtQuick
import Quickshell
import "../../services"
import "../motion" as Motion
import "../taskmanager" as TaskManager
import "../../config/UiCatalog.js" as Catalog
import "HakuMenuGeometry.js" as Geometry

FocusScope {
    id: root
    // Hosts retain this page and its geometry through the closing animation.
    property bool panelOpen: false
    property bool bottomAttached: UiState.hakuMenuStyle === "bottomFlare"
    property bool focusOnOpen: true
    property bool interactionOwned: false
    property string tab: "hakumenu"
    property string mode: UiState.hakuMenuMode
    property string query: UiState.hakuMenuQuery
    readonly property string tabStyle: ShellSettingsStore.hakuMenuTabStyle === "pill" ? "pill" : "underline"
    readonly property bool underlineStyle: tabStyle === "underline"
    readonly property bool pillStyle: tabStyle === "pill"
    readonly property int tabIndex: UiState.hakuPanelTabs.indexOf(tab)
    readonly property real heightRatio: Geometry.menuHeightRatio(tab, mode, Theme)
    readonly property bool controlTab: tab === "controlCenter"
    readonly property bool taskManagerTab: tab === "taskManager"
    readonly property bool reducedMotion: Quickshell.env("HAKUSPACE_REDUCED_MOTION") === "1"
    readonly property int switchDuration: reducedMotion ? 0 : HAnimation.hakuMenuResizeDuration
    readonly property real slideOffset: reducedMotion ? 0 : 72
    // Load on first visit and retain UI state until the host finishes closing.
    property bool miniLoaded: false
    readonly property ControlCenter controlCenter: controlLoader.item as ControlCenter
    readonly property alias mini: miniLoader.item
    // Include the root tabs and insets when sizing the embedded dashboard.
    readonly property real miniHeight: tabs.y + tabs.height + Theme.spaceSm + 8 + Theme.hakuMenuBottomPadding
        + (mini ? mini.content.implicitHeight : 0)
    // Carry the General editor's preferred size through the root tab header.
    readonly property real editorHeight: tab === "hakumenu" && menu.editorHeight > 0
        ? tabs.y + tabs.height - Theme.pad + menu.editorHeight : 0
    signal keyboardActivity()
    signal wallpaperRequested()
    focus: panelOpen && interactionOwned

    // Delegate focus only after the host has claimed keyboard ownership.
    function forcePrimaryFocus() {
        if (!panelOpen || !interactionOwned) return
        if (tab === "taskManager") {
            if (miniLoader.item) miniLoader.item.forcePrimaryFocus()
        } else if (controlTab) {
            if (controlCenter) controlCenter.forceFocus()
        } else menu.forceSearchFocus()
    }
    function clearPrimaryFocus() {
        menu.clearSearchFocus()
        if (controlCenter) controlCenter.focus = false
        if (miniLoader.item) miniLoader.item.clearPrimaryFocus()
    }
    // Retain each page's query and submode across root navigation.
    function syncPage() {
        clearPrimaryFocus()
        if (panelOpen && tab === "taskManager") miniLoaded = true
        if (focusOnOpen || interactionOwned) Qt.callLater(forcePrimaryFocus)
    }
    onTabChanged: syncPage()
    onPanelOpenChanged: syncPage()
    onInteractionOwnedChanged: {
        if (interactionOwned) Qt.callLater(forcePrimaryFocus)
        else clearPrimaryFocus()
    }
    readonly property string visualGroup: "menu"
    property string screenName: ""
    readonly property bool visualMounted: panelOpen && visible
    readonly property bool visualIdle: !interactionOwned
    property int chromeRegistration: 0

    function visualData() {
        return {host: bottomAttached ? "bottom" : "menu", shown: panelOpen && visible,
            style: tabStyle, page: taskManagerTab ? "performance" : controlTab ? "controlCenter" : "menu",
            underline: bottomDivider.visible, pill: tabSelectionPill.targetIndex >= 0,
            indicator_width: tabSelectionPill.width, indicator_height: tabSelectionPill.height}
    }
    Component.onCompleted: {
        syncPage()
        chromeRegistration = ChromeSettingsState.attach(root)
    }
    Component.onDestruction: ChromeSettingsState.detach(root)
    function movePage(delta, wrap) {
        var count = UiState.hakuPanelTabs.length
        var next = tabIndex + delta
        if (wrap) next = (next + count) % count
        if (next >= 0 && next < count) UiState.setHakuPanelTab(UiState.hakuPanelTabs[next])
    }

    Keys.priority: Keys.AfterItem
    Keys.onPressed: event => {
        keyboardActivity()
        if (event.modifiers & Qt.ControlModifier) {
            if (event.key === Qt.Key_Tab) {
                root.movePage(1, true)
                event.accepted = true
            } else if (event.key === Qt.Key_Left) {
                root.movePage(-1, false)
                event.accepted = true
            } else if (event.key === Qt.Key_Right) {
                root.movePage(1, false)
                event.accepted = true
            }
        }
    }
    Keys.onEscapePressed: event => {
        UiState.closeHakuMenu()
        event.accepted = true
    }

    // Match root navigation before a page consumes arrow keys in its search.
    Shortcut {
        sequences: ["Ctrl+Left", "Alt+Left"]
        context: Qt.WindowShortcut
        enabled: root.panelOpen && root.interactionOwned
        onActivated: {
            root.keyboardActivity()
            root.movePage(-1, false)
        }
    }
    Shortcut {
        sequences: ["Ctrl+Right", "Alt+Right"]
        context: Qt.WindowShortcut
        enabled: root.panelOpen && root.interactionOwned
        onActivated: {
            root.keyboardActivity()
            root.movePage(1, false)
        }
    }

    Item {
        id: tabs
        objectName: "hakumenu-root-tabs"
        x: Theme.hakuMenuLeftPadding
        y: Theme.hakuMenuTopPadding + (root.bottomAttached ? 8 : 0)
        width: Math.max(0, parent.width - Theme.hakuMenuLeftPadding - Theme.hakuMenuRightPadding)
        height: root.pillStyle ? Theme.fontSize * 4 : Theme.fontSize * 2.4 + Theme.gap * 2

        Rectangle {
            id: bottomDivider
            visible: root.underlineStyle
            anchors {
                left: parent.left
                right: parent.right
                bottom: parent.bottom
                bottomMargin: -8
                leftMargin: Theme.gap
                rightMargin: Theme.gap
            }
            height: 1
            color: Qt.alpha(Theme.fgMuted, 0.25)
        }

        Item {
            id: lane
            anchors.fill: parent
            anchors.leftMargin: Theme.gap
            anchors.rightMargin: Theme.gap
            onWidthChanged: tabSelectionPill.syncTarget(false)
            onHeightChanged: tabSelectionPill.syncTarget(false)

            Connections {
                target: root
                function onTabStyleChanged() {
                    Qt.callLater(function() { tabSelectionPill.syncTarget(false) })
                }
            }

            Motion.SelectionPill {
                id: tabSelectionPill
                z: 0
                coordinateSpace: lane
                targetIndex: root.pillStyle ? root.tabIndex : -1
                slotCount: root.pillStyle ? tabRepeater.count : 0
                slotSpacing: Theme.gap
                targetItem: {
                    if (root.pillStyle || tabRepeater.count <= 0) return null
                    var activeTab = tabRepeater.itemAt(root.tabIndex)
                    return activeTab ? activeTab.underlineTarget : null
                }
                normalColor: Theme.accent
                duration: root.reducedMotion ? 0 : (root.underlineStyle ? HAnimation.buttonPressDuration : HAnimation.spatial)
                trailFactor: root.underlineStyle ? 1.2 : HAnimation.trailFactor
            }
            Repeater {
                id: tabRepeater
                model: ["Menu", "Hub", "Performance"]
                Motion.MorphButton {
                    id: tabButton
                    required property string modelData
                    required property int index
                    readonly property string tabIcon: index === 0 ? Catalog.taskManagerIcons.menu
                        : index === 1 ? Catalog.icons.hub : Catalog.taskManagerIcons.overview
                    readonly property alias underlineTarget: underlineAnchor
                    z: 1
                    x: index * (width + Theme.gap)
                    width: Math.max(0, (lane.width - Theme.gap * (tabRepeater.count - 1)) / tabRepeater.count)
                    height: root.underlineStyle ? lane.height + 8 : lane.height
                    radius: Theme.radius
                    selected: root.tabIndex === index
                    selectedOverridesHover: root.pillStyle
                    idleColor: "transparent"
                    selectedColor: "transparent"
                    foregroundColor: Theme.fgMuted
                    selectedForegroundColor: root.pillStyle ? Theme.onAccentColor : Theme.accent
                    hoverScaleDelta: root.underlineStyle ? 0 : Theme.hakuMenuHoverScaleDelta
                    pressScaleDelta: root.underlineStyle ? 0 : 0.018
                    activeFocusOnTab: true
                    Accessible.role: Accessible.PageTab
                    Accessible.name: modelData
                    Accessible.selected: selected
                    onClicked: {
                        root.keyboardActivity()
                        UiState.setHakuPanelTab(UiState.hakuPanelTabs[index])
                        root.forcePrimaryFocus()
                    }
                    Keys.onReturnPressed: clicked()
                    Keys.onSpacePressed: clicked()

                    Item {
                        id: underlineAnchor
                        readonly property real radius: 1.5
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        width: Math.min(parent.width, Math.max(96, Math.ceil(underlineLabel.implicitWidth) + Theme.spaceXl * 2))
                        height: 2.5
                    }

                    // Fit stacked labels inside the existing tab height above the underline.
                    Column {
                        visible: root.underlineStyle
                        anchors.centerIn: parent
                        anchors.verticalCenterOffset: -4
                        width: parent.width
                        spacing: 4
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            height: font.pixelSize
                            text: tabButton.tabIcon
                            color: tabButton.foreground
                            font.family: Theme.iconFontFamily
                            font.pixelSize: Theme.iconLg
                            verticalAlignment: Text.AlignVCenter
                            Accessible.ignored: true
                        }
                        Text {
                            id: underlineLabel
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: Math.min(parent.width, implicitWidth)
                            height: font.pixelSize + 2
                            text: tabButton.modelData
                            color: tabButton.foreground
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 2
                            font.weight: tabButton.selected ? Font.Medium : Font.Normal
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            elide: Text.ElideRight
                        }
                    }

                    Row {
                        visible: root.pillStyle
                        anchors.centerIn: parent
                        spacing: Theme.spaceSm
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: tabButton.tabIcon
                            color: tabButton.foreground
                            font.family: Theme.iconFontFamily
                            font.pixelSize: Theme.iconMd
                            verticalAlignment: Text.AlignVCenter
                            Accessible.ignored: true
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.min(Math.max(0, tabButton.width - Theme.spaceMd * 2), implicitWidth)
                            text: tabButton.modelData
                            color: tabButton.foreground
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize + 1
                            font.weight: tabButton.selected ? Font.DemiBold : Font.Medium
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            elide: Text.ElideRight
                        }
                    }
                }
            }
        }
    }

    HakuMenuContent {
        id: menu
        anchors { top: tabs.bottom; topMargin: -Theme.pad; left: parent.left; right: parent.right; bottom: parent.bottom }
        panelOpen: root.panelOpen && root.tab === "hakumenu"
        focusOnOpen: false
        mode: root.mode
        query: root.query
        enabled: panelOpen
        opacity: root.tab === "hakumenu" ? 1 : 0
        visible: opacity > 0
        transform: Translate {
            x: root.tab === "hakumenu" ? 0 : -root.slideOffset
            Behavior on x { NumberAnimation { duration: root.switchDuration; easing.bezierCurve: HAnimation.hakuMenuResizeCurve } }
        }
        onKeyboardActivity: root.keyboardActivity()
        onWallpaperRequested: root.wallpaperRequested()
        onSettingsRequested: category => {
            var targetScreen = root.screenName || UiState.hakuMenuScreenName
            UiState.closeHakuMenu()
            UiState.openSettings(targetScreen, category)
        }
        Behavior on opacity { NumberAnimation { duration: root.switchDuration; easing.bezierCurve: HAnimation.hakuMenuResizeCurve } }
    }

    Loader {
        id: controlLoader
        anchors {
            top: tabs.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
            leftMargin: Theme.hakuMenuLeftPadding
            rightMargin: Theme.hakuMenuRightPadding
            bottomMargin: Theme.hakuMenuBottomPadding
            topMargin: Theme.spaceSm + 8
        }
        opacity: active ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: root.switchDuration; easing.bezierCurve: HAnimation.hakuMenuResizeCurve } }
        active: root.panelOpen && root.controlTab
        focus: active && root.interactionOwned
        sourceComponent: ControlCenter {
            onSettingsRequested: category => {
                var targetScreen = root.screenName
                UiState.closeHakuMenu()
                UiState.openSettings(targetScreen, category)
            }
            onCloseRequested: UiState.closeHakuMenu()
            onActionRequested: key => {
                if (key === "settings") UiState.openSettings(root.screenName)
                else if (key === "wallpaper") UiState.openWallpaperWorkspace(root.screenName)
            }
            onPowerActionRequested: id => {
                if (id === "logout") {
                    UiState.openActionMenu(root.screenName, "exit")
                    return
                }
                if (["suspend", "reboot", "poweroff", "hibernate", "lock"].indexOf(id) < 0) return
                if (!ShellActions.power(id)) return
                UiState.closeHakuMenu()
            }
        }
    }

    Loader {
        id: miniLoader
        anchors {
            top: tabs.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
            leftMargin: Theme.hakuMenuLeftPadding
            rightMargin: Theme.hakuMenuRightPadding
            bottomMargin: Theme.hakuMenuBottomPadding
            topMargin: Theme.spaceSm + 8
        }
        active: root.miniLoaded
        enabled: root.panelOpen && root.taskManagerTab
        opacity: root.taskManagerTab ? 1 : 0
        visible: opacity > 0
        transform: Translate {
            x: root.taskManagerTab ? 0 : root.slideOffset
            Behavior on x { NumberAnimation { duration: root.switchDuration; easing.bezierCurve: HAnimation.hakuMenuResizeCurve } }
        }
        onLoaded: if (root.focusOnOpen) root.forcePrimaryFocus()
        Behavior on opacity { NumberAnimation { duration: root.switchDuration; easing.bezierCurve: HAnimation.hakuMenuResizeCurve } }
        sourceComponent: TaskManager.TaskManagerMini {
            active: root.panelOpen && root.taskManagerTab
            interactionOwned: root.interactionOwned
            reducedMotion: root.reducedMotion
        }
    }
}
