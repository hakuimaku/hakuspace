import QtQuick
import QtMultimedia

QtObject {
    id: root

    property url baseUrl: Qt.resolvedUrl("../../assets/sounds/obsidian/")
    property real masterVolume: 0.7
    property var _pools: ({})

    readonly property var _poolSizes: ({
        "ui.hover": 3,
        "ui.click": 3,
        "ui.slider.tick": 3,
        "osd.volume": 3,
        "osd.brightness": 3,
        "ui.toggle.on": 2,
        "ui.toggle.off": 2,
        "drawer.open": 2,
        "drawer.close": 2,
        "dashboard.open": 2,
        "dashboard.close": 2,
        "sidebar.open": 2,
        "sidebar.close": 2,
        "tab.switch": 2,
        "workspace.switch": 2,
        "ui.confirm": 1,
        "ui.error": 1,
        "osd.mute": 1,
        "notify.normal": 1,
        "notify.critical": 1,
        "notify.dismiss": 1,
        "timer.start": 1,
        "timer.pause": 1,
        "timer.complete": 1,
        "recorder.start": 1,
        "recorder.stop": 1,
        "lock.engage": 1,
        "lock.unlock": 1,
        "lock.error": 1,
        "device.connect": 1,
        "device.disconnect": 1,
        "power.profile": 1
    })

    Component.onCompleted: {
        var prefix = root.baseUrl.toString()
        if (prefix.length > 0 && prefix[prefix.length - 1] !== "/") prefix += "/"
        var pools = {}
        var ids = Object.keys(_poolSizes)
        for (var i = 0; i < ids.length; ++i) {
            var id = ids[i]
            var count = _poolSizes[id]
            var instances = []
            var sourceUrl = prefix + id + ".wav"
            for (var j = 0; j < count; ++j) {
                var sfx = Qt.createQmlObject(
                    "import QtMultimedia; SoundEffect {}",
                    root,
                    "sfx_" + id + "_" + j
                )
                if (sfx) {
                    sfx.source = sourceUrl
                    sfx.volume = Math.max(0.0, Math.min(1.0, root.masterVolume))
                    instances.push(sfx)
                }
            }
            if (instances.length > 0) {
                pools[id] = { instances: instances, cursor: 0 }
            }
        }
        root._pools = pools
    }

    Component.onDestruction: {
        var ids = Object.keys(_pools)
        for (var i = 0; i < ids.length; ++i) {
            var pool = _pools[ids[i]]
            if (!pool || !pool.instances) continue
            for (var j = 0; j < pool.instances.length; ++j) {
                var sfx = pool.instances[j]
                if (sfx) {
                    sfx.stop()
                    sfx.destroy()
                }
            }
        }
        _pools = ({})
    }

    function play(eventId) {
        var pool = _pools[eventId]
        if (!pool || !pool.instances || pool.instances.length === 0) return false
        var sfx = pool.instances[pool.cursor]
        pool.cursor = (pool.cursor + 1) % pool.instances.length
        if (!sfx || sfx.status === SoundEffect.Error) return false
        sfx.volume = Math.max(0.0, Math.min(1.0, root.masterVolume))
        sfx.play()
        return true
    }
}
