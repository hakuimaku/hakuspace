pragma Singleton
import QtQuick
import Quickshell

QtObject {
    id: root

    readonly property SystemClock _clock: SystemClock { precision: ShellSettingsStore.clockSeconds ? SystemClock.Seconds : SystemClock.Minutes }
    readonly property var date: _clock.date
}
