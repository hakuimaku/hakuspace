pragma Singleton
import QtQuick
import Quickshell
import "../config"

QtObject {
    id: root

    property var frames: ([])
    readonly property bool stable: !BarTransitionState.active && !ShellTransitionState.active
        && ShellTransitionState.chromeEnabled && Quickshell.screens.length > 0
        && Quickshell.screens.length <= 8
        && Quickshell.screens.every(screen => frames.some(frame => frame && frame.modelData === screen && frame.geometrySettled))
    readonly property var layoutInputs: Object.freeze(["chrome.statusEdge", "chrome.barVisibilityMode", "dock.visibilityMode",
        "dock.exclusiveSpace", "dock.iconSize", "roundedScreen.enabled", "roundedScreen.radius", "roundedScreen.borderThickness"])

    function attach(frame) { frames = frames.concat(frame) }
    function detach(frame) { frames = frames.filter(item => item !== frame) }
    function dependencies(key) {
        return layoutInputs.filter(path => path !== key)
    }
    function draft(path) {
        const keys = path.split(".")
        return ShellSettingsStore.values[keys[0]][keys[1]] !== ShellSettingsStore.savedValues[keys[0]][keys[1]]
    }
    function guardsClean(key) {
        return stable && !dependencies(key).some(path => draft(path) || ShellSettingsStore.conflicts[path] === true)
    }
    function outputEvidence() {
        if (!stable) return []
        return Quickshell.screens.map(screen => frames.find(frame => frame.modelData === screen).geometryEvidence())
    }
    function layoutIdentity() {
        return JSON.stringify(outputEvidence().map(frame => [frame.output, frame.width, frame.height, frame.edge,
            frame.frame_width, frame.frame_height, frame.dock_zone, frame.bar_left]))
    }
    function value(key) {
        if (key === "appearance.baseRadius") return Theme.radius
        if (key === "roundedScreen.radius") return ScreenGeometry.roundedRadius
        return ScreenGeometry.borderThickness
    }
    function evidence(key) {
        if (key === "appearance.baseRadius")
            return [Theme.radius, Theme.largeRadius, Theme.hugRadius, Theme.giantRadius]
        return outputEvidence()
    }
}
