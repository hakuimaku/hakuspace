pragma Singleton
import QtQuick
import Quickshell
import "."

QtObject {
    id: root
    property bool hoverPeekEnabled: Quickshell.env("HAKUSPACE_APPBAR_HOVER_PEEK") !== "0"
    property bool open: false
    property string appKey: ""
    property string screenName: ""
    property var anchorRect: null
    property int previewGeneration: 0
    property int selectedIndex: -1

    property var hoveredWindow: null
    property var armedWindow: null
    property var peekedWindow: null
    property var originWindow: null
    property bool originAlive: false
    property bool peekedClosed: false
    property bool inSession: false
    property bool committed: false

    property string pendingAppKey: ""
    property string pendingScreenName: ""
    property var pendingAnchorRect: null
    property string hoveredIconKey: ""
    property bool pointerOnIcon: false
    property bool pointerOnOverlay: false
    property int _lastWindowCount: 0

    readonly property var currentApp: {
        if (!open || !appKey) return null
        return DockApps.renderedApps.find(function(app) { return app.key === root.appKey }) || null
    }
    readonly property var currentWindows: currentApp && currentApp.windows ? currentApp.windows : []

    function windowId(win) {
        return win ? DockApps.identity(win) : null
    }

    function sameWindow(a, b) {
        return !!a && !!b && windowId(a) === windowId(b)
    }

    function ownsOrPending(targetScreen) {
        return !!targetScreen && (screenName === targetScreen || pendingScreenName === targetScreen)
    }

    function updateAnchorRect(rect) {
        if (!rect) return
        if (open) anchorRect = rect
        if (pendingAppKey) pendingAnchorRect = rect
    }

    function requestOpen(app, targetScreenName, rect) {
        if (!app || app.type !== "app" || !app.runningCount || !targetScreenName) {
            scheduleClose(targetScreenName)
            return
        }
        if (UiState.activePanel !== "" || LockState.locked || WindowNavigator.active) {
            dismiss(false)
            return
        }
        hoveredIconKey = app.key
        pointerOnIcon = true
        cancelClose()
        if (open) {
            openTimer.stop()
            _activateSlot(app, targetScreenName, rect)
            return
        }
        pendingAppKey = app.key
        pendingScreenName = targetScreenName
        pendingAnchorRect = rect
        openTimer.restart()
    }

    function _activateSlot(app, targetScreenName, rect) {
        if (!app || !app.runningCount) {
            dismiss(false)
            return
        }
        if (!inSession) {
            originWindow = DockApps.activeWindow()
            originAlive = !!originWindow
            peekedWindow = null
            peekedClosed = false
            armedWindow = null
            hoveredWindow = null
            committed = false
            inSession = true
        }
        var switchedApp = (appKey !== app.key || screenName !== targetScreenName)
        appKey = app.key
        screenName = targetScreenName
        anchorRect = rect
        _lastWindowCount = app.windows.length
        if (switchedApp || !open) {
            selectedIndex = -1
            previewGeneration++
        }
        open = true
    }

    function cancelClose() {
        closeTimer.stop()
    }

    function scheduleClose(targetScreen, leavingAppKey) {
        if (targetScreen !== undefined && targetScreen !== "" && !ownsOrPending(targetScreen)) return
        if (leavingAppKey !== undefined && leavingAppKey !== "" && hoveredIconKey !== "" && hoveredIconKey !== leavingAppKey)
            return
        hoveredIconKey = ""
        pointerOnIcon = false
        openTimer.stop()
        pendingAppKey = ""
        pendingScreenName = ""
        pendingAnchorRect = null
        if (open && !pointerOnOverlay) closeTimer.restart()
    }

    function setOverlayHovered(hovered) {
        pointerOnOverlay = !!hovered
        if (pointerOnOverlay) cancelClose()
        else if (open && !pointerOnIcon) closeTimer.restart()
    }

    function hoverCard(win) {
        cancelClose()
        hoveredWindow = win
        if (!win) {
            cancelArm()
            return
        }
        var idx = currentWindows.findIndex(function(item) { return sameWindow(item, win) })
        if (idx >= 0) selectedIndex = idx
        armPeek(win)
    }

    function leaveCard(win) {
        if (hoveredWindow && sameWindow(hoveredWindow, win)) {
            hoveredWindow = null
            cancelArm()
        }
    }

    function armPeek(win) {
        peekDwellTimer.stop()
        if (!hoverPeekEnabled || !win || win.minimized || (originWindow && originWindow.fullscreen)) {
            armedWindow = null
            return
        }
        if (originWindow && sameWindow(win, originWindow)) {
            if (peekedWindow) {
                armedWindow = win
                peekDwellTimer.restart()
            } else {
                armedWindow = null
            }
            return
        }
        armedWindow = win
        peekDwellTimer.restart()
    }

    function cancelArm() {
        peekDwellTimer.stop()
        armedWindow = null
    }

    function firePeek() {
        if (!open || !hoverPeekEnabled || !armedWindow) return
        var target = armedWindow
        armedWindow = null
        if (target.minimized) return
        if (originWindow && sameWindow(target, originWindow)) {
            peekedWindow = null
            peekedClosed = false
            DockApps.activateWindow(originWindow)
            return
        }
        peekedWindow = target
        peekedClosed = false
        DockApps.activateWindow(target)
    }

    function selectIndex(idx) {
        if (!open || idx < 0 || idx >= currentWindows.length) return
        selectedIndex = idx
        var win = currentWindows[idx]
        hoveredWindow = win
        armPeek(win)
    }

    function stepSelection(delta) {
        if (!open || !currentWindows.length) return
        var base = selectedIndex >= 0 ? selectedIndex : 0
        var next = ((base + delta) % currentWindows.length + currentWindows.length) % currentWindows.length
        selectIndex(next)
    }

    function commitWindow(win) {
        openTimer.stop()
        closeTimer.stop()
        peekDwellTimer.stop()
        committed = true
        var target = win
        _resetSession()
        if (target) DockApps.activateWindow(target)
    }

    function closeCardWindow(win) {
        if (!win) return
        cancelArm()
        var wid = windowId(win)
        if (originWindow && windowId(originWindow) === wid) {
            originWindow = null
            originAlive = false
        }
        if (peekedWindow && windowId(peekedWindow) === wid) {
            peekedWindow = null
            peekedClosed = true
        }
        DockApps.closeWindow(win)
    }

    function dismiss(commitOnly) {
        openTimer.stop()
        closeTimer.stop()
        peekDwellTimer.stop()
        var shouldRestore = !commitOnly && !committed && originAlive && !!originWindow && (!!peekedWindow || peekedClosed)
        var restoreTarget = originWindow
        var priorPeeked = peekedWindow
        var wasPeekedClosed = peekedClosed
        _resetSession()
        if (shouldRestore) {
            var active = DockApps.activeWindow()
            var focusStolen = !wasPeekedClosed && active && priorPeeked && !sameWindow(active, priorPeeked)
            if (!focusStolen) DockApps.activateWindow(restoreTarget)
        }
    }

    function _resetSession() {
        open = false
        appKey = ""
        screenName = ""
        anchorRect = null
        selectedIndex = -1
        hoveredWindow = null
        armedWindow = null
        peekedWindow = null
        originWindow = null
        originAlive = false
        peekedClosed = false
        inSession = false
        committed = false
        pendingAppKey = ""
        pendingScreenName = ""
        pendingAnchorRect = null
        hoveredIconKey = ""
        pointerOnIcon = false
        pointerOnOverlay = false
        _lastWindowCount = 0
    }

    function _syncClosedWindows() {
        if (!inSession) return
        var liveIds = []
        for (var group of DockApps.runningGroups) {
            for (var win of group.windows) liveIds.push(windowId(win))
        }
        if (originWindow && liveIds.indexOf(windowId(originWindow)) < 0) {
            originWindow = null
            originAlive = false
        }
        if (armedWindow && liveIds.indexOf(windowId(armedWindow)) < 0) {
            cancelArm()
        }
        if (peekedWindow && liveIds.indexOf(windowId(peekedWindow)) < 0) {
            peekedWindow = null
            peekedClosed = true
        }
    }

    property Connections dockChanges: Connections {
        target: DockApps
        function onRunningGroupsChanged() {
            if (!root.open) return
            root._syncClosedWindows()
            if (!root.currentApp || !root.currentApp.runningCount) {
                root.dismiss(false)
            } else if (root.currentWindows.length !== root._lastWindowCount) {
                root._lastWindowCount = root.currentWindows.length
                if (root.selectedIndex >= root.currentWindows.length)
                    root.selectedIndex = root.currentWindows.length - 1
                root.previewGeneration++
            }
        }
    }

    property Connections uiChanges: Connections {
        target: UiState
        function onActivePanelChanged() {
            if (UiState.activePanel !== "" && root.open) root.dismiss(false)
        }
    }

    property Connections lockChanges: Connections {
        target: LockState
        function onLockedChanged() {
            if (LockState.locked && root.open) root.dismiss(false)
        }
    }

    property Connections navChanges: Connections {
        target: WindowNavigator
        function onActiveChanged() {
            if (WindowNavigator.active && root.open) root.dismiss(false)
        }
    }

    property Timer openTimer: Timer {
        interval: 220
        repeat: false
        onTriggered: {
            if (!root.pointerOnIcon || !root.pendingAppKey || UiState.activePanel !== "" || LockState.locked || WindowNavigator.active) return
            var app = DockApps.renderedApps.find(function(item) { return item.key === root.pendingAppKey })
            if (app && app.runningCount) root._activateSlot(app, root.pendingScreenName, root.pendingAnchorRect)
            root.pendingAppKey = ""
            root.pendingScreenName = ""
            root.pendingAnchorRect = null
        }
    }

    property Timer closeTimer: Timer {
        interval: 180
        repeat: false
        onTriggered: if (root.open && !root.pointerOnIcon && !root.pointerOnOverlay) root.dismiss(false)
    }

    property Timer peekDwellTimer: Timer {
        interval: 200
        repeat: false
        onTriggered: root.firePeek()
    }
}
