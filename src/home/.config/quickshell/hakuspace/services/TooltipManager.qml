pragma Singleton
import QtQuick
import QtQuick.Window
import "."

Item {
    id: root
    
    property var current: null
    property bool shown: false
    property bool warm: false
    property var activeBar: null
    property var activeWindow: null
    readonly property string activeScreenName: activeWindow && activeWindow.screen ? activeWindow.screen.name : ""
    readonly property string activeEdge: activeWindow && activeWindow.tooltipEdge ? activeWindow.tooltipEdge : ""
    readonly property real activeAttachOffset: activeWindow && activeWindow.tooltipAttachOffset !== undefined ? activeWindow.tooltipAttachOffset : 0

    function ownsWindow(win) {
        return !!win && (activeWindow === win || activeBar === win || (win.contentItem !== undefined && activeBar === win.contentItem))
    }

    function workareaRequestedFor(screenName) {
        return !!screenName && activeEdge.length > 0 && activeScreenName === screenName && (shown || warm)
    }

    // Only opted-in workspace controls may show tooltips while wallpaper owns the shell.
    function contextAllowed(target) {
        return UiState.activePanel === "" || (!!target && target.wallpaperTooltipTarget === true
            && UiState.wallpaperWorkspaceActive && !UiState.wallpaperCloseRequested)
    }

    // Stops pending tooltip timers and hides active tooltip state.
    function dismiss() {
        showTimer.stop();
        graceTimer.stop();
        warmTimer.stop();
        shown = false;
        warm = false;
        current = null;
        activeBar = null;
        activeWindow = null;
    }

    // Dismisses active tooltip if it matches the released target.
    function release(target) {
        if (current && current.target === target) dismiss();
    }

    // Recursively verifies visibility of the target through its parent hierarchy.
    function targetVisible(target) {
        if (!target) return false;
        try {
            var p = target;
            while (p) {
                if (p.visible === false) return false;
                p = p.parent;
            }
            return true;
        } catch (e) { return false; }
    }

    Connections {
        target: root.current ? root.current.target : null
        function onVisibleChanged() {
            if (root.current && !root.targetVisible(root.current.target)) root.dismiss();
        }
    }

    Connections {
        target: UiState
        function onActivePanelChanged() {
            if (UiState.activePanel !== "") root.dismiss();
        }
    }
    
    Timer {
        id: showTimer
        interval: Theme.tooltipShowDelayMs
        onTriggered: {
            if (root.current && root.targetVisible(root.current.target) && root.contextAllowed(root.current.target))
                root.shown = true;
            else root.dismiss();
        }
    }
    
    // A short grace period prevents flicker between nearby targets.
    Timer {
        id: graceTimer
        interval: Theme.tooltipGraceDelayMs
        onTriggered: {
            root.shown = false;
            root.warm = true;
            warmTimer.start();
        }
    }
    
    Timer {
        id: warmTimer
        interval: Theme.tooltipWarmDelayMs
        onTriggered: root.warm = false
    }
    
    // Associates tooltip payload with target item and schedules display.
    function show(target, text, component, props) {
        if (!target || !targetVisible(target) || !contextAllowed(target)) return;
        
        var newText = text !== undefined ? text : "";
        var newComp = component !== undefined ? component : null;
        var newProps = props !== undefined ? props : {};
        
        var isSame = (current && current.target === target && current.text === newText && current.component === newComp);
        
        if (!isSame) {
            current = {
                target: target,
                text: newText,
                component: newComp,
                props: newProps
            };
            
            var p = target;
            var win = null;
            while (p) {
                if (!win) {
                    if (p.ownerWindow && p.ownerWindow.tooltipEdge) win = p.ownerWindow;
                    else if (p.hostWindow && p.hostWindow.tooltipEdge) win = p.hostWindow;
                }
                if (!p.parent) break;
                p = p.parent;
            }
            activeBar = p;
            activeWindow = win;
        }
        
        graceTimer.stop();
        
        if (shown || warm) {
            shown = true;
            showTimer.stop();
        } else if (!showTimer.running) {
            showTimer.start();
        }
    }
    
    // Cancels show timer and begins grace cooldown period for target.
    function hide(target) {
        if (current && current.target === target) {
            showTimer.stop();
            graceTimer.restart();
        }
    }
}
