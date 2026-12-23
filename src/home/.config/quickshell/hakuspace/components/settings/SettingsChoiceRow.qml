import QtQuick
import QtQuick.Controls
import QtQuick.Window
import "../../services"
import "../motion" as Motion

SettingsActionButton {
    id: root
    // The selector and menu reuse Hikai's morph buttons and liquid selection surface.
    required property var options
    required property var value
    property Item shortcutTarget: null
    property Item popupParent: null
    function findAncestorPopupHost() {
        for (let p = root.parent; p; p = p.parent) {
            if (p.popupHost) return p.popupHost
        }
        return null
    }
    readonly property Item resolvedPopupHost: popupParent
        || (root.Window.window ? findAncestorPopupHost() : null)
        || root.Overlay.overlay
        || (root.Window.window ? root.Window.window.contentItem : null) || root
    property bool positioningMenu: false
    property bool menuWasOpenOnPress: false
    property double lastMenuHideMs: 0
    property bool searchable: false
    property bool opensAbove: false
    property bool popupFadeOnly: false
    property real popupWidth: width
    property bool showTriggerSubtitle: true
    property bool compactTrigger: false
    property real optionTitleWidth: 0
    property bool loading: false
    property string statusMessage: ""
    property string searchPlaceholder: "Search…"
    property alias triggerIconColor: triggerContent.iconColor
    property alias triggerIconPixelSize: triggerContent.iconPixelSize
    property alias triggerTitlePixelSize: triggerContent.titlePixelSize
    property alias triggerCenterTitle: triggerContent.centerTitle
    property alias triggerArrowColor: arrow.color
    property alias triggerArrowText: arrow.text
    property alias triggerArrowFontFamily: arrow.font.family
    property alias triggerArrowPixelSize: arrow.font.pixelSize
    property alias triggerArrowRotation: arrow.rotation
    property alias popupBackgroundColor: menuBackground.color
    property alias popupBorderWidth: menuBackground.border.width
    readonly property var visibleOptions: searchable
        ? options.filter(option => {
            var q = search.text.trim().toLowerCase()
            return option.label.toLowerCase().includes(q)
                || (option.subtitle && String(option.subtitle).toLowerCase().includes(q))
        })
        : options
    readonly property int selectedIndex: options.findIndex(option => option.value === value)
    readonly property var selectedOption: selectedIndex >= 0 ? options[selectedIndex] : null
    readonly property string currentLabel: selectedOption ? selectedOption.label : searchable && value ? String(value) : "Choose…"
    readonly property string currentSubtitle: selectedOption && selectedOption.subtitle ? String(selectedOption.subtitle) : ""
    readonly property string currentIcon: selectedOption && selectedOption.icon ? String(selectedOption.icon) : ""
    readonly property bool hasSubtitleOptions: options.some(option => !!(option && option.subtitle && String(option.subtitle).length > 0))
    readonly property real optionRowHeight: Theme.comfortableControlHeight
    readonly property real groupLabelHeight: Math.max(16, Theme.fontSize + 4)
    readonly property real firstGroupHeaderHeight: groupLabelHeight + Theme.spaceXs
    readonly property real nextGroupHeaderHeight: Theme.spaceSm + 1 + Theme.spaceSm + groupLabelHeight + Theme.spaceXs
    readonly property real groupHeadersHeight: {
        var h = 0
        var prev = ""
        for (var i = 0; i < visibleOptions.length; i++) {
            var g = visibleOptions[i] && visibleOptions[i].group ? String(visibleOptions[i].group) : ""
            if (!g || g === prev) continue
            h += prev.length > 0 ? nextGroupHeaderHeight : firstGroupHeaderHeight
            prev = g
        }
        return h
    }
    readonly property real maxPopupHeight: resolvedPopupHost
        ? Math.min(380, Math.max(200, resolvedPopupHost.height - Theme.spaceMd * 2))
        : 380
    property bool autoOpenAbove: false
    property real availablePopupHeight: maxPopupHeight
    readonly property bool effectiveOpensAbove: opensAbove || autoOpenAbove
    readonly property string previewValue: menu.opened && choices.currentIndex >= 0 && choices.currentIndex < visibleOptions.length
        ? String(visibleOptions[choices.currentIndex].value)
        : String(value !== undefined && value !== null ? value : "")
    readonly property bool settingsNavOwnsVertical: menu.visible
    readonly property bool settingsNavOwnsHorizontal: menu.visible
    readonly property bool popupOpen: menu.visible
    signal chosen(var value)
    signal refreshRequested()
    onVisibleOptionsChanged: if (menu.visible) { menu.syncingChoices = true; syncMenuPosition(); syncChoices(true); menu.syncingChoices = false }
    onResolvedPopupHostChanged: if (menu.visible) syncMenuPosition()
    onPopupWidthChanged: if (menu.visible) syncMenuPosition()
    onOpensAboveChanged: if (menu.visible) syncMenuPosition()
    onWidthChanged: if (menu.visible) syncMenuPosition()
    onHeightChanged: if (menu.visible) syncMenuPosition()
    onXChanged: if (menu.visible) syncMenuPosition()
    onYChanged: if (menu.visible) syncMenuPosition()
    implicitHeight: optionRowHeight
    height: implicitHeight
    text: ""
    idleColor: Theme.hoverMuted
    hoverColor: idleColor
    focusColor: idleColor
    foregroundColor: Theme.fg
    radius: height / 2
    border.width: 0
    border.color: activeFocus || menu.visible ? Theme.accent : Theme.hoverMuted
    hoverScaleDelta: 0
    hoverXScaleDelta: 0
    pressScaleDelta: 0
    pressXScaleDelta: 0
    activeFocusOnTab: enabled
    focused: activeFocus
    Accessible.name: currentSubtitle ? currentLabel + ", " + currentSubtitle : currentLabel
    Keys.forwardTo: shortcutTarget ? [shortcutTarget] : []
    onPressedChanged: if (pressed) menuWasOpenOnPress = menu.visible || Date.now() - lastMenuHideMs < 80
    onClicked: {
        if (menu.visible || menuWasOpenOnPress) menu.close()
        else { syncMenuPosition(); menu.open() }
        menuWasOpenOnPress = false
    }
    Keys.onReturnPressed: root.clicked()
    Keys.onEnterPressed: root.clicked()
    Keys.onSpacePressed: root.clicked()
    SettingsChoiceOptionContent {
        id: triggerContent
        anchors {
            left: parent.left
            leftMargin: root.compactTrigger ? Theme.spaceSm : Theme.spaceLg
            right: arrow.left
            rightMargin: root.compactTrigger ? Theme.spaceSm : Theme.spaceMd
            verticalCenter: parent.verticalCenter
        }
        spacing: root.compactTrigger ? Theme.spaceSm : Theme.spaceMd
        iconText: root.currentIcon
        titleText: root.currentLabel
        subtitleText: root.showTriggerSubtitle ? root.currentSubtitle : ""
        titleColor: root.foreground
        subtitleColor: Theme.fgMuted
        richLayout: root.showTriggerSubtitle && root.hasSubtitleOptions
        titleWeight: root.hasSubtitleOptions ? Font.Medium : Font.Normal
    }
    Text {
        id: arrow
        anchors {
            right: parent.right
            rightMargin: root.compactTrigger ? Theme.spaceSm : Theme.spaceLg
            verticalCenter: parent.verticalCenter
        }
        height: root.compactTrigger ? root.height : implicitHeight
        verticalAlignment: Text.AlignVCenter
        text: Theme.dropdownArrowIcon
        color: Theme.fgDim
        font.family: Theme.dropdownArrowFontFamily
        font.pixelSize: Theme.dropdownArrowPixelSize
        rotation: root.opensAbove ? 0 : 180
    }
    function syncMenuPosition() {
        var host = root.resolvedPopupHost
        if (!host || root.positioningMenu) return
        root.positioningMenu = true
        var edge = Theme.spaceMd
        var gap = Theme.spaceSm
        var center = root.mapToItem(host, root.width / 2, root.height / 2)
        var left = center.x - root.width / 2
        var top = center.y - root.height / 2
        var bottom = center.y + root.height / 2
        var desired = Math.max(root.optionRowHeight, root.visibleOptions.length * (root.optionRowHeight + choices.spacing) - choices.spacing + root.groupHeadersHeight)
            + (root.searchable ? search.height + Theme.spaceSm : 0) + menu.padding * 2
        var spaceBelow = host.height - bottom - edge - gap
        var spaceAbove = top - edge - gap
        root.autoOpenAbove = root.opensAbove
            || (spaceBelow < Math.min(root.maxPopupHeight, desired) && spaceAbove > spaceBelow)
        root.availablePopupHeight = Math.max(0, Math.min(root.maxPopupHeight,
            host.height - edge * 2, root.autoOpenAbove ? spaceAbove : spaceBelow))
        var menuW = Math.min(Math.round(root.popupWidth > 0 ? root.popupWidth : root.width), Math.max(0, Math.floor(host.width - edge * 2)))
        menu.width = menuW
        var menuH = Math.min(root.availablePopupHeight, desired)
        menu.x = Math.max(edge, Math.min(left, host.width - edge - menuW))
        menu.y = Math.max(edge, Math.min(root.autoOpenAbove ? top - gap - menuH : bottom + gap,
            host.height - edge - menuH))
        root.positioningMenu = false
    }

    Connections {
        target: root.resolvedPopupHost
        function onWidthChanged() { if (menu.visible) root.syncMenuPosition() }
        function onHeightChanged() { if (menu.visible) root.syncMenuPosition() }
    }
    Popup {
        id: menu
        objectName: "settings-choice-popup"
        parent: root.resolvedPopupHost
        popupType: Popup.Item
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        transformOrigin: root.effectiveOpensAbove ? Item.BottomLeft : Item.TopLeft
        enter: Transition {
            ParallelAnimation {
                NumberAnimation { property: "opacity"; from: 0; to: 1; duration: HAnimation.fast; easing.type: Easing.OutCubic }
                NumberAnimation { property: "scale"; from: root.popupFadeOnly ? 1 : 0.98; to: 1; duration: root.popupFadeOnly ? 0 : HAnimation.fast; easing.type: Easing.OutCubic }
            }
        }
        exit: Transition {
            ParallelAnimation {
                NumberAnimation { property: "opacity"; to: 0; duration: root.popupFadeOnly ? HAnimation.fast : 120; easing.type: Easing.OutCubic }
                NumberAnimation { property: "scale"; to: root.popupFadeOnly ? 1 : 0.98; duration: root.popupFadeOnly ? 0 : 120; easing.type: Easing.OutCubic }
            }
        }
        height: Math.min(root.availablePopupHeight, Math.max(root.optionRowHeight, root.visibleOptions.length * (root.optionRowHeight + choices.spacing) - choices.spacing + root.groupHeadersHeight)
            + (root.searchable ? search.height + Theme.spaceSm : 0) + padding * 2)
        padding: Theme.spaceMd
        margins: -1
        onHeightChanged: if (visible) root.syncMenuPosition()
        focus: true
        property bool pointerMoved: false
        property bool syncingChoices: false
        property real lastPointerX: NaN
        property real lastPointerY: NaN
        property var highlightedValue: undefined
        property var highlightedOptions: null
        onAboutToShow: {
            pointerMoved = false
            lastPointerX = NaN
            lastPointerY = NaN
            search.text = ""
            root.syncMenuPosition()
            root.refreshRequested()
            root.syncChoices()
            root.syncMenuPosition()
        }
        onOpened: {
            Qt.callLater(() => {
                if (!menu.visible) return
                menu.syncingChoices = true
                if (!menu.pointerMoved && choices.currentIndex >= 0) choices.positionViewAtIndex(choices.currentIndex, ListView.Contain)
                selectionPill.syncTarget(true)
                menu.syncingChoices = false
            })
            root.searchable ? search.focusSearch() : choices.forceActiveFocus()
        }
        onAboutToHide: root.lastMenuHideMs = Date.now()
        onClosed: {
            pointerMoved = false
            lastPointerX = NaN
            lastPointerY = NaN
            if (root.visible) root.forceActiveFocus()
        }
        background: Rectangle {
            id: menuBackground
            color: Theme.surface
            radius: Theme.largeRadius
            border.width: 0
            border.color: Theme.hoverMuted
        }
        contentItem: Item {
            SettingsSearchField {
                id: search
                objectName: "settings-choice-search"
                visible: root.searchable
                width: parent.width
                placeholderText: root.searchPlaceholder
                accessibleName: "Search options"
                onAccepted: root.choose(choices.currentIndex)
                onNextRequested: if (choices.count) { choices.currentIndex = Math.max(0, choices.currentIndex); choices.forceActiveFocus() }
                onEscapeRequested: text = ""
            }
            Text {
                anchors.centerIn: choices
                width: choices.width
                visible: root.loading || root.statusMessage.length > 0 || !root.visibleOptions.length
                text: root.loading ? "Loading…" : root.statusMessage || "No matching options"
                color: Theme.fgMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize - 1
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
            }
            ListView {
                id: choices
                objectName: "settings-choice-list"
                anchors { left: parent.left; right: parent.right; top: parent.top; bottom: parent.bottom; topMargin: search.visible ? search.height + Theme.spaceSm : 0 }
                clip: true
                focus: true
                enabled: !root.loading && !root.statusMessage.length
                spacing: Theme.spaceXs
                model: root.visibleOptions
                currentIndex: -1
                highlightFollowsCurrentItem: false
                boundsBehavior: Flickable.StopAtBounds
                onCurrentIndexChanged: {
                    if (model === menu.highlightedOptions && currentIndex >= 0 && currentIndex < root.visibleOptions.length)
                        menu.highlightedValue = root.visibleOptions[currentIndex].value
                }
                onContentYChanged: if (listHover.hovered && !menu.syncingChoices) {
                    root.selectPointerOption()
                    Qt.callLater(root.selectPointerOption)
                }
                ScrollBar.vertical: Motion.HScrollBar { id: bar }
                Keys.onReturnPressed: root.choose(currentIndex)
                Keys.onEnterPressed: root.choose(currentIndex)
                Keys.onSpacePressed: root.choose(currentIndex)
                Keys.onUpPressed: event => {
                    if (root.searchable && currentIndex <= 0) {
                        search.focusSearch()
                        return
                    }
                    if (count <= 0) return
                    if (currentIndex < 0) currentIndex = 0
                    else if (currentIndex > 0) decrementCurrentIndex()
                    positionViewAtIndex(currentIndex, ListView.Contain)
                }
                Keys.onDownPressed: event => {
                    if (count <= 0) return
                    if (currentIndex < 0) currentIndex = 0
                    else if (currentIndex < count - 1) incrementCurrentIndex()
                    positionViewAtIndex(currentIndex, ListView.Contain)
                }
                // Keep the pill below delegates and in their scrolling coordinate space.
                Motion.SelectionPill {
                    id: selectionPill
                    objectName: "settings-choice-selection"
                    parent: choices.contentItem
                    coordinateSpace: choices.contentItem
                    targetItem: choices.currentItem && choices.currentItem.buttonItem ? choices.currentItem.buttonItem : choices.currentItem
                    z: 0
                }
                delegate: Item {
                    id: rowWrap
                    required property var modelData
                    required property int index
                    readonly property string groupName: modelData.group ? String(modelData.group) : ""
                    readonly property string prevGroupName: index > 0 && root.visibleOptions[index - 1] && root.visibleOptions[index - 1].group
                        ? String(root.visibleOptions[index - 1].group) : ""
                    readonly property bool showHeader: groupName.length > 0 && groupName !== prevGroupName
                    readonly property bool showDivider: showHeader && index > 0
                    readonly property real headerHeight: !showHeader ? 0 : (showDivider ? root.nextGroupHeaderHeight : root.firstGroupHeaderHeight)
                    readonly property Item buttonItem: option
                    width: Math.max(0, choices.width - bar.reservedGutter)
                    height: headerHeight + root.optionRowHeight
                    z: 1
                    Rectangle {
                        visible: rowWrap.showDivider
                        x: Theme.spaceSm
                        y: Theme.spaceSm
                        width: Math.max(0, parent.width - Theme.spaceSm * 2)
                        height: 1
                        color: Theme.hoverMuted
                    }
                    Text {
                        visible: rowWrap.showHeader
                        anchors {
                            left: parent.left
                            leftMargin: Theme.spaceLg
                            right: parent.right
                            rightMargin: Theme.spaceLg
                            bottom: option.top
                            bottomMargin: Theme.spaceXs
                        }
                        text: rowWrap.groupName
                        color: Theme.fgMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Math.max(10, Theme.fontSize - 2)
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    SettingsActionButton {
                        id: option
                        readonly property string optionIcon: rowWrap.modelData.icon ? String(rowWrap.modelData.icon) : ""
                        readonly property string optionSubtitle: rowWrap.modelData.subtitle ? String(rowWrap.modelData.subtitle) : ""
                        y: rowWrap.headerHeight
                        width: parent.width
                        height: root.optionRowHeight
                        radius: height / 2
                        text: ""
                        selected: choices.currentIndex === rowWrap.index
                        idleColor: "transparent"
                        selectedColor: "transparent"
                        focusColor: "transparent"
                        foregroundColor: Theme.fgDim
                        selectedForegroundColor: Theme.onAccentColor
                        focusForegroundColor: hoverForegroundColor
                        selectedOverridesHover: true
                        hoverScaleOnly: root.hoverScaleOnly
                        hoverScaleDelta: 0
                        hoverXScaleDelta: 0
                        Accessible.name: optionSubtitle ? rowWrap.modelData.label + ", " + optionSubtitle : rowWrap.modelData.label
                        Accessible.role: Accessible.ListItem
                        Accessible.selected: selected
                        onHoveredChanged: if (hovered && menu.pointerMoved && !root.hoverScaleOnly) choices.currentIndex = rowWrap.index
                        onClicked: root.choose(rowWrap.index)
                        SettingsChoiceOptionContent {
                            anchors { fill: parent; leftMargin: Theme.spaceLg; rightMargin: Theme.spaceLg }
                            iconText: option.optionIcon
                            titleText: rowWrap.modelData.label
                            subtitleText: option.optionSubtitle
                            titleColor: option.foreground
                            subtitleColor: option.selected ? Theme.onAccentMuted : Theme.fgMuted
                            richLayout: root.hasSubtitleOptions
                            titleObjectName: "settings-choice-option-label"
                            titleColumnWidth: root.optionTitleWidth
                            titleWeight: root.hasSubtitleOptions ? (option.selected ? Font.DemiBold : Font.Medium) : Font.Normal
                        }
                    }
                }
            }
            // Keep HoverHandler outside ListView so Flickable does not reparent it to contentItem.
            Item {
                id: choicesHover
                anchors.fill: choices
                HoverHandler {
                    id: listHover
                    onPointChanged: {
                        if (!menu.visible || !hovered) return
                        const x = point.position.x
                        const y = point.position.y
                        if (isNaN(menu.lastPointerX) || isNaN(menu.lastPointerY)) {
                            menu.lastPointerX = x
                            menu.lastPointerY = y
                            return
                        }
                        const dx = x - menu.lastPointerX
                        const dy = y - menu.lastPointerY
                        if (dx * dx + dy * dy <= 1) return
                        menu.lastPointerX = x
                        menu.lastPointerY = y
                        menu.pointerMoved = true
                        root.selectPointerOption()
                    }
                    onHoveredChanged: {
                        menu.lastPointerX = hovered ? point.position.x : NaN
                        menu.lastPointerY = hovered ? point.position.y : NaN
                        if (hovered && menu.pointerMoved) root.selectPointerOption()
                    }
                }
            }
        }
    }
    function selectPointerOption() {
        if (!menu.visible || !listHover.hovered || !choices.enabled || root.hoverScaleOnly) return
        const px = listHover.point.position.x
        const py = listHover.point.position.y
        if (px < 0 || px >= choicesHover.width || py < 0 || py >= choicesHover.height) return
        const contentPt = choicesHover.mapToItem(choices.contentItem, px, py)
        const item = choices.itemAt(contentPt.x, contentPt.y)
        const button = item && item.buttonItem ? item.buttonItem : null
        if (!button) return
        const local = choicesHover.mapToItem(button, px, py)
        if (!button.contains(local)) return
        const idx = choices.indexAt(contentPt.x, contentPt.y)
        if (idx >= 0) choices.currentIndex = idx
    }

    function syncChoices(preserveHighlight) {
        menu.syncingChoices = true
        var target = preserveHighlight ? menu.highlightedValue : root.value
        var index = visibleOptions.findIndex(option => option.value === target)
        if (index < 0) index = visibleOptions.findIndex(option => option.value === root.value)
        choices.currentIndex = index >= 0 ? index : visibleOptions.length ? 0 : -1
        menu.highlightedOptions = visibleOptions
        menu.highlightedValue = choices.currentIndex >= 0 ? visibleOptions[choices.currentIndex].value : undefined
        if (!preserveHighlight && choices.currentIndex >= 0) choices.positionViewAtIndex(choices.currentIndex, ListView.Contain)
        selectionPill.syncTarget(true)
        menu.syncingChoices = false
    }
    // Commit a listed value once, then return focus to the selector.
    function choose(index) {
        if (loading || statusMessage.length || index < 0 || index >= visibleOptions.length) return
        choices.currentIndex = index
        chosen(visibleOptions[index].value)
        menu.close()
    }
}
