pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root

    property bool desktopIconsEnabled: false
    property bool widgetsVisible: true
    readonly property bool enabled: AppState.shellBackend === "hikai" && desktopIconsEnabled
    property int lastCompletedRevision: 0
    property var lastCompletedOp: null
    signal operationFinished(var result)
    readonly property bool busy: _active || _queue.length > 0
    property string lastError: ""
    property var monitors: ({})
    readonly property var catalog: ({
        audio: {title: "Audio", colSpan: 1, rowSpan: 1, maxInstances: 1, defaultConfig: {}},
        wifi: {title: "Wi-Fi", colSpan: 1, rowSpan: 1, maxInstances: 1, defaultConfig: {}},
        bluetooth: {title: "Bluetooth", colSpan: 1, rowSpan: 1, maxInstances: 1, defaultConfig: {}},
        dnd: {title: "Do Not Disturb", colSpan: 1, rowSpan: 1, maxInstances: 1, defaultConfig: {}},
        power_profile: {title: "Power Profile", colSpan: 1, rowSpan: 1, maxInstances: 1, defaultConfig: {}},
        logo: {title: "HakuSpace", colSpan: 1, rowSpan: 1, maxInstances: 1, defaultConfig: {}},
        clock_frameless: {title: "Clock Text", colSpan: 3, rowSpan: 2, maxInstances: 1, defaultConfig: {}},
        clock_only: {title: "Analog Clock", colSpan: 2, rowSpan: 2, maxInstances: 1, defaultConfig: {}},
        cava: {title: "Cava", colSpan: 3, rowSpan: 2, maxInstances: 1, defaultConfig: {}},
        cava_frameless: {title: "Cava Wave", colSpan: 7, rowSpan: 2, maxInstances: 1, defaultConfig: {}},
        media: {title: "Media", colSpan: 4, rowSpan: 2, maxInstances: 1, defaultConfig: {}},
        storage: {title: "Storage", colSpan: 4, rowSpan: 3, maxInstances: 1, defaultConfig: {}},
        performance: {title: "Performance", colSpan: 3, rowSpan: 2, maxInstances: 1, defaultConfig: {}},
        clock: {title: "Clock", colSpan: 2, rowSpan: 2, maxInstances: 1, defaultConfig: {}},
        calendar: {title: "Calendar", colSpan: 4, rowSpan: 3, maxInstances: 1, defaultConfig: {monthOffset: 0}},
        sticky_note: {title: "Sticky Note", colSpan: 3, rowSpan: 2, maxInstances: 3, defaultConfig: {title: "Note", text: ""}}
    })
    property var _queue: []
    property bool _active: false
    property int _revision: 0
    property int _latestMutationRevision: 0
    property int _runningRevision: 0
    property var _runningRequest: null
    property var _workareaSizes: ({})
    readonly property var _geometry: _buildGeometry()

    function setWorkareaSize(name, w, h) {
        var previous = _workareaSizes[name]
        var valid = w > 0 && h > 0
        if (valid ? previous && previous.width === w && previous.height === h : !previous) return
        var sizes = Object.assign({}, _workareaSizes)
        if (valid) sizes[name] = {width: w, height: h}
        else delete sizes[name]
        _workareaSizes = sizes
    }

    function _buildGeometry() {
        var sizes = {}, edges = {}, aliases = {}, modelCounts = {}
        for (const candidate of Quickshell.screens) {
            if (candidate.model) modelCounts[candidate.model] = (modelCounts[candidate.model] || 0) + 1
        }
        var pad = ScreenGeometry.roundedRadius > 0
            ? Math.max(0, Math.round(ScreenGeometry.roundedRadius * 0.25) - ScreenGeometry.borderThickness) : 0
        for (const screen of Quickshell.screens) {
            sizes[screen.name] = _workareaSizes[screen.name] || {
                width: Math.max(1, Math.round(screen.width - ScreenGeometry.reservedLeft - ScreenGeometry.rightInset)),
                height: Math.max(1, Math.round(screen.height - ScreenGeometry.topChromeHeight
                    - Math.max(ScreenGeometry.bottomReservation(screen.name), ScreenGeometry.bottomHostReservation())))
            }
            edges[screen.name] = {left: pad, right: pad, top: pad, bottom: pad}
            if (screen.model && modelCounts[screen.model] === 1) aliases[screen.model] = screen.name
        }
        // Connector names take precedence if a model happens to equal another connector.
        for (const namedScreen of Quickshell.screens) aliases[namedScreen.name] = namedScreen.name
        return {screenSizes: sizes, insets: edges, monitors: edges, aliases: aliases}
    }

    on_GeometryChanged: geometryTimer.restart()
    property Connections backendConnection: Connections {
        target: AppState
        function onShellBackendChanged() { root.geometryTimer.restart(); root.refresh() }
    }
    property Connections chromeConnection: Connections {
        target: ChromeLayout
        function onTopBarReservedChanged() { root.geometryTimer.restart() }
        function onLeftBarReservedChanged() { root.geometryTimer.restart() }
        function onTaskbarReservedChanged() { root.geometryTimer.restart() }
        function onDockbarActiveChanged() { root.geometryTimer.restart() }
    }
    property Timer geometryTimer: Timer {
        interval: 80
        onTriggered: {
            if (AppState.shellBackend === "hikai") root._enqueue({op: "set_geometry"})
        }
    }

    property FileView iconsEnabledFile: FileView {
        path: Env.stateDesktopIconsEnabled
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onTextChanged: { root.desktopIconsEnabled = text().trim() === "1"; root.refresh() }
        onLoadFailed: { root.desktopIconsEnabled = false; root.refresh() }
    }
    property FileView iconsConfigFile: FileView {
        path: Quickshell.env("HOME") + "/hakucfg/config/desktop-icons.conf"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onTextChanged: root.refresh()
    }
    property FileView layoutFile: FileView {
        path: Env.stateDesktopWidgetsLayout
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onTextChanged: root.refresh()
        onLoadFailed: root.refresh()
    }

    function _isMutation(op) {
        return ["move_widget", "add_widget", "duplicate_widget", "update_widget", "remove_widget"].indexOf(op) >= 0
    }

    function _enqueue(request) {
        // Snapshot caller-owned config before it can change while queued.
        request = JSON.parse(JSON.stringify(request))
        var queue = _queue.slice()
        if (request.op === "get_state" || request.op === "set_geometry") {
            queue = queue.filter(function(item) { return item.request.op !== request.op })
        }
        var revision = ++_revision
        if (_isMutation(request.op)) _latestMutationRevision = revision
        queue.push({request: request, revision: revision})
        _queue = queue
        _drain()
        return revision
    }

    function _drain() {
        if (_active || !_queue.length) return
        var queue = _queue.slice()
        var item = queue.shift()
        var request = item.request
        _queue = queue
        request = Object.assign({}, request, _geometry)
        _runningRevision = item.revision
        _runningRequest = request
        _active = true
        bridge.command = ["python3", "-B", Env.binDir + "/desktop_grid_ctl.py", "--json", JSON.stringify(request)]
        bridge.running = true
    }

    property Process bridge: Process {
        stdout: StdioCollector { id: output }
        stderr: StdioCollector { id: errors }
        onExited: (code, status) => {
            var completion = {op: root._runningRequest.op, ok: false, reason: "",
                id: root._runningRequest.id || "", monitor: root._runningRequest.monitor || "",
                revision: root._runningRevision}
            try {
                const response = JSON.parse(output.text.trim())
                completion.ok = code === 0 && response.ok === true
                completion.id = response.id || completion.id
                if (!completion.ok) {
                    root.lastError = response.reason || errors.text.trim() || "Desktop grid request failed"
                } else {
                    root.lastError = ""
                    // File watcher reads must not invalidate the latest committed mutation.
                    const latestMutation = root._isMutation(completion.op)
                        && root._runningRevision === root._latestMutationRevision
                    if (latestMutation || root._runningRevision === root._revision) {
                        const state = response.state || response
                        root.monitors = state.monitors || {}
                        root.widgetsVisible = state.widgetsVisible !== false
                        // A trailing watcher read is redundant unless other work follows it.
                        if (latestMutation && root._queue.length
                                && root._queue.every(item => item.request.op === "get_state"))
                            root._queue = []
                    }
                }
            } catch (error) {
                root.lastError = errors.text.trim() || "Invalid desktop grid response"
            }
            completion.reason = completion.ok ? "ok" : root.lastError
            root.lastCompletedRevision = completion.revision
            root.lastCompletedOp = completion
            root.operationFinished(completion)
            root._active = false
            Qt.callLater(root._drain)
        }
    }

    function refresh() { _enqueue({op: "get_state"}) }
    function addWidget(screenName, type, config) {
        var request = {op: "add_widget", monitor: screenName, type: type}
        if (config !== undefined) request.config = config
        _enqueue(request)
    }
    function addWidgetAt(screenName, type, col, row, config) {
        var request = {op: "add_widget", monitor: screenName, type: type, col: col, row: row}
        if (config !== undefined) request.config = config
        return _enqueue(request)
    }
    function duplicateWidget(screenName, widgetId) { _enqueue({op: "duplicate_widget", monitor: screenName, id: widgetId}) }
    function moveWidget(screenName, widgetId, col, row) { return _enqueue({op: "move_widget", monitor: screenName, id: widgetId, col: col, row: row}) }
    function updateWidgetConfig(screenName, widgetId, config) { _enqueue({op: "update_widget", monitor: screenName, id: widgetId, config: config}) }
    function removeWidget(screenName, widgetId) { _enqueue({op: "remove_widget", monitor: screenName, id: widgetId}) }
    function countType(screenName, type) {
        var widgets = monitors[screenName] ? monitors[screenName].requestedWidgets || {} : {}
        return Object.keys(widgets).filter(function(id) { return widgets[id].type === type }).length
    }
    function canAddType(screenName, type) {
        return AppState.shellBackend === "hikai" && enabled && !!monitors[screenName]
            && !!catalog[type] && countType(screenName, type) < catalog[type].maxInstances
    }
    function status() {
        return {enabled: enabled, widgetsVisible: widgetsVisible, busy: busy, lastError: lastError, backend: AppState.shellBackend,
                monitors: monitors, catalog: catalog}
    }

    Component.onCompleted: { geometryTimer.restart(); refresh() }
}
