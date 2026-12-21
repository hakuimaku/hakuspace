// Compare desktop entry and Wayland IDs without requiring the optional desktop suffix.
function identity(id) {
    return String(id || "").trim().replace(/\.desktop$/i, "").toLowerCase()
}

function slugify(value) {
    return String(value || "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "")
}

var GENERIC_TAILS = {bin: true, exe: true, app: true, desktop: true, client: true, gui: true, main: true}
var WRAPPER_COMMANDS = {
    env: true, sh: true, bash: true, zsh: true, fish: true, dash: true,
    "dbus-launch": true, "prime-run": true, gamemoderun: true, mangohud: true,
    nohup: true, setsid: true, nice: true, ionice: true, firejail: true
}
var GENERIC_EXECS = {
    env: true, sh: true, bash: true, zsh: true, fish: true, dash: true,
    python: true, python3: true, node: true, java: true, wine: true, wine64: true,
    "xdg-open": true, gio: true, "gtk-launch": true
}

function reverseDnsTail(norm) {
    var dot = norm.lastIndexOf(".")
    if (dot < 0) return ""
    var tail = norm.slice(dot + 1)
    return tail && !GENERIC_TAILS[tail] ? tail : ""
}

function basenameLower(token) {
    var clean = String(token || "").trim().replace(/^["']|["']$/g, "")
    var slash = clean.lastIndexOf("/")
    return (slash >= 0 ? clean.slice(slash + 1) : clean).toLowerCase()
}

function extractExecName(entry) {
    var parts = Array.isArray(entry.command) ? entry.command : []
    if (!parts.length && entry.execString) parts = String(entry.execString).trim().split(/\s+/)
    for (var i = 0; i < parts.length; i++) {
        var raw = String(parts[i] || "").trim()
        if (!raw || raw.charAt(0) === "%" || raw.charAt(0) === "-") continue
        var base = basenameLower(raw)
        if (base === "env") {
            while (i + 1 < parts.length) {
                var next = String(parts[i + 1] || "").trim()
                if (!next) { i++; continue }
                if (next.charAt(0) === "-" || next.indexOf("=") > 0) { i++; continue }
                break
            }
            continue
        }
        if (base === "flatpak") {
            for (var j = i + 1; j < parts.length; j++) {
                var arg = String(parts[j] || "").trim()
                if (!arg || arg === "run" || arg.charAt(0) === "-") continue
                return identity(arg)
            }
            return ""
        }
        if (WRAPPER_COMMANDS[base]) continue
        return GENERIC_EXECS[base] ? "" : base
    }
    return ""
}

function libreofficeAlias(norm, title) {
    if (norm !== "soffice.bin" && norm !== "soffice" && norm !== "libreoffice") return ""
    var t = String(title || "").toLowerCase()
    var modules = ["writer", "calc", "impress", "draw", "base", "math"]
    for (var i = 0; i < modules.length; i++) {
        if (t.indexOf("libreoffice " + modules[i]) >= 0) return "libreoffice-" + modules[i]
    }
    return "libreoffice-startcenter"
}

function findByTitle(entries, title) {
    var cleanTitle = identity(title)
    if (!cleanTitle) return null
    var exact = entries.find(function(entry) { return identity(entry.name) === cleanTitle })
    if (exact) return exact
    var seps = [" — ", " - ", " – "]
    for (var i = 0; i < seps.length; i++) {
        var pos = cleanTitle.lastIndexOf(seps[i])
        if (pos > 0) {
            var suffix = cleanTitle.slice(pos + seps[i].length).trim()
            var bySuffix = entries.find(function(entry) { return identity(entry.name) === suffix })
            if (bySuffix) return bySuffix
        }
    }
    return null
}

// Resolve metadata through Quickshell before falling back to StartupWMClass, reverse-DNS, exec, and title matching.
function resolve(id, entries, byId, heuristic, title) {
    var list = entries || []
    var norm = identity(id)
    if (norm) {
        var exact = byId(id) || byId(id + ".desktop")
        if (exact) return exact

        var byIdInsensitive = list.find(function(entry) { return identity(entry.id) === norm })
        if (byIdInsensitive) return byIdInsensitive

        var byWmClass = list.find(function(entry) { return identity(entry.startupClass) === norm })
        if (byWmClass) return byWmClass

        var guessed = heuristic(id)
        if (guessed) return guessed

        var loAlias = libreofficeAlias(norm, title)
        if (loAlias) {
            var loEntry = byId(loAlias) || list.find(function(entry) { return identity(entry.id) === loAlias })
            if (loEntry) return loEntry
        }

        var normTail = reverseDnsTail(norm)
        var byTail = list.find(function(entry) {
            var eid = identity(entry.id)
            var etail = reverseDnsTail(eid)
            return (etail && etail === norm) || (normTail && (eid === normTail || etail === normTail))
        })
        if (byTail) return byTail

        var byExec = list.find(function(entry) {
            var exe = extractExecName(entry)
            return !!exe && (exe === norm || (normTail && exe === normTail))
        })
        if (byExec) return byExec

        var byIcon = list.find(function(entry) {
            var iconNorm = identity(entry.icon).replace(/\.(png|svg|xpm|ico)$/, "")
            return !!iconNorm && (iconNorm === norm || (normTail && iconNorm === normTail))
        })
        if (byIcon) return byIcon

        var normSlug = slugify(norm)
        var byName = list.find(function(entry) {
            var ename = identity(entry.name)
            return !!ename && (ename === norm || (normSlug && slugify(ename) === normSlug))
        })
        if (byName) return byName
    }
    return findByTitle(list, title)
}

// Group live protocol objects once per logical application, preserving encounter order.
function group(windows, lookup) {
    var groups = []
    var indexed = Object.create(null)
    for (var window of windows) {
        var entry = lookup(window.appId, window.title)
        var key = identity(entry ? entry.id : window.appId)
        // Separate unidentified windows instead of collapsing unrelated applications.
        if (!key) key = "unknown:" + groups.length
        var app = indexed[key]
        if (!app) {
            app = {key: key, desktopId: entry ? entry.id : "", appId: window.appId,
                name: entry ? entry.name : window.appId || window.title || "Application",
                icon: entry && entry.icon ? entry.icon : (window.appId || "application-x-executable"),
                entry: entry, windows: [], runningCount: 0, active: false, pinned: false, type: "app"}
            indexed[key] = app
            groups.push(app)
        }
        app.windows.push(window)
        app.runningCount++
        app.active = app.active || window.activated
    }
    return groups
}

// Preserve canonical pin ordering and append only applications not already represented.
function merge(pins, groups, lookup) {
    var result = []
    var represented = Object.create(null)
    for (var pin of pins) {
        if (pin.type === "system") {
            result.push({key: "system:menu", type: "system", name: "Applications", icon: "view-app-grid",
                windows: [], runningCount: 0, active: false, pinned: false, pinId: "menu"})
            continue
        }
        var entry = lookup(pin.id)
        var key = identity(entry ? entry.id : pin.id)
        if (represented[key]) continue
        var running = groups.find(function(app) { return app.key === key || identity(app.appId) === identity(pin.id) })
        if (running) key = running.key
        if (represented[key]) continue
        represented[key] = true
        result.push(Object.assign({}, running || {key: key, desktopId: entry ? entry.id : "", appId: pin.id,
            name: entry ? entry.name : pin.id, icon: entry && entry.icon ? entry.icon : "application-x-executable",
            entry: entry, windows: [], runningCount: 0, active: false, type: "app"},
            {pinned: true, pinId: pin.id, command: pin.command}))
    }
    return result.concat(groups.filter(function(app) { return !represented[app.key] }))
}

// Advance relative to the active window; an inactive group starts with its first window.
function nextWindow(windows, previous, identity) {
    return stepWindow(windows, previous, 1, identity)
}

// Step through windows relative to the active window by delta (+1 or -1).
function stepWindow(windows, previous, delta, identity) {
    if (!windows.length) return null
    var step = delta < 0 ? -1 : 1
    var active = windows.findIndex(function(window) { return window.activated })
    if (active < 0) active = identity ? windows.findIndex(function(window) { return identity(window) === previous }) : windows.indexOf(previous)
    if (active < 0) return windows[step >= 0 ? 0 : windows.length - 1]
    return windows[((active + step) % windows.length + windows.length) % windows.length]
}
