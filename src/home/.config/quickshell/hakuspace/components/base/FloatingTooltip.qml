import QtQuick
import QtQuick.Controls
import "../../services"

// Shared in-layer floating tooltip primitive backed by Theme.floatingTooltip* tokens.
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

    parent: target
    popupType: Popup.Item
    x: {
        if (!target) return 0
        var centered = (target.width - width) / 2
        if (!boundsItem) return centered
        var pt = boundsItem.mapFromItem(target, 0, 0)
        var clampedX = Math.max(0, Math.min(boundsItem.width - width, pt.x + centered))
        return Math.round(clampedX - pt.x)
    }
    y: {
        if (!target) return 0
        var below = target.height + Theme.floatingTooltipOffset
        if (!boundsItem) return below
        var pt = boundsItem.mapFromItem(target, 0, 0)
        var aboveY = Math.round(-height - Theme.floatingTooltipOffset)
        if (pt.y + aboveY >= 0) return aboveY
        return Math.round(below)
    }
    width: Math.min(Theme.floatingTooltipMaxWidth, Math.max(Theme.floatingTooltipMinWidth, label.implicitWidth + Theme.floatingTooltipPaddingX * 2))
    height: label.implicitHeight + Theme.floatingTooltipPaddingY * 2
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

    function resetImmediate() {
        showDelay.stop()
        close()
    }

    onActiveChanged: {
        if (active && text.length) { if (immediate) open(); else showDelay.restart() }
        else { showDelay.stop(); close() }
    }
    onTextChanged: {
        if (active && text.length && !visible) { if (immediate) open(); else showDelay.restart() }
        else if (!text.length) { showDelay.stop(); close() }
    }

    Timer {
        id: showDelay
        interval: root.delayMs
        onTriggered: { if (root.active && root.target && root.target.visible) root.open() }
    }
    contentItem: Text {
        id: label
        text: root.text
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
