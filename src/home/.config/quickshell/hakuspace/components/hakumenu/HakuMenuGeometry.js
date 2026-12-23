// PURE MATHEMATICAL GEOMETRY ENGINE:
// Must remain independent from QML runtime to ensure sub-second Node.js unit testing.
// Do NOT import QML singletons or extract algorithmic ratios into QML.

// Resolve the final span for each HakuMenu profile.
function targetWidth(width, tab, mode, leftInset, rightInset, ratios) {
    var generalRatio = ratios && ratios.hakuMenuGeneralWidthRatio !== undefined ? ratios.hakuMenuGeneralWidthRatio : 0.38
    var themeRatio = ratios && ratios.hakuMenuThemeWidthRatio !== undefined ? ratios.hakuMenuThemeWidthRatio : 0.39
    var menuRatio = ratios && ratios.hakuMenuWidthRatio !== undefined ? ratios.hakuMenuWidthRatio : 0.40
    var minWidth = ratios && ratios.hakuMenuMinWidth !== undefined ? ratios.hakuMenuMinWidth : 0
    var available = Math.max(1, width - (leftInset || 0) - (rightInset || 0))
    if (tab === "taskManager" || tab === "controlCenter") {
        var ratio = tab === "controlCenter" ? (ratios?.controlCenterWidthRatio ?? 0.45)
                                            : (ratios?.taskManagerMiniWidthRatio ?? 0.43)
        return Math.min(Math.max(width * ratio, minWidth), available)
    }
    var span = mode === "general" ? width * generalRatio : mode === "theme" ? width * themeRatio : width * menuRatio
    return minWidth > 0 ? Math.min(Math.max(span, minWidth), available) : span
}

// Fit the embedded profile inside the attached surface's usable output bounds.
function attachedPageHeight(height, tab, availableHeight, ratios) {
    var heightRatio = tab === "controlCenter" ? (ratios?.controlCenterHeightRatio ?? 0.39)
                                               : (ratios?.taskManagerMiniHeightRatio ?? 0.398)
    var menuHeightRatio = ratios?.hakuMenuHeightRatio ?? 0.42
    var minHeight = Math.round((ratios?.hakuMenuMinHeight ?? 0) * (heightRatio / menuHeightRatio))
    return Math.min(Math.max(height * heightRatio, minHeight), availableHeight)
}

function menuHeightRatio(tab, mode, ratios) {
    return tab === "hakumenu" && mode === "theme"
        ? (ratios?.hakuMenuThemeHeightRatio ?? 0.45)
        : (ratios?.hakuMenuHeightRatio ?? 0.42)
}
