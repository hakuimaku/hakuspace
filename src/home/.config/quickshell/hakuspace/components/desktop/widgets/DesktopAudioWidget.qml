import QtQuick
import "../../../services"
import "../../../config/UiCatalog.js" as UiCatalog

DesktopCompactTile {
    id: root
    service: Audio
    wheelEnabled: true
    titleText: "Audio"
    readonly property int volume: previewMode ? 64 : Audio.volume
    readonly property bool muted: !previewMode && Audio.muted
    glyph: muted || volume <= 0 ? UiCatalog.icons.volumeOff : volume < 34 ? UiCatalog.icons.volumeLow
        : volume < 67 ? UiCatalog.icons.volumeMedium : UiCatalog.icons.volumeHigh
    valueText: volume < 0 ? "—" : volume + "%"
    actionAvailable: volume >= 0
    onClicked: if (active && actionAvailable) Audio.change("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle")
    onScrolled: delta => { if (active && actionAvailable && delta !== 0) Audio.change("wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ " + (delta > 0 ? "1%+" : "1%-")) }
}
