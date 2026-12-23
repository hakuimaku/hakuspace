// Filter and sort rows, keeping pinned process identities first.
function processRows(processes, query, sortKey, descending, pinnedKeys) {
    var needle = (query || "").trim().toLowerCase()
    var rows = (processes || []).filter(function(process) {
        return !needle || [process.pid, process.name, process.cmdline, process.user].join(" ").toLowerCase().includes(needle)
    })
    var field = {cpu: "cpuTotalPercent", memory: "rss", pid: "pid", name: "name"}[sortKey] || "cpuTotalPercent"
    var pinnedList = Array.isArray(pinnedKeys) ? pinnedKeys : []
    rows.sort(function(a, b) {
        var aPinned = pinnedList.includes(a.key) || pinnedList.includes(String(a.pid))
        var bPinned = pinnedList.includes(b.key) || pinnedList.includes(String(b.pid))
        if (aPinned !== bPinned) return aPinned ? -1 : 1
        var first = a[field], second = b[field]
        var order = field === "name" ? first.localeCompare(second) : (first || 0) - (second || 0)
        return (descending ? -order : order) || a.pid - b.pid
    })
    return rows
}

// Format optional telemetry without displaying missing sensors as zero.
function metric(value, suffix, digits) {
    return value === null || value === undefined || !Number.isFinite(value) ? "Unavailable" : value.toFixed(digits === undefined ? 1 : digits) + suffix
}

// Keep byte units consistent across summary and process details.
function bytes(value) {
    if (value === null || value === undefined || !Number.isFinite(value)) return "Unavailable"
    var units = ["B", "KiB", "MiB", "GiB", "TiB"]
    var unit = 0
    while (Math.abs(value) >= 1024 && unit < units.length - 1) { value /= 1024; unit++ }
    return value.toFixed(unit ? 1 : 0) + " " + units[unit]
}

// Distinguish missing metrics, permissions and unsupported GPU drivers.
function gpuUsage(gpu) {
    if (Number.isFinite(gpu.usage)) return metric(gpu.usage, "%")
    return {permissionDenied: "Permission denied", unsupported: "Unsupported", warmingUp: "Warming up…"}[gpu.status] || "Unavailable"
}

function compactBytes(value) {
    if (!Number.isFinite(value) || value < 0) return "—"
    var units = ["B", "K", "M", "G", "T", "P", "E"]
    var unit = 0
    while (value >= 1024 && unit < units.length - 1) { value /= 1024; unit++ }
    return Number(value.toFixed(unit ? 1 : 0)) + units[unit]
}

function compactCapacity(used, total) {
    if (!Number.isFinite(used) || used < 0) return "—"
    if (!Number.isFinite(total) || total <= 0) return bytes(used)
    var units = ["B", "K", "M", "G", "T", "P", "E"]
    var unit = Math.min(units.length - 1, Math.max(0, Math.floor(Math.log(total) / Math.log(1024))))
    var divisor = Math.pow(1024, unit)
    return Number((used / divisor).toFixed(1)) + "/" + Number((total / divisor).toFixed(1)) + units[unit]
}
