// Normalize protocol objects by address without grouping application windows.
function normalize(toplevels, lookup) {
    var seen = Object.create(null)
    return toplevels.filter(function(window) {
        if (!window.address || !window.workspace || seen[window.address]) return false
        seen[window.address] = true
        return true
    }).map(function(window) {
        var wayland = window.wayland
        var ipc = window.lastIpcObject || {}
        var appId = wayland ? wayland.appId : ipc.class || ""
        var desktop = lookup(appId, window.title)
        return {key: "hypr:" + window.address, address: window.address,
            title: window.title || (desktop ? desktop.name : appId) || "Window",
            appId: appId, desktopId: desktop ? desktop.id : "",
            appName: desktop ? desktop.name : appId || "Application",
            icon: desktop && desktop.icon ? desktop.icon : (appId || "application-x-executable"),
            active: window.activated, urgent: window.urgent,
            minimized: wayland ? wayland.minimized : false,
            fullscreen: wayland ? wayland.fullscreen : false,
            fullscreenClient: ipc.fullscreenClient || 0,
            workspaceId: window.workspace.id, workspaceName: window.workspace.name,
            special: window.workspace.id < 0,
            monitorName: window.monitor ? window.monitor.name : "",
            waylandToplevel: wayland, hyprlandToplevel: window,
            parent: wayland ? wayland.parent : null}
    })
}

function normalizeSnapshot(rows, toplevels, lookup) {
    return rows.map(function(row) {
        var desktop = lookup(row.appId, row.title)
        var native = toplevels.find(function(window) {
            return window.lastIpcObject && window.lastIpcObject.stableId === row.stableId
                && window.address === row.address.replace(/^0x/, "")
        })
        var wayland = native && !row.minimized ? native.wayland : null
        return {key: "hypr:" + row.identity, identity: row.identity, address: row.address.replace(/^0x/, ""),
            epoch: row.epoch, stableId: row.stableId,
            title: row.title || (desktop ? desktop.name : row.appId) || "Window",
            appId: row.appId, desktopId: desktop ? desktop.id : "",
            appName: desktop ? desktop.name : row.appId || "Application",
            icon: desktop && desktop.icon ? desktop.icon : (row.appId || "application-x-executable"),
            active: row.activated, urgent: native ? native.urgent : false,
            minimized: row.minimized, fullscreen: row.fullscreen,
            fullscreenClient: row.fullscreenClient !== undefined ? row.fullscreenClient : (native && native.lastIpcObject ? (native.lastIpcObject.fullscreenClient || 0) : 0),
            workspaceId: row.workspace, workspaceName: row.workspace,
            special: row.special, monitorName: row.monitor,
            waylandToplevel: wayland, hyprlandToplevel: native || null,
            parent: wayland ? wayland.parent : null}
    })
}

function key(window) { return window.identity || window.address }

// Keep confirmed focus first, prune closed addresses and append unseen windows.
function mru(previous, windows, focused) {
    var addresses = windows.map(key)
    return [focused].concat(previous, addresses).filter(function(address, index, all) {
        return addresses.indexOf(address) >= 0 && all.indexOf(address) === index
    })
}

// Order the switch snapshot by MRU and the atlas by workspace proximity.
function ordered(windows, addresses, overview, workspaceId, monitorName) {
    function group(window) {
        if (window.workspaceId === workspaceId) return 0
        if (window.special) return 3
        return window.monitorName === monitorName ? 1 : 2
    }
    return windows.slice().sort(function(a, b) {
        return (overview ? group(a) - group(b) : 0)
            || addresses.indexOf(key(a)) - addresses.indexOf(key(b))
    })
}

// Refresh metadata while freezing switch membership and preserving selection.
function reconcile(session, windows, overview, selectedAddress, selectedIndex) {
    var entries = overview ? windows.slice() : session.map(function(old) {
        return windows.find(function(window) { return key(window) === key(old) })
    }).filter(function(window) { return !!window })
    var index = entries.findIndex(function(window) { return key(window) === selectedAddress })
    return {windows: entries, index: index >= 0 ? index : Math.min(Math.max(0, selectedIndex), entries.length - 1)}
}

// Wrap keyboard navigation without a special case at either end.
function cycle(index, delta, count) {
    return count ? ((index + delta) % count + count) % count : -1
}
