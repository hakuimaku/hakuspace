.pragma library

function splitFences(text, markdown) {
    const parts = []
    const fences = /^ {0,3}(`{3,}|~{3,})([^\r\n]*)(?:\r?\n|$)/gm
    let start = 0
    let open = null
    let fence

    function prose(end) {
        const value = text.slice(start, end)
        if (markdown ? value.trim() : value)
            parts.push({ code: false, text: end === text.length ? value : value.replace(/\r?\n$/, "") })
    }

    while ((fence = fences.exec(text)) !== null) {
        const marker = fence[1]
        const label = fence[2].trim()
        if (!open) {
            if (marker[0] === "`" && label.includes("`")) continue
            open = { index: fence.index, marker, label, body: fences.lastIndex }
        } else if (marker.startsWith(open.marker) && !label) {
            prose(open.index)
            parts.push({ code: true, label: open.label, text: text.slice(open.body, fence.index) })
            start = fences.lastIndex
            open = null
        }
    }

    // A streaming or interrupted answer may never receive the closing fence.
    if (markdown && open) {
        prose(open.index)
        parts.push({ code: true, label: open.label, text: text.slice(open.body) })
    } else {
        prose(text.length)
    }
    return parts
}
