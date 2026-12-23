.pragma library

function computeGridMetrics(screenW, screenH, insets, cellW, cellH, minGap) {
    insets = insets || {}
    cellW = cellW === undefined ? 100 : cellW
    cellH = cellH === undefined ? 100 : cellH
    minGap = minGap === undefined ? 0 : minGap
    var left = insets.left || 0, right = insets.right || 0
    var top = insets.top || 0, bottom = insets.bottom || 0
    var values = [screenW, screenH, cellW, cellH, minGap,
                  insets.left === undefined ? 0 : insets.left,
                  insets.right === undefined ? 0 : insets.right,
                  insets.top === undefined ? 0 : insets.top,
                  insets.bottom === undefined ? 0 : insets.bottom]
    if (!values.every(function(v) { return typeof v === "number" && isFinite(v) && v >= 0 }) || cellW <= 0 || cellH <= 0)
        throw new Error("Invalid geometry")
    var usableW = Math.max(cellW, screenW - left - right)
    var usableH = Math.max(cellH, screenH - top - bottom)
    var cols = Math.max(1, floorDivide(usableW - minGap, cellW + minGap))
    var rows = Math.max(1, floorDivide(usableH - minGap, cellH + minGap))
    return {cols: cols, rows: rows, cellW: cellW, cellH: cellH,
            gapX: (usableW - cols * cellW) / (cols + 1),
            gapY: (usableH - rows * cellH) / (rows + 1),
            left: left, right: right, top: top, bottom: bottom, usableW: usableW, usableH: usableH}
}

// Match Python float // when binary division lands just above an exact quotient.
function floorDivide(numerator, denominator) {
    var remainder = numerator % denominator
    var quotient = (numerator - remainder) / denominator
    if (remainder !== 0 && (remainder < 0) !== (denominator < 0)) quotient -= 1
    var floor = Math.floor(quotient)
    return quotient - floor > 0.5 ? floor + 1 : floor
}

// Python round(x) uses ties to even, including negative half-integers.
function roundEven(value) {
    var floor = Math.floor(value), fraction = value - floor
    return fraction === 0.5 ? (floor % 2 === 0 ? floor : floor + 1) : Math.round(value)
}

function cellRect(metrics, col, row, colSpan, rowSpan) {
    colSpan = colSpan === undefined ? 1 : colSpan
    rowSpan = rowSpan === undefined ? 1 : rowSpan
    return {x: roundEven(metrics.left + metrics.gapX + col * (metrics.cellW + metrics.gapX)),
            y: roundEven(metrics.top + metrics.gapY + row * (metrics.cellH + metrics.gapY)),
            width: roundEven(colSpan * metrics.cellW + (colSpan - 1) * metrics.gapX),
            height: roundEven(rowSpan * metrics.cellH + (rowSpan - 1) * metrics.gapY)}
}

function hitTest(metrics, x, y) {
    return {col: Math.min(Math.max(0, Math.floor((x - metrics.left - metrics.gapX) / (metrics.cellW + metrics.gapX))), metrics.cols - 1),
            row: Math.min(Math.max(0, Math.floor((y - metrics.top - metrics.gapY) / (metrics.cellH + metrics.gapY))), metrics.rows - 1)}
}

function clampWidgetOrigin(metrics, col, row, colSpan, rowSpan) {
    colSpan = colSpan === undefined ? 1 : colSpan
    rowSpan = rowSpan === undefined ? 1 : rowSpan
    return {col: Math.max(0, Math.min(col, metrics.cols - colSpan)),
            row: Math.max(0, Math.min(row, metrics.rows - rowSpan))}
}
