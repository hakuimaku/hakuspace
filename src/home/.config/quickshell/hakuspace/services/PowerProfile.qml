pragma Singleton
import QtQuick
import Quickshell.Io

QtObject {
    id: root
    // Poll only while visible controls subscribe; actions still refresh immediately.
    property int subscribers: 0
    property string profile: ""
    property bool refreshPending: false
    property bool _pendingSound: false

    // Register visible controls and fetch their initial state.
    function acquire() {
        ++subscribers
        if (subscribers === 1) refresh()
    }

    // Stop recurring reads when the final visible control disappears.
    function release() {
        subscribers = Math.max(0, subscribers - 1)
    }

    // Triggers an immediate query of the active system power profile.
    function refresh() {
        if (poll.running) {
            refreshPending = true
        } else {
            poll.running = true
        }
    }

    // Cycles the system power profile to the next mode (performance -> balanced -> power-saver).
    function cycle() {
        if (action.running || profile === "") return
        var profiles = ["performance", "balanced", "power-saver"]
        var index = profiles.indexOf(profile)
        if (index < 0) return
        setProfile(profiles[(index + 1) % profiles.length])
    }

    // Explicitly sets a validated power profile.
    function setProfile(target) {
        if (action.running || !["power-saver", "balanced", "performance"].includes(target)) return
        if (target === profile) return
        _pendingSound = true
        action.command = ["powerprofilesctl", "set", target]
        action.running = true
    }

    property Timer pollTimer: Timer {
        interval: 2000
        repeat: true
        running: root.subscribers > 0
        onTriggered: root.refresh()
    }

    property Process poll: Process {
        running: false
        command: ["powerprofilesctl", "get"]
        onExited: {
            if (root.refreshPending) {
                root.refreshPending = false
                Qt.callLater(root.refresh)
            }
        }
        stdout: SplitParser {
            onRead: data => {
                var value = data.trim()
                if (value === "performance" || value === "balanced" || value === "power-saver") {
                    root.profile = value
                    if (root._pendingSound) {
                        root._pendingSound = false
                        SoundEffects.play("power.profile")
                    }
                }
            }
        }
    }

    property Process action: Process {
        onExited: root.refresh()
    }
}
