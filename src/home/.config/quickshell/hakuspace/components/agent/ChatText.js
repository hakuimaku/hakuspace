.pragma library

function splitFences(text) {
    const parts = []
    const fences = /^ {0,3}(`{3,})([^`\r\n]*)(?:\r?\n|$)/gm
    let start = 0
    let open = null
    let fence

    while ((fence = fences.exec(text)) !== null) {
        if (!open) {
            open = { index: fence.index, length: fence[1].length, label: fence[2].trim(), body: fences.lastIndex }
        } else if (fence[1].length >= open.length && !fence[2].trim()) {
            if (open.index > start) {
                parts.push({ code: false, text: text.slice(start, open.index).replace(/\r?\n$/, "") })
            }
            parts.push({ code: true, label: open.label, text: text.slice(open.body, fence.index) })
            start = fences.lastIndex
            open = null
        }
    }

    if (start < text.length) parts.push({ code: false, text: text.slice(start) })
    return parts
}

function pathReference(url) {
    const value = String(url)
    if (!value.startsWith("file:///")) return ""
    return JSON.stringify(decodeURIComponent(value.slice(7)))
}
