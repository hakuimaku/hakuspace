import QtQuick
import QtQuick.Controls
import "../../services"

ToolTip {
    id: root
    property Item target: null
    property Item boundsItem: null
    property bool active: false
    property bool immediate: false
    property int delayMs: Theme.tooltipShowDelayMs
    // Allow callers with their own hover timer to retain opacity transitions.
    property int fadeDuration: immediate ? 0 : HAnimation.fast
    property int enterDuration: fadeDuration
    property int exitDuration: fadeDuration

    property string placement: "auto"
    property real offset: Theme.floatingTooltipOffset
    property int horizontalAlignment: Qt.AlignHCenter
    property Item positionedHost: null
    property string positionedText: ""
    property real measuredWidth: 0
    property real measuredHeight: 0
    property bool positioning: false
    property bool componentReady: false

    parent: positionedHost
    popupType: Popup.Item
    margins: -1
    width: measuredWidth > 0 ? measuredWidth : Math.min(Theme.floatingTooltipMaxWidth, Math.max(Theme.floatingTooltipMinWidth, label.implicitWidth + Theme.floatingTooltipPaddingX * 2))
    height: measuredHeight > 0 ? measuredHeight : (label.implicitHeight + Theme.floatingTooltipPaddingY * 2)
    leftPadding: Theme.floatingTooltipPaddingX
    rightPadding: Theme.floatingTooltipPaddingX
    topPadding: Theme.floatingTooltipPaddingY
    bottomPadding: Theme.floatingTooltipPaddingY
    closePolicy: Popup.NoAutoClose
    enter: Transition {
        NumberAnimation { property: "opacity"; from: 0; to: 1; duration: root.enterDuration; easing.bezierCurve: HAnimation.tooltipCurve }
    }
    exit: Transition {
        NumberAnimation { property: "opacity"; from: 1; to: 0; duration: root.exitDuration; easing.bezierCurve: HAnimation.tooltipCurve }
    }

    function syncPosition() {
        if (!componentReady || !active || !target || !target.visible || !text.length || positioning) return
        positioning = true
        positionedHost = target.Overlay.overlay || boundsItem || target
        positionedText = text
        var maxTextWidth = Math.max(0, Theme.floatingTooltipMaxWidth - leftPadding - rightPadding)
        label.width = maxTextWidth
        label.forceLayout()
        var tipWidth = Math.min(Theme.floatingTooltipMaxWidth, Math.max(Theme.floatingTooltipMinWidth, Math.ceil(label.contentWidth) + leftPadding + rightPadding))
        label.width = Math.max(0, tipWidth - leftPadding - rightPadding)
        label.forceLayout()
        var tipHeight = Math.ceil(label.contentHeight) + topPadding + bottomPadding
        measuredWidth = tipWidth
        measuredHeight = tipHeight
        var center = target.mapToItem(positionedHost, target.width / 2, target.height / 2)
        var bounds = boundsItem
            ? boundsItem.mapToItem(positionedHost, 0, 0, boundsItem.width, boundsItem.height)
            : Qt.rect(0, 0, positionedHost.width, positionedHost.height)
        var edge = Theme.spaceXs
        var minX = Math.ceil(bounds.x + edge)
        var minY = Math.ceil(bounds.y + edge)
        var maxX = Math.floor(bounds.x + bounds.width - edge)
        var maxY = Math.floor(bounds.y + bounds.height - edge)
        var left = center.x - target.width / 2 - tipWidth - offset
        var right = center.x + target.width / 2 + offset
        var top = center.y - target.height / 2 - tipHeight - offset
        var bottom = center.y + target.height / 2 + offset
        var px = center.x - tipWidth / 2
        var py = bottom
        if (placement === "right" || placement === "left") {
            px = placement === "right" ? (right + tipWidth > maxX ? left : right)
                : (left < minX ? right : left)
            py = center.y - tipHeight / 2
        } else {
            if (horizontalAlignment === Qt.AlignRight) px = center.x + target.width / 2 - tipWidth
            else if (horizontalAlignment === Qt.AlignLeft) px = center.x - target.width / 2
            py = placement === "top" ? (top < minY ? bottom : top)
                : (bottom + tipHeight > maxY ? top : bottom)
        }
        x = Math.round(Math.max(minX, Math.min(px, Math.max(minX, maxX - tipWidth))))
        y = Math.round(Math.max(minY, Math.min(py, Math.max(minY, maxY - tipHeight))))
        positioning = false
    }

    function showPositioned() {
        if (!active || !target || !target.visible || !text.length) return
        syncPosition()
        open()
    }

    function updateTooltip() {
        if (!componentReady) return
        if (!active || !target || !target.visible || !text.length) {
            showDelay.stop()
            close()
            return
        }
        syncPosition()
        if (visible || immediate) showPositioned()
        else if (!showDelay.running) showDelay.restart()
    }

    function resetImmediate() {
        showDelay.stop()
        close()
    }

    Component.onCompleted: {
        componentReady = true
        updateTooltip()
    }
    onActiveChanged: updateTooltip()
    onTextChanged: updateTooltip()
    onTargetChanged: updateTooltip()
    onBoundsItemChanged: syncPosition()
    onWidthChanged: syncPosition()
    onHeightChanged: syncPosition()
    onPlacementChanged: syncPosition()
    onOffsetChanged: syncPosition()
    onHorizontalAlignmentChanged: syncPosition()
    onAboutToShow: syncPosition()

    Connections {
        target: root.target
        function onXChanged() { root.syncPosition() }
        function onYChanged() { root.syncPosition() }
        function onWidthChanged() { root.syncPosition() }
        function onHeightChanged() { root.syncPosition() }
        function onVisibleChanged() { root.updateTooltip() }
        function onWindowChanged() { root.updateTooltip() }
    }
    Connections {
        target: root.boundsItem
        function onXChanged() { root.syncPosition() }
        function onYChanged() { root.syncPosition() }
        function onWidthChanged() { root.syncPosition() }
        function onHeightChanged() { root.syncPosition() }
    }
    Connections {
        target: root.positionedHost
        function onWidthChanged() { root.syncPosition() }
        function onHeightChanged() { root.syncPosition() }
    }
    Timer {
        id: showDelay
        interval: root.delayMs
        onTriggered: root.showPositioned()
    }
    contentItem: Text {
        id: label
        text: root.positionedText
        color: Theme.floatingTooltipText
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSize
        wrapMode: Text.Wrap
        lineHeight: 1.15
    }
    background: Rectangle {
        radius: Theme.floatingTooltipRadius
        color: Theme.floatingTooltipBg
        border.color: Theme.floatingTooltipBorderColor
        border.width: Theme.floatingTooltipBorderWidth
    }
}
