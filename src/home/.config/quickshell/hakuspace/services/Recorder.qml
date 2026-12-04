pragma Singleton
import QtQuick
import Quickshell.Io

QtObject {
    id: root
    property bool isRecording: false
    property string recordTime: ""

    property bool _pidPresent: false
    property bool _pidInitialized: false
    property string _rawTime: ""

    function _sync(fromPid) {
        var nextRecording = root._pidPresent
        var changed = fromPid && root._pidInitialized && root.isRecording !== nextRecording
        root.isRecording = nextRecording
        root.recordTime = nextRecording ? root._rawTime : ""
        if (fromPid) root._pidInitialized = true
        if (changed) SoundEffects.play(nextRecording ? "recorder.start" : "recorder.stop")
    }

    // record_ctl.sh creates /tmp/recording_pid, updates /tmp/recording_time every second, and removes both on stop.
    property FileView pidFile: FileView {
        path: "/tmp/recording_pid"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onTextChanged: {
            root._pidPresent = text().trim().length > 0
            root._sync(true)
        }
        onLoadFailed: {
            root._pidPresent = false
            root._sync(true)
        }
    }

    property FileView timeFile: FileView {
        path: "/tmp/recording_time"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onTextChanged: {
            var value = text().trim()
            if (value.length > 0 || !root._pidPresent) {
                root._rawTime = value
                root._sync(false)
            }
        }
        onLoadFailed: {
            root._rawTime = ""
            root._sync(false)
        }
    }
}
