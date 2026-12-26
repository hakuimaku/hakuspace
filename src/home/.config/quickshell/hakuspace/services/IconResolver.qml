pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.SystemTray
import "."

QtObject {
    id: root

    // Single event-driven icon stream shared across shell surfaces to avoid stale Qt QIcon theme caches.
    property var iconSources: ({})
    property bool iconSourcesReady: false
    property var buckets: ({})
    property string error: ""
    property int consecutiveFailures: 0
    property bool restartBackoffActive: false
    property bool watcherFailed: false
    property bool _watcherStopping: false
    readonly property var _restartDelays: [1000, 2000, 5000, 15000]
    // Retain seen ad-hoc icon names (tray icons, notifications) so rapid switches never fall back to missing Qt theme icons.
    property var trackedIcons: ["input-keyboard-symbolic", "input-keyboard"]

    readonly property var trayIcons: {
        var items = SystemTray.items && SystemTray.items.values ? SystemTray.items.values : []
        var names = []
        for (var i = 0; i < items.length; ++i) {
            var name = themeIconName(items[i] ? items[i].icon : "")
            if (name && names.indexOf(name) < 0) names.push(name)
        }
        return names
    }

    readonly property var bucketIcons: {
        var names = []
        var keys = Object.keys(buckets)
        for (var i = 0; i < keys.length; ++i) {
            var list = buckets[keys[i]]
            if (!list) continue
            for (var j = 0; j < list.length; ++j) {
                var item = list[j]
                if (item && names.indexOf(item) < 0) names.push(item)
            }
        }
        return names
    }

    readonly property string iconRequest: JSON.stringify({
        icons: bucketIcons
            .concat(trayIcons)
            .concat(trackedIcons)
            .concat(["drive-removable-media", "user-trash", "application-x-executable"]),
        size: Math.max(32, ShellSettingsStore.dockIconSize || 48)
    })

    onIconRequestChanged: if (iconWatcher.running) iconWatcher.write(iconRequest + "\n")

    readonly property bool watcherWanted: ChromeLayout.taskbarActive
        || ChromeLayout.dockbarActive
        || UiState.activePanel === "windowNavigator"
        || UiState.activePanel === "hakuMenu"
        || root.bucketIcons.length > 0
        || root.trayIcons.length > 0

    onWatcherWantedChanged: {
        // Demand can return before the previous watcher finishes terminating.
        if (!watcherWanted && iconWatcher && iconWatcher.running) _watcherStopping = true
    }

    function retryWatcher() {
        consecutiveFailures = 0
        error = ""
        watcherFailed = false
        restartBackoffActive = false
    }

    property Timer watcherRestartTimer: Timer {
        // Suppress the running binding until this delay has elapsed.
        running: root.restartBackoffActive
        onTriggered: root.restartBackoffActive = false
    }

    property Process iconWatcher: Process {
        running: root.watcherWanted && !root.restartBackoffActive && !root.watcherFailed && !root._watcherStopping
        stdinEnabled: true
        // A missing executable must produce an exit status for the retry policy.
        command: ["sh", "-c", 'exec "$@"', "--", "python3", "-u", Env.binDir + "/dock_icon_watch.py"]
        onStarted: write(root.iconRequest + "\n")
        stderr: StdioCollector { id: watcherStderr }
        onExited: code => {
            if (root._watcherStopping) {
                Qt.callLater(() => { root._watcherStopping = false })
                return
            }
            if (!root.watcherWanted) return
            root.consecutiveFailures += 1
            root.error = watcherStderr.text.trim() || "Icon watcher exited (code " + code + ")."
            if (root.consecutiveFailures > root._restartDelays.length) {
                root.watcherFailed = true
            } else {
                root.watcherRestartTimer.interval = root._restartDelays[root.consecutiveFailures - 1]
                root.restartBackoffActive = true
            }
        }
        stdout: SplitParser {
            onRead: data => {
                try {
                    const sources = JSON.parse(data)
                    if (!sources || typeof sources !== "object" || Array.isArray(sources))
                        throw new Error("Expected an icon source map")
                    root.iconSources = sources
                    root.iconSourcesReady = true
                    root.consecutiveFailures = 0
                    root.error = ""
                    root.watcherFailed = false
                } catch (error) {
                    console.warn("Could not update resolved icons:", error)
                }
            }
        }
    }

    function setBucket(key, icons) {
        if (!key) return
        var normalized = []
        if (icons) {
            for (var i = 0; i < icons.length; ++i) {
                var name = String(icons[i] || "").trim()
                if (name && normalized.indexOf(name) < 0) normalized.push(name)
            }
        }
        var current = buckets[key]
        if (current && current.length === normalized.length) {
            var same = true
            for (var j = 0; j < current.length; ++j) {
                if (current[j] !== normalized[j]) { same = false; break }
            }
            if (same) return
        }
        var next = Object.assign({}, buckets)
        if (normalized.length > 0) next[key] = normalized
        else delete next[key]
        buckets = next
    }

    function clearBucket(key) {
        if (!key || !(key in buckets)) return
        var next = Object.assign({}, buckets)
        delete next[key]
        buckets = next
    }

    function themeIconName(icon) {
        var raw = String(icon || "")
        if (!raw || raw.startsWith("file://") || raw.startsWith("/")) return ""
        if (raw.startsWith("image://icon/")) {
            var rest = raw.slice("image://icon/".length)
            if (!rest || rest.indexOf("?path=") >= 0 || rest.indexOf("&path=") >= 0) return ""
            var query = rest.indexOf("?")
            return query >= 0 ? rest.slice(0, query) : rest
        }
        if (raw.startsWith("image://")) return ""
        return raw
    }

    function ensureIcon(name) {
        if (!name || trackedIcons.indexOf(name) >= 0) return
        var next = trackedIcons.slice(-63)
        next.push(name)
        trackedIcons = next
    }

    function fallbackSource() {
        return iconSources["application-x-executable"] || Quickshell.iconPath("application-x-executable")
    }

    function trayIconSource(icon) {
        var raw = String(icon || "")
        if (!raw) return ""
        var themeName = themeIconName(raw)
        if (themeName) {
            if (trackedIcons.indexOf(themeName) < 0) Qt.callLater(root.ensureIcon, themeName)
            if (iconSourcesReady && iconSources[themeName]) return iconSources[themeName]
        }
        if (raw.startsWith("file://") || raw.startsWith("image://")) return raw
        if (raw.startsWith("/")) return "file://" + raw
        return "image://icon/" + raw
    }

    function optionalIconSource(icon) {
        var raw = String(icon || "")
        if (!raw) return ""
        if (raw.startsWith("file://") || raw.startsWith("image://")) return raw
        if (raw.startsWith("/")) return "file://" + raw
        if (iconSourcesReady && iconSources[raw]) return iconSources[raw]
        if (trackedIcons.indexOf(raw) < 0 && bucketIcons.indexOf(raw) < 0) {
            Qt.callLater(root.ensureIcon, raw)
        }
        var resolved = Quickshell.iconPath(raw, true)
        return resolved || ""
    }

    function iconSource(icon) {
        var raw = String(icon || "")
        if (!raw) return fallbackSource()
        if (raw.startsWith("file://") || raw.startsWith("image://")) return raw
        if (iconSourcesReady) {
            if (iconSources[raw]) return iconSources[raw]
            if (raw.startsWith("/")) return "file://" + raw
            if (trackedIcons.indexOf(raw) < 0 && bucketIcons.indexOf(raw) < 0) {
                Qt.callLater(root.ensureIcon, raw)
            }
            var resolved = Quickshell.iconPath(raw, true)
            if (resolved) return resolved
            return fallbackSource()
        }
        return raw.startsWith("/") ? "file://" + raw : Quickshell.iconPath(raw, "application-x-executable")
    }
}
