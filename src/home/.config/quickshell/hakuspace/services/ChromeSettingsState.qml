pragma Singleton
import QtQuick
import Quickshell

QtObject {
    readonly property var keys: Object.freeze(["topbar.clock", "topbar.windowTitle", "dock.showTrash", "dock.showDevices"])
    readonly property var inputs: Object.freeze(["chrome.statusEdge", "chrome.barVisibilityMode", "dock.visibilityMode", "dock.exclusiveSpace"])
    property var consumers: []
    property int sequence: 0
    property int overflow: 0
    readonly property bool settled: overflow === 0 && !BarTransitionState.active && !ShellTransitionState.active
        && ShellTransitionState.chromeEnabled && Quickshell.screens.length > 0 && Quickshell.screens.length <= 8

    function attach(consumer) {
        if (consumers.length >= 40) {
            overflow++
            return -1
        }
        consumers = consumers.concat(consumer)
        return ++sequence
    }
    function detach(consumer) {
        if (consumer.chromeRegistration < 0) overflow--
        else consumers = consumers.filter(item => item !== consumer)
    }
    function preference(key, values) {
        const path = key.split(".")
        return values[path[0]][path[1]]
    }
    function draft(key) { return preference(key, ShellSettingsStore.values) !== preference(key, ShellSettingsStore.savedValues) }
    function dependenciesClean() {
        return !inputs.some(key => draft(key) || ShellSettingsStore.conflicts[key] === true)
    }
    function host(key) {
        if (ChromeLayout.taskbarMode) return "bottom"
        return key.startsWith("topbar.") ? ChromeLayout.statusEdge : ChromeLayout.dockbarActive ? "dock" : ""
    }
    function selected(key) {
        if (!settled || !host(key)) return []
        const group = key.startsWith("topbar.")
        const chosen = []
        for (const screen of Quickshell.screens) {
            const matches = consumers.filter(item => item && item.chromeHostActive && item.screenName === screen.name
                && item.chromeHost === host(key) && group === (item.chromeGroup === "status"))
            if (matches.length !== 1 || matches[0].chromeRegistration < 1) return []
            chosen.push(matches[0])
        }
        return chosen
    }
    function layoutIdentity(key) {
        const active = selected(key)
        return active.length ? JSON.stringify(active.map(item => [item.chromeHost, item.screenName, item.chromeRegistration])) : ""
    }
    function evidence(key) {
        return selected(key).map(item => Object.assign({output: item.screenName, host: item.chromeHost,
            shown: item.chromeHostShown}, item.chromeEvidence(key)))
    }
}
