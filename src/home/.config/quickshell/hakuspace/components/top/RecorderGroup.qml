import QtQuick
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"
import ".."

TopModule {
    id: root
    
    // Recording state remains visible without a width-changing time label.
    property bool compact: false
    property bool isRecording: Recorder.isRecording
    property string recordTime: Recorder.recordTime
    
    icon: isRecording ? UiCatalog.icons.recordStop : UiCatalog.icons.video
    text: (!compact && isRecording && recordTime !== "") ? " " + recordTime + " " : ""
    tooltip: Recorder.actionError || (Recorder.actionBusy ? "Updating screen recorder…"
        : isRecording ? "Recording Time: " + recordTime : "Screen Recorder")
    
    borderWidth: 0
    isAccent: isRecording
    blink: isRecording
    blinkDuration: 500
    
    onClicked: Recorder.toggleOrStop()
}
