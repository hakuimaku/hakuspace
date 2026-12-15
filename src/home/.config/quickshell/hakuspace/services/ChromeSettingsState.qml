pragma Singleton
import QtQuick
import Quickshell

QtObject {
    readonly property var keys: Object.freeze(["topbar.clock", "topbar.windowTitle", "dock.showTrash", "dock.showDevices"])
    readonly property var inputs: Object.freeze(["chrome.statusEdge", "chrome.barVisibilityMode", "dock.visibilityMode", "dock.exclusiveSpace"])
    readonly property var visualKeys: Object.freeze(["dock.hoverLift", "dock.hoverScale",
        "chrome.hakuMenuTabStyle"])
    readonly property var dockVisualDependencies: Object.freeze([...inputs, "dock.iconSize", "dock.hoverLift",
        "dock.hoverScale", "dock.showTrash", "dock.showDevices"])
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
    function visualDependencies(key) {
        if (key.startsWith("dock.")) return dockVisualDependencies
        return [...inputs, "chrome.hakuMenuAnimation", "chrome.hakuMenuHoverScale"]
    }
    function visualDependenciesClean(key) {
        return !visualDependencies(key).some(input => draft(input) || ShellSettingsStore.conflicts[input] === true)
    }
    function visualConsumer(key) {
        if (!settled || Quickshell.screens.length !== 1) return null
        const target = key.startsWith("dock.") ? "dock" : "menu"
        const output = Quickshell.screens[0].name
        const matches = consumers.filter(item => item && item.visualGroup === target && item.visualMounted
            && item.screenName === output && (target !== "dock" || item.chromeHost === host(key)))
        return matches.length === 1 && matches[0].chromeRegistration > 0 ? matches[0] : null
    }
    function visualIdentity(key) {
        const item = visualConsumer(key)
        const evidence = item && item.visualIdle && item.visualData()
        if (!evidence || (item.visualGroup === "dock" && (evidence.moving || evidence.shown && !evidence.input_safe))) return ""
        return JSON.stringify([item.visualGroup, item.screenName, item.chromeRegistration])
    }
    function visualEvidence(key) {
        const item = visualConsumer(key)
        const sample = item && item.visualData()
        return sample ? [Object.assign({output: item.screenName, idle: item.visualIdle}, sample)] : []
    }
    function evidence(key) {
        return selected(key).map(item => Object.assign({output: item.screenName, host: item.chromeHost,
            shown: item.chromeHostShown}, item.chromeEvidence(key)))
    }
}
