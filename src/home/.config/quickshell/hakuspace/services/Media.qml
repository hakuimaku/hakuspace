pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.Mpris

QtObject {
    id: root
    property int revision: 0
    property var players: Mpris.players.values
    property string preferredDbusName: ""
    readonly property var availablePlayers: collectCandidates(players, revision)
    property var selected: choosePlayer(players, revision, preferredDbusName)
    property bool available: selected !== null
    property bool playing: available && selected.isPlaying
    property string title: available ? (selected.trackTitle || selected.identity || "Media") : ""
    property string artist: available ? selected.trackArtist : ""
    property string artUrl: available ? (selected.trackArtUrl || "") : ""
    property string album: available ? selected.trackAlbum : ""
    property bool canTogglePlaying: available && selected.canTogglePlaying
    property bool canGoPrevious: available && selected.canGoPrevious
    property bool canGoNext: available && selected.canGoNext

    property real position: 0
    property int _positionSubscribers: 0
    property string _cachedTrackKey: ""
    property real _cachedLength: 0
    property real length: 0
    readonly property bool canSeek: available && !!selected.canSeek
        && selected.positionSupported !== false && length > 0

    function trackLength(player) {
        if (!player || player.lengthSupported === false) return 0
        // Quickshell exposes seconds; only raw MPRIS metadata uses microseconds.
        var seconds = player.length !== undefined ? player.length
            : player.metadata ? Number(player.metadata["mpris:length"]) / 1000000 : 0
        return Number.isFinite(seconds) && seconds > 0 ? seconds : 0
    }

    function _trackKey(player) {
        return player.dbusName + "|" + (player.trackTitle || "") + "|"
            + (player.trackArtist || "") + "|" + (player.trackAlbum || "")
    }

    function syncLength() {
        if (!available || !selected) {
            _cachedTrackKey = ""
            _cachedLength = 0
            length = 0
            return
        }
        var key = _trackKey(selected)
        var rawLen = trackLength(selected)
        if (key !== _cachedTrackKey) {
            _cachedTrackKey = key
            _cachedLength = rawLen > 0 ? rawLen : 0
        } else if (rawLen > 0) {
            _cachedLength = rawLen
        }
        // Firefox/Zen may temporarily omit length metadata for the same track.
        length = _cachedLength
    }

    function formatTime(seconds) {
        var total = Number.isFinite(seconds) && seconds >= 0 ? Math.floor(seconds) : 0
        var hours = Math.floor(total / 3600)
        var minutes = Math.floor(total / 60) % 60
        var remainder = total % 60
        var mm = String(minutes).padStart(2, "0")
        var ss = String(remainder).padStart(2, "0")
        return hours > 0 ? hours + ":" + mm + ":" + ss : mm + ":" + ss
    }

    function collectCandidates(list, ignoredRevision) {
        if (!list) return []
        var candidates = []
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && list[i].playbackState !== MprisPlaybackState.Stopped)
                candidates.push(list[i])
        }
        // Prefer playback; D-Bus names break ties without jumping between players.
        candidates.sort((a, b) => {
            if (a.isPlaying !== b.isPlaying) return a.isPlaying ? -1 : 1
            return a.dbusName < b.dbusName ? -1 : (a.dbusName > b.dbusName ? 1 : 0)
        })
        return candidates
    }

    // Selects the preferred active MPRIS player from available candidates.
    function choosePlayer(list, ignoredRevision, preferred) {
        var candidates = collectCandidates(list, ignoredRevision)
        if (!candidates.length) return null
        if (preferred && preferred.length > 0) {
            for (var i = 0; i < candidates.length; ++i) {
                if (candidates[i].dbusName === preferred) return candidates[i]
            }
        }
        return candidates[0]
    }

    function selectPlayer(dbusName) {
        preferredDbusName = dbusName || ""
        revision++
    }

    function cyclePlayer(delta) {
        var candidates = availablePlayers
        if (!candidates || candidates.length <= 1) return
        var currentIndex = 0
        if (selected) {
            for (var i = 0; i < candidates.length; ++i) {
                if (candidates[i].dbusName === selected.dbusName) {
                    currentIndex = i
                    break
                }
            }
        }
        var step = (delta === undefined || delta === 0) ? 1 : delta
        var nextIndex = ((currentIndex + step) % candidates.length + candidates.length) % candidates.length
        selectPlayer(candidates[nextIndex].dbusName)
    }

    function syncPosition() {
        syncLength()
        if (!available || !selected || selected.positionSupported === false) {
            position = 0
            return
        }
        var raw = selected.position
        var seconds = Number.isFinite(raw) && raw >= 0 ? raw : 0
        position = length > 0 ? Math.min(length, seconds) : seconds
    }

    function refreshTrack(player, changed) {
        revision++
        syncLength()
        if (selected !== player) return
        if (changed) position = 0
        // Metadata fields and the position baseline settle after track notifications.
        Qt.callLater(syncPosition)
    }

    function seekTo(seconds) {
        if (!canSeek || !selected || !Number.isFinite(seconds)) return
        var clamped = Math.max(0, Math.min(length, seconds))
        try {
            selected.position = clamped
            position = clamped
        } catch (e) {
            syncPosition()
        }
    }

    function acquirePosition() {
        _positionSubscribers++
        syncPosition()
    }

    function releasePosition() {
        _positionSubscribers = Math.max(0, _positionSubscribers - 1)
    }

    onSelectedChanged: { position = 0; syncLength(); syncPosition() }
    onAvailableChanged: { syncLength(); syncPosition() }
    onPlayingChanged: { syncLength(); syncPosition() }
    onRevisionChanged: syncLength()

    // Reading MprisPlayer.position computes elapsed time, including playback rate.
    property Timer positionTimer: Timer {
        interval: 1000
        repeat: true
        running: root.available && root.playing && root._positionSubscribers > 0
        onTriggered: root.syncPosition()
    }

    // Toggles playback state (play/pause) on the active media player.
    function togglePlaying() {
        if (selected && selected.canTogglePlaying) selected.togglePlaying()
    }

    // Triggers previous track action on the active media player.
    function previous() {
        if (selected && selected.canGoPrevious) selected.previous()
    }

    // Triggers next track action on the active media player.
    function next() {
        if (selected && selected.canGoNext) selected.next()
    }

    property Instantiator watcher: Instantiator {
        model: Mpris.players
        delegate: QtObject {
            id: playerWatcher
            required property var modelData
            property Connections connections: Connections {
                target: playerWatcher.modelData
                function onPlaybackStateChanged() { root.revision++ }
                ignoreUnknownSignals: true
                function onTrackChanged() { root.refreshTrack(playerWatcher.modelData, true) }
                function onPostTrackChanged() { root.refreshTrack(playerWatcher.modelData, false) }
                function onMetadataChanged() { root.refreshTrack(playerWatcher.modelData, false) }
                function onTrackTitleChanged() { root.refreshTrack(playerWatcher.modelData, true) }
                function onTrackArtistChanged() { root.revision++ }
                function onTrackAlbumChanged() { root.revision++ }
                function onTrackArtUrlChanged() { root.revision++ }
                function onCanTogglePlayingChanged() { root.revision++ }
                function onCanGoPreviousChanged() { root.revision++ }
                function onCanGoNextChanged() { root.revision++ }
                function onLengthChanged() { root.refreshTrack(playerWatcher.modelData, false) }
                function onLengthSupportedChanged() { root.refreshTrack(playerWatcher.modelData, false) }
                function onPositionSupportedChanged() { root.refreshTrack(playerWatcher.modelData, false) }
                function onCanSeekChanged() { root.revision++ }
                function onPositionChanged() {
                    root.revision++
                    if (root.selected === playerWatcher.modelData) root.syncPosition()
                }
            }
        }
    }
}
