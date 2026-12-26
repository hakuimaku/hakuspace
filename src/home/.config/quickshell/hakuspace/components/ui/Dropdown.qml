import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import QtQuick.Window
import "../../services"
import "../motion" as Motion
import "." as UI

Motion.MorphButton {
    id: root

    required property var options
    property var value: undefined
    property string placeholder: "Choose…"
    property bool searchable: false
    property string searchPlaceholder: "Search…"
    property bool opensAbove: false
    property bool compact: false
    property bool compactTrigger: false
    property bool centerTitle: false
    property real optionTitleWidth: 0
    property bool popupFadeOnly: false
    property bool pill: false
    property string hoverScale: "normal"
    property bool bordered: false
    property int borderWidth: Theme.controlBorderWidth
    property color borderColor: Theme.borderSubtle
    property color focusBorderColor: Theme.borderFocus
    property bool showTriggerSubtitle: true
    property real popupWidth: width
    property Item popupParent: null
    property string popupObjectName: ""
    property string searchObjectName: ""
    property string listObjectName: ""
    property string selectionObjectName: ""
    property string optionLabelObjectName: ""
    property alias triggerIconColor: triggerIcon.color
    property alias triggerIconPixelSize: triggerIcon.font.pixelSize
    property alias triggerTitlePixelSize: triggerLabel.font.pixelSize
    property alias triggerArrowColor: arrow.color
    property alias triggerArrowText: arrow.text
    property alias triggerArrowFontFamily: arrow.font.family
    property alias triggerArrowPixelSize: arrow.font.pixelSize
    property alias triggerArrowRotation: arrow.rotation
    property alias popupBackgroundColor: menuBackground.color
    property alias popupBorderWidth: menuBackground.border.width

    function findAncestorPopupHost() {
        for (let p = root.parent; p; p = p.parent) {
            if (p.popupHost) return p.popupHost
        }
        return null
    }
    readonly property Item resolvedPopupHost: popupParent
        || (root.Window.window ? findAncestorPopupHost() : null)
        || root.Controls.Overlay.overlay
        || (root.Window.window ? root.Window.window.contentItem : null) || root
    property bool positioningMenu: false
    property bool keyboardOpened: false
    property bool menuWasOpenOnPress: false
    property double lastMenuHideMs: 0
    property Item shortcutTarget: null
    property bool loading: false
    property string statusMessage: ""
    readonly property bool popupOpen: menu.visible
    readonly property string previewValue: menu.opened && choices.currentIndex >= 0 && choices.currentIndex < visibleOptions.length
        ? String(visibleOptions[choices.currentIndex].value)
        : String(value !== undefined && value !== null ? value : "")

    signal chosen(var value)
    signal refreshRequested()

    readonly property var normalizedOptions: {
        var list = root.options || []
        var out = []
        for (var i = 0; i < list.length; ++i) {
            var item = list[i]
            if (item !== null && typeof item === "object") {
                out.push({
                    value: item.value !== undefined ? item.value : item.label,
                    label: item.label !== undefined ? String(item.label) : String(item.value),
                    subtitle: item.subtitle ? String(item.subtitle) : "",
                    icon: item.icon ? String(item.icon) : "",
                    group: item.group ? String(item.group) : ""
                })
            } else {
                var text = item !== undefined && item !== null ? String(item) : ""
                out.push({
                    value: item,
                    label: text,
                    subtitle: "",
                    icon: "",
                    group: ""
                })
            }
        }
        return out
    }

    readonly property var visibleOptions: searchable
        ? normalizedOptions.filter(option => {
            var q = searchField.text.trim().toLowerCase()
            if (!q.length) return true
            return option.label.toLowerCase().includes(q)
                || (option.subtitle && option.subtitle.toLowerCase().includes(q))
        })
        : normalizedOptions

    readonly property int selectedIndex: normalizedOptions.findIndex(option => option.value === root.value)
    readonly property var selectedOption: selectedIndex >= 0 ? normalizedOptions[selectedIndex] : null
    readonly property string currentLabel: selectedOption ? selectedOption.label
        : (searchable && value !== undefined && value !== null && String(value).length > 0 ? String(value) : placeholder)
    readonly property string currentSubtitle: selectedOption ? selectedOption.subtitle : ""
    readonly property string currentIcon: selectedOption ? selectedOption.icon : ""
    readonly property bool hasSubtitleOptions: normalizedOptions.some(option => option.subtitle.length > 0)

    readonly property real optionRowHeight: compact ? Theme.controlHeight : Theme.comfortableControlHeight
    readonly property real groupLabelHeight: Math.max(16, Theme.fontSm + 3)
    readonly property real firstGroupHeaderHeight: groupLabelHeight + Theme.spaceXs
    readonly property real nextGroupHeaderHeight: Theme.spaceSm + 1 + Theme.spaceSm + groupLabelHeight + Theme.spaceXs
    readonly property real groupHeadersHeight: {
        var h = 0
        var prev = ""
        for (var i = 0; i < visibleOptions.length; ++i) {
            var g = visibleOptions[i].group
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

    customContent: true
    text: ""
    implicitHeight: compact ? Theme.controlHeight : Theme.comfortableControlHeight
    height: implicitHeight
    radius: pill ? height / 2 : Theme.radiusMd
    idleColor: Theme.surfaceControl
    hoverColor: idleColor
    focusColor: idleColor
    foregroundColor: Theme.fg
    focusForegroundColor: Theme.fg
    hoverScaleDelta: Theme.hoverScaleDelta(hoverScale)
    pressScaleDelta: Theme.controlPressScaleDelta
    hoverXScaleDelta: 0
    border.width: (bordered || activeFocus || menu.visible) ? borderWidth : 0
    border.color: (activeFocus || menu.visible) ? focusBorderColor : borderColor

    activeFocusOnTab: enabled
    focused: activeFocus
    Accessible.role: Accessible.ComboBox
    Accessible.name: currentSubtitle ? currentLabel + ", " + currentSubtitle : currentLabel
    Keys.forwardTo: shortcutTarget ? [shortcutTarget] : []

    onVisibleOptionsChanged: if (menu.visible) { menu.syncingChoices = true; syncMenuPosition(); syncChoices(true); menu.syncingChoices = false }
    onResolvedPopupHostChanged: if (menu.visible) syncMenuPosition()
    onPopupWidthChanged: if (menu.visible) syncMenuPosition()
    onOpensAboveChanged: if (menu.visible) syncMenuPosition()
    onWidthChanged: if (menu.visible) syncMenuPosition()
    onHeightChanged: if (menu.visible) syncMenuPosition()
    onXChanged: if (menu.visible) syncMenuPosition()
    onYChanged: if (menu.visible) syncMenuPosition()
    onPressedChanged: if (pressed) {
        keyboardOpened = false
        menuWasOpenOnPress = menu.visible || Date.now() - lastMenuHideMs < 80
    }
    onClicked: {
        if (menu.visible || menuWasOpenOnPress) menu.close()
        else { syncMenuPosition(); menu.open() }
        menuWasOpenOnPress = false
    }
    Keys.onReturnPressed: if (enabled) { root.keyboardOpened = true; root.clicked() }
    Keys.onEnterPressed: if (enabled) { root.keyboardOpened = true; root.clicked() }
    Keys.onSpacePressed: if (enabled) { root.keyboardOpened = true; root.clicked() }

    RowLayout {
        id: triggerContent
        z: 1
        anchors {
            left: parent.left
            leftMargin: root.compactTrigger ? Theme.spaceSm : (root.compact ? Theme.spaceMd : Theme.spaceLg)
            right: arrow.left
            rightMargin: root.compactTrigger ? Theme.spaceXs : (root.compact ? Theme.spaceXs : Theme.spaceSm)
            verticalCenter: parent.verticalCenter
        }
        spacing: root.compactTrigger ? Theme.spaceXs : (root.compact ? Theme.spaceXs : Theme.spaceSm)

        Text {
            id: triggerIcon
            visible: root.currentIcon.length > 0
            Layout.preferredWidth: visible ? Math.max(18, Math.round(Theme.fontSize * 1.3), implicitWidth) : 0
            Layout.alignment: Qt.AlignVCenter
            horizontalAlignment: Text.AlignHCenter
            text: root.currentIcon
            color: root.foreground
            font.family: Theme.iconFontFamily
            font.pixelSize: Theme.iconMd
        }

        Text {
            id: triggerLabel
            readonly property real fixedTitleWidth: Math.min(root.optionTitleWidth, triggerContent.width * 0.45)
            Layout.alignment: Qt.AlignVCenter
            Layout.fillWidth: !triggerSubtitle.visible
            Layout.minimumWidth: triggerSubtitle.visible ? fixedTitleWidth : 0
            Layout.maximumWidth: triggerSubtitle.visible
                ? (fixedTitleWidth || Math.max(0, triggerContent.width * 0.65))
                : triggerContent.width
            horizontalAlignment: root.centerTitle && !triggerSubtitle.visible ? Text.AlignHCenter : Text.AlignLeft
            text: root.currentLabel
            color: root.selectedOption ? root.foreground : Theme.fgMuted
            font.family: Theme.fontFamily
            font.pixelSize: (root.showTriggerSubtitle && root.hasSubtitleOptions) ? Theme.fontMd : Theme.fontSm
            font.weight: root.hasSubtitleOptions ? Font.Medium : Font.Normal
            elide: Text.ElideRight
        }

        Text {
            id: triggerSubtitle
            visible: root.showTriggerSubtitle && root.currentSubtitle.length > 0
            Layout.alignment: Qt.AlignVCenter
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: root.currentSubtitle
            color: Theme.fgMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontXs
            elide: Text.ElideMiddle
        }
    }

    Text {
        id: arrow
        z: 1
        anchors {
            right: parent.right
            rightMargin: root.compactTrigger ? Theme.spaceSm : (root.compact ? Theme.spaceSm : Theme.spaceLg)
            verticalCenter: parent.verticalCenter
        }
        text: Theme.dropdownArrowIcon
        color: menu.visible ? Theme.accent : Theme.fgDim
        font.family: Theme.dropdownArrowFontFamily
        font.pixelSize: Theme.dropdownArrowPixelSize
        // Theme.dropdownArrowIcon ("▾") points down at 0°; flip 180° to point up.
        rotation: root.effectiveOpensAbove
            ? (menu.visible ? 0 : 180)
            : (menu.visible ? 180 : 0)

        Behavior on rotation {
            NumberAnimation {
                duration: HAnimation.fast
                easing.type: Easing.BezierSpline
                easing.bezierCurve: HAnimation.moduleCurve
            }
        }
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
            + (root.searchable ? searchField.height + Theme.spaceSm : 0) + menu.padding * 2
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
        choices.currentIndex = index >= 0 ? index : (visibleOptions.length ? 0 : -1)
        menu.highlightedOptions = visibleOptions
        menu.highlightedValue = choices.currentIndex >= 0 ? visibleOptions[choices.currentIndex].value : undefined
        if (!preserveHighlight && choices.currentIndex >= 0) choices.positionViewAtIndex(choices.currentIndex, ListView.Contain)
        selectionPill.syncTarget(true)
        menu.syncingChoices = false
    }

    function choose(index) {
        if (loading || statusMessage.length || index < 0 || index >= visibleOptions.length) return
        choices.currentIndex = index
        chosen(visibleOptions[index].value)
        menu.close()
    }

    Controls.Popup {
        id: menu
        objectName: root.popupObjectName
        parent: root.resolvedPopupHost
        popupType: Controls.Popup.Item
        height: Math.min(
            root.availablePopupHeight,
            Math.max(root.optionRowHeight, root.visibleOptions.length * (root.optionRowHeight + choices.spacing) - choices.spacing + root.groupHeadersHeight)
                + (root.searchable ? searchField.height + Theme.spaceSm : 0)
                + padding * 2
        )
        padding: Theme.spaceSm
        margins: -1
        onHeightChanged: if (visible) root.syncMenuPosition()
        focus: true
        closePolicy: Controls.Popup.CloseOnEscape | Controls.Popup.CloseOnPressOutside
        transformOrigin: root.effectiveOpensAbove ? Item.BottomLeft : Item.TopLeft

        property bool pointerMoved: false
        property bool syncingChoices: false
        property real lastPointerX: NaN
        property real lastPointerY: NaN
        property var highlightedValue: undefined
        property var highlightedOptions: null

        enter: Transition {
            ParallelAnimation {
                NumberAnimation { property: "opacity"; from: 0; to: 1; duration: HAnimation.fast; easing.type: Easing.OutCubic }
                NumberAnimation { property: "scale"; from: root.popupFadeOnly ? 1 : 0.98; to: 1; duration: root.popupFadeOnly ? 0 : HAnimation.fast; easing.type: Easing.OutCubic }
            }
        }

        exit: Transition {
            ParallelAnimation {
                NumberAnimation { property: "opacity"; to: 0; duration: root.popupFadeOnly ? HAnimation.fast : HAnimation.buttonPressDuration; easing.type: Easing.OutCubic }
                NumberAnimation { property: "scale"; to: root.popupFadeOnly ? 1 : 0.98; duration: root.popupFadeOnly ? 0 : HAnimation.buttonPressDuration; easing.type: Easing.OutCubic }
            }
        }

        onAboutToShow: {
            pointerMoved = false
            lastPointerX = NaN
            lastPointerY = NaN
            searchField.text = ""
            root.syncMenuPosition()
            root.refreshRequested()
            root.syncChoices()
            root.syncMenuPosition()
        }

        onOpened: {
            Qt.callLater(() => {
                if (!root || !menu.visible) return
                menu.syncingChoices = true
                if (!menu.pointerMoved && choices.currentIndex >= 0) choices.positionViewAtIndex(choices.currentIndex, ListView.Contain)
                selectionPill.syncTarget(true)
                menu.syncingChoices = false
            })
            if (root.searchable) {
                searchField.focusSearch()
            } else {
                choices.forceActiveFocus()
            }
        }

        onAboutToHide: root.lastMenuHideMs = Date.now()
        onClosed: {
            pointerMoved = false
            lastPointerX = NaN
            lastPointerY = NaN
            root.autoOpenAbove = false
            if (root.visible && root.keyboardOpened) root.forceActiveFocus()
            else root.focus = false
        }

        background: Rectangle {
            id: menuBackground
            color: Theme.surfaceElevated
            radius: Theme.radiusLg
            border.width: root.borderWidth
            border.color: root.borderColor
        }

        contentItem: Item {
            UI.SearchField {
                id: searchField
                objectName: root.searchObjectName
                visible: root.searchable
                width: parent.width
                compact: true
                placeholderText: root.searchPlaceholder
                accessibleName: "Search options"
                onAccepted: root.choose(choices.currentIndex)
                onNextRequested: {
                    if (choices.count > 0) {
                        choices.currentIndex = Math.max(0, choices.currentIndex)
                        choices.forceActiveFocus()
                    }
                }
            }

            Text {
                anchors.centerIn: choices
                width: choices.width
                visible: root.loading || root.statusMessage.length > 0 || !root.visibleOptions.length
                text: root.loading ? "Loading…" : (root.statusMessage || "No matching options")
                color: Theme.fgMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSm
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
            }

            ListView {
                id: choices
                objectName: root.listObjectName
                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    bottom: parent.bottom
                    topMargin: searchField.visible ? searchField.height + Theme.spaceSm : 0
                }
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
                Controls.ScrollBar.vertical: Motion.HScrollBar { id: bar }

                Keys.onReturnPressed: root.choose(currentIndex)
                Keys.onEnterPressed: root.choose(currentIndex)
                Keys.onSpacePressed: root.choose(currentIndex)
                Keys.onUpPressed: {
                    if (root.searchable && currentIndex <= 0) {
                        searchField.focusSearch()
                        return
                    }
                    if (count <= 0) return
                    if (currentIndex < 0) currentIndex = 0
                    else if (currentIndex > 0) decrementCurrentIndex()
                    positionViewAtIndex(currentIndex, ListView.Contain)
                }
                Keys.onDownPressed: {
                    if (count <= 0) return
                    if (currentIndex < 0) currentIndex = 0
                    else if (currentIndex < count - 1) incrementCurrentIndex()
                    positionViewAtIndex(currentIndex, ListView.Contain)
                }

                Motion.SelectionPill {
                    id: selectionPill
                    objectName: root.selectionObjectName
                    parent: choices.contentItem
                    coordinateSpace: choices.contentItem
                    targetItem: choices.currentItem && choices.currentItem.buttonItem
                        ? choices.currentItem.buttonItem
                        : choices.currentItem
                    duration: HAnimation.spatial
                    trailFactor: HAnimation.trailFactor
                    z: 0
                }

                delegate: Item {
                    id: rowWrap
                    required property var modelData
                    required property int index
                    readonly property string groupName: modelData.group
                    readonly property string prevGroupName: (index > 0 && root.visibleOptions[index - 1])
                        ? root.visibleOptions[index - 1].group
                        : ""
                    readonly property bool showHeader: groupName.length > 0 && groupName !== prevGroupName
                    readonly property bool showDivider: showHeader && index > 0
                    readonly property real headerHeight: !showHeader ? 0
                        : (showDivider ? root.nextGroupHeaderHeight : root.firstGroupHeaderHeight)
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
                        color: Theme.borderSubtle
                    }

                    Text {
                        visible: rowWrap.showHeader
                        anchors {
                            left: parent.left
                            leftMargin: Theme.spaceMd
                            right: parent.right
                            rightMargin: Theme.spaceMd
                            bottom: option.top
                            bottomMargin: Theme.spaceXs
                        }
                        text: rowWrap.groupName
                        color: Theme.fgMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontXs
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    Motion.MorphButton {
                        id: option
                        y: rowWrap.headerHeight
                        width: parent.width
                        height: root.optionRowHeight
                        radius: root.pill ? height / 2 : Theme.radiusSm
                        customContent: true
                        text: ""
                        selected: choices.currentIndex === rowWrap.index
                        selectedOverridesHover: true
                        idleColor: "transparent"
                        selectedColor: "transparent"
                        focusColor: "transparent"
                        foregroundColor: Theme.fgDim
                        selectedForegroundColor: Theme.onAccentColor
                        focusForegroundColor: hoverForegroundColor
                        hoverScaleOnly: root.hoverScaleOnly
                        hoverScaleDelta: 0
                        hoverXScaleDelta: 0
                        pressScaleDelta: 0
                        Accessible.role: Accessible.ListItem
                        Accessible.name: rowWrap.modelData.subtitle
                            ? rowWrap.modelData.label + ", " + rowWrap.modelData.subtitle
                            : rowWrap.modelData.label
                        Accessible.selected: selected
                        onHoveredChanged: if (hovered && menu.pointerMoved && !root.hoverScaleOnly) choices.currentIndex = rowWrap.index
                        onClicked: root.choose(rowWrap.index)

                        RowLayout {
                            id: optionContent
                            readonly property real horizontalMargin: (root.compact || root.compactTrigger || menu.width < 140)
                                ? Theme.spaceSm : Theme.spaceLg
                            readonly property real fixedTitleWidth: Math.min(root.optionTitleWidth, width * 0.45)
                            anchors {
                                fill: parent
                                leftMargin: horizontalMargin
                                rightMargin: horizontalMargin
                            }
                            spacing: Theme.spaceSm

                            Text {
                                visible: rowWrap.modelData.icon.length > 0
                                Layout.preferredWidth: visible ? Math.max(18, Math.round(Theme.fontSize * 1.3), implicitWidth) : 0
                                Layout.alignment: Qt.AlignVCenter
                                horizontalAlignment: Text.AlignHCenter
                                text: rowWrap.modelData.icon
                                color: option.foreground
                                font.family: Theme.iconFontFamily
                                font.pixelSize: Theme.iconMd
                            }

                            Text {
                                objectName: root.optionLabelObjectName
                                Layout.alignment: Qt.AlignVCenter
                                Layout.fillWidth: !optionSubtitle.visible
                                Layout.minimumWidth: optionSubtitle.visible ? optionContent.fixedTitleWidth : 0
                                Layout.maximumWidth: optionSubtitle.visible
                                    ? (optionContent.fixedTitleWidth || Math.max(0, parent.width * 0.65))
                                    : parent.width
                                horizontalAlignment: root.centerTitle && !optionSubtitle.visible ? Text.AlignHCenter : Text.AlignLeft
                                text: rowWrap.modelData.label
                                color: option.foreground
                                font.family: Theme.fontFamily
                                font.pixelSize: root.hasSubtitleOptions ? Theme.fontMd : Theme.fontSm
                                font.weight: root.hasSubtitleOptions ? (option.selected ? Font.DemiBold : Font.Medium) : Font.Normal
                                elide: root.hasSubtitleOptions ? Text.ElideRight : Text.ElideMiddle
                            }

                            Text {
                                id: optionSubtitle
                                visible: rowWrap.modelData.subtitle.length > 0
                                Layout.alignment: Qt.AlignVCenter
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: rowWrap.modelData.subtitle
                                color: option.selected ? Theme.onAccentMuted : Theme.fgMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontXs
                                elide: Text.ElideMiddle
                            }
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
}
