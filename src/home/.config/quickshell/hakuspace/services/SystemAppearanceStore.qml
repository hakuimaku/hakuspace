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
    property bool ecosystemApplying: false
    property var optionCache: ({})
    property int writeRevision: 0
    property int inspectionRevision: 0
    onEcosystemApplyingChanged: if (!ecosystemApplying) Qt.callLater(root.flushQueue)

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
        if (key === "gtkTheme") return /^(Hikaide|Cassettk)(-|$)/.test(name)
        if (key === "iconTheme") return /^(Hikaide-Symbols|Cassetton)(-|$)/.test(name)
        if (key === "cursorTheme") return name === "Cassettsor" || /^Haku-[A-Z]/.test(name)
        return false
    }

    function optionsFor(key) {
        var raw = key === "gtkTheme" ? gtkOptions
            : key === "iconTheme" ? iconOptions
            : key === "cursorTheme" ? cursorOptions
            : []
        var active = readKey(key)
        var managed = ecosystemManaged(key)
        var signature = JSON.stringify([raw, active, managed])
        var cached = optionCache[key]
        if (cached && cached.signature === signature) return cached.options
        var available = raw.slice()
        if (active && !available.some(function(opt) { return opt.value === active }))
            available.push({label: String(active), value: active})
        var options = available.map(function(opt) {
            return Object.assign({}, opt, {
                group: isManagedTheme(key, opt.value) ? "HakuSpace" : "System",
                subtitle: managed && opt.value === active ? "Auto" : ""
            })
        })
        options.sort(function(a, b) {
            if (a.group !== b.group) return a.group === "HakuSpace" ? -1 : 1
            return a.label.toLowerCase().localeCompare(b.label.toLowerCase())
        })
        optionCache[key] = {signature: signature, options: options}
        return options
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
        inspectionRevision = writeRevision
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
        writeRevision++
        error = ""
        var next = writeQueue.filter(function(item) { return item.key !== key })
        next.push({key: key, value: value})
        writeQueue = next
        flushQueue()
        return true
    }

    function flushQueue() {
        if (ecosystemApplying || writer.running || !writeQueue.length) {
            saving = writer.running || writeQueue.length > 0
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
                if (!root.saving && root.inspectionRevision === root.writeRevision && root.gtkTheme !== nextGtk) root.gtkTheme = nextGtk
                if (!root.saving && root.inspectionRevision === root.writeRevision && root.iconTheme !== nextIcons) root.iconTheme = nextIcons
                if (!root.saving && root.inspectionRevision === root.writeRevision && root.cursorTheme !== nextCursor) root.cursorTheme = nextCursor
                if (!root.saving && root.inspectionRevision === root.writeRevision && root.cursorSize !== nextSize) root.cursorSize = nextSize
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
                if (currentKey === "iconTheme") Theme.reloadTray(true)
            }
            root.flushQueue()
            if (!root.saving) root.refresh()
        }
    }
}
