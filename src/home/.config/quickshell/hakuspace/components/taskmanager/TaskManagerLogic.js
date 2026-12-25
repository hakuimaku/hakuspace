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

// Group processes by app name into collapsible parent rows, preserving exact PID identities.
function groupedProcessRows(processes, query, sortKey, descending, pinnedKeys, expandedGroups) {
    var needle = (query || "").trim().toLowerCase()
    var sorted = processRows(processes, query, sortKey, descending, pinnedKeys)
    var pinnedList = Array.isArray(pinnedKeys) ? pinnedKeys : []
    var expandedMap = expandedGroups || ({})
    var groupsByKey = Object.create(null)
    var groups = []

    for (var i = 0; i < sorted.length; ++i) {
        var proc = sorted[i]
        var rawName = String(proc.name || proc.pid || "")
        var groupKey = rawName.toLowerCase()
        var group = groupsByKey[groupKey]
        if (!group) {
            group = {
                groupKey: groupKey,
                name: rawName,
                members: [],
                totalCpu: 0,
                hasCpu: false,
                totalRss: 0,
                hasRss: false,
                isPinned: false
            }
            groupsByKey[groupKey] = group
            groups.push(group)
        }
        group.members.push(proc)
        if (Number.isFinite(proc.cpuTotalPercent)) {
            group.totalCpu += proc.cpuTotalPercent
            group.hasCpu = true
        }
        if (Number.isFinite(proc.rss)) {
            group.totalRss += proc.rss
            group.hasRss = true
        }
        if (pinnedList.includes(proc.key) || pinnedList.includes(String(proc.pid))) {
            group.isPinned = true
        }
    }

    var field = {cpu: "cpuTotalPercent", memory: "rss", pid: "pid", name: "name"}[sortKey] || "cpuTotalPercent"
    groups.sort(function(a, b) {
        if (a.isPinned !== b.isPinned) return a.isPinned ? -1 : 1
        var first = field === "cpuTotalPercent" ? (a.hasCpu ? a.totalCpu : 0)
            : field === "rss" ? (a.hasRss ? a.totalRss : 0)
            : field === "name" ? a.name : a.members[0].pid
        var second = field === "cpuTotalPercent" ? (b.hasCpu ? b.totalCpu : 0)
            : field === "rss" ? (b.hasRss ? b.totalRss : 0)
            : field === "name" ? b.name : b.members[0].pid
        var order = field === "name" ? String(first).localeCompare(String(second)) : (first || 0) - (second || 0)
        return (descending ? -order : order) || (a.members[0].pid - b.members[0].pid)
    })

    var result = []
    for (var g = 0; g < groups.length; ++g) {
        var entry = groups[g]
        if (entry.members.length === 1) {
            var single = Object.assign({}, entry.members[0], {
                isGroupHeader: false,
                isGroupChild: false,
                groupKey: entry.groupKey,
                groupCount: 1,
                isPinned: entry.isPinned
            })
            result.push(single)
            continue
        }
        var isExpanded = needle.length > 0 || !!expandedMap[entry.groupKey]
        var primary = entry.members[0]
        result.push({
            key: "group:" + entry.groupKey,
            pid: primary.pid,
            startTime: primary.startTime,
            name: primary.name,
            cmdline: primary.cmdline,
            exe: primary.exe,
            user: primary.user,
            cpuTotalPercent: entry.hasCpu ? entry.totalCpu : null,
            rss: entry.hasRss ? entry.totalRss : null,
            isGroupHeader: true,
            isGroupChild: false,
            groupKey: entry.groupKey,
            groupCount: entry.members.length,
            expanded: isExpanded,
            isPinned: entry.isPinned,
            primaryProcess: primary,
            members: entry.members
        })
        if (isExpanded) {
            for (var m = 0; m < entry.members.length; ++m) {
                var member = entry.members[m]
                result.push(Object.assign({}, member, {
                    isGroupHeader: false,
                    isGroupChild: true,
                    groupKey: entry.groupKey,
                    groupCount: entry.members.length,
                    isPinned: pinnedList.includes(member.key) || pinnedList.includes(String(member.pid))
                }))
            }
        }
    }
    return result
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
