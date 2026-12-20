pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root
    property bool ready: false
    property bool loading: false
    property bool saving: false
    property string error: ""
    property string listError: ""
    property string gtkTheme: ""
    property string iconTheme: ""
    property string cursorTheme: ""
    property int cursorSize: 24
    property var gtkOptions: []
    property var iconOptions: []
    property var cursorOptions: []
    property var writeQueue: []
    property bool refreshPending: false

    function readKey(key) {
        if (key === "gtkTheme") return gtkTheme
        if (key === "iconTheme") return iconTheme
        if (key === "cursorTheme") return cursorTheme
        if (key === "cursorSize") return cursorSize
        return undefined
    }

    function ecosystemManaged(key) {
        if (!ShellSettingsStore.visualEcosystem) return false
        if (key === "gtkTheme") return ShellSettingsStore.visualEcosystemGtk
        if (key === "iconTheme") return ShellSettingsStore.visualEcosystemIcons
        if (key === "cursorTheme") return ShellSettingsStore.visualEcosystemCursor
        return false
    }

    function isManagedTheme(key, name) {
        if (key === "gtkTheme") return ["Hikaide", "Hikaide-Light", "Cassettk"].indexOf(name) >= 0
        if (key === "iconTheme") return ["Hikaide-Symbols", "Hikaide-Symbols-Light", "Cassetton"].indexOf(name) >= 0
        if (key === "cursorTheme") return name === "Cassettsor" || /^Haku-[A-Z]/.test(name)
        return false
    }

    function optionsFor(key) {
        var raw = key === "gtkTheme" ? gtkOptions
            : key === "iconTheme" ? iconOptions
            : key === "cursorTheme" ? cursorOptions
            : []
        if (!ecosystemManaged(key)) return raw
        return raw.map(function(opt) {
            if (isManagedTheme(key, opt.value)) {
                return {
                    label: opt.label,
                    value: opt.value,
                    subtitle: "Auto"
                }
            }
            return opt
        })
    }

    function toOptions(list) {
        if (!Array.isArray(list)) return []
        return list.map(function(name) { return {label: String(name), value: String(name)} })
    }

    function refresh() {
        if (inspector.running) {
            refreshPending = true
            return
        }
        if (!ready) loading = true
        inspector.command = ["bash", Env.binDir + "/appearance_ctl.sh", "inspect"]
        inspector.running = true
    }

    function applyCommand(key, value) {
        var bin = Env.binDir + "/appearance_ctl.sh"
        if (key === "gtkTheme") return ["bash", bin, "set-gtk", String(value)]
        if (key === "iconTheme") return ["bash", bin, "set-icons", String(value)]
        if (key === "cursorTheme") return ["bash", bin, "set-cursor", String(value), String(cursorSize)]
        if (key === "cursorSize") return ["bash", bin, "set-cursor-size", String(value)]
        return []
    }

    function setValue(key, value) {
        if (key === "gtkTheme") {
            gtkTheme = String(value)
            if (ShellSettingsStore.visualEcosystem && ShellSettingsStore.visualEcosystemGtk) {
                SettingsCoordinator.set("shell.appearance.visualEcosystemGtk", false, false)
            }
        } else if (key === "iconTheme") {
            iconTheme = String(value)
            if (ShellSettingsStore.visualEcosystem && ShellSettingsStore.visualEcosystemIcons) {
                SettingsCoordinator.set("shell.appearance.visualEcosystemIcons", false, false)
            }
        } else if (key === "cursorTheme") {
            cursorTheme = String(value)
            if (ShellSettingsStore.visualEcosystem && ShellSettingsStore.visualEcosystemCursor) {
                SettingsCoordinator.set("shell.appearance.visualEcosystemCursor", false, false)
            }
        } else if (key === "cursorSize") {
            cursorSize = Number(value)
        } else {
            return false
        }
        error = ""
        var next = writeQueue.filter(function(item) { return item.key !== key })
        next.push({key: key, value: value})
        writeQueue = next
        flushQueue()
        return true
    }

    function flushQueue() {
        if (writer.running || !writeQueue.length) {
            saving = writer.running
            return
        }
        var job = writeQueue[0]
        var next = writeQueue.slice(1)
        writeQueue = next
        writer.currentKey = job.key
        writer.command = applyCommand(job.key, job.value)
        saving = true
        writer.running = true
    }

    property Process inspector: Process {
        stdout: StdioCollector { id: inspectOut }
        stderr: StdioCollector { id: inspectErr }
        onExited: (code, status) => {
            root.loading = false
            if (code !== 0) {
                root.listError = inspectErr.text.trim() || "Could not load installed themes"
                if (root.refreshPending) { root.refreshPending = false; root.refresh() }
                return
            }
            try {
                var parsed = JSON.parse(inspectOut.text)
                var current = parsed.current || {}
                var available = parsed.available || {}
                var nextGtk = String(current.gtk || "")
                var nextIcons = String(current.icons || "")
                var nextCursor = String(current.cursor || "")
                var size = parseInt(current.cursorSize, 10)
                var nextSize = (Number.isInteger(size) && size >= 16 && size <= 64) ? size : 24
                if (root.gtkTheme !== nextGtk) root.gtkTheme = nextGtk
                if (root.iconTheme !== nextIcons) root.iconTheme = nextIcons
                if (root.cursorTheme !== nextCursor) root.cursorTheme = nextCursor
                if (root.cursorSize !== nextSize) root.cursorSize = nextSize
                var nextGtkOpts = root.toOptions(available.gtk)
                var nextIconOpts = root.toOptions(available.icons)
                var nextCursorOpts = root.toOptions(available.cursors)
                if (JSON.stringify(root.gtkOptions) !== JSON.stringify(nextGtkOpts)) root.gtkOptions = nextGtkOpts
                if (JSON.stringify(root.iconOptions) !== JSON.stringify(nextIconOpts)) root.iconOptions = nextIconOpts
                if (JSON.stringify(root.cursorOptions) !== JSON.stringify(nextCursorOpts)) root.cursorOptions = nextCursorOpts
                root.listError = ""
                root.ready = true
            } catch (e) {
                root.listError = "Invalid theme inspection output"
            }
            if (root.refreshPending) { root.refreshPending = false; root.refresh() }
        }
    }

    property Process writer: Process {
        property string currentKey: ""
        stderr: StdioCollector { id: writeErr }
        onExited: (code, status) => {
            if (code !== 0) {
                root.error = writeErr.text.trim() || ("Could not apply " + currentKey)
                root.refresh()
            } else {
                root.error = ""
                Theme.reloadTray()
            }
            root.flushQueue()
        }
    }
}
