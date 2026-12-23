.pragma library
.import "../../config/UiCatalog.js" as UiCatalog

// Keep Unicode code points intact when abbreviating the shared title label.
function shorten(value, limit) {
    var characters = Array.from(value || "")
    return characters.length > limit ? characters.slice(0, Math.max(0, limit - 1)).join("") + "…" : characters.join("")
}

// Empty WM titles retain the application identity or the shell placeholder.
function title(value, appClass) { return value || appClass || "...hakushell..." }

// Both orientations share the existing application glyph mapping.
function icon(appClass) {
    var name = (appClass || "").toLowerCase()
    if (name.includes("kitty") || name.includes("terminal")) return UiCatalog.icons.terminal
    if (["firefox", "browser", "chrome", "zen"].some(value => name.includes(value))) return UiCatalog.icons.browser
    if (name.includes("code")) return UiCatalog.icons.code
    if (name.includes("discord")) return UiCatalog.icons.discord
    if (name.includes("spotify")) return UiCatalog.icons.spotify
    if (name.includes("thunar") || name.includes("file")) return UiCatalog.icons.folder
    return UiCatalog.icons.cube
}
