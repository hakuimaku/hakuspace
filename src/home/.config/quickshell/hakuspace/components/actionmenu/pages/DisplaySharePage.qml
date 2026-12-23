import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../../../services"
import "../../../config/UiCatalog.js" as UiCatalog
import ".." as ActionMenu

ActionMenu.ActionMenuPage {
    id: root

    title: "Screen Share"
    icon: UiCatalog.icons.display
    geometryProfile: "option"

    property bool loading: true
    property string rawOutput: ""
    property string wmDisplay: WM.displayName
    property bool connected: false
    property bool wlMirrorAvailable: false
    property string duplicateMethod: "wl-mirror"
    property string connectedSummary: "Detecting connected displays..."
    property string errorText: ""
    property int selectedIndex: -1

    property var modes: UiCatalog.actionMenuDisplayShareModes.map(function(item) {
        return {
            id: item.id,
            icon: item.icon,
            label: item.label,
            secondary: item.secondary,
            available: false,
            active: false,
            method: "native",
            reason: ""
        };
    })

    readonly property string helperNote: {
        if (loading) return "";
        if (errorText.length > 0) return errorText;
        if (!connected) return "Connect a wired display to enable Duplicate, Extend, or Second Screen Only.";
        if (duplicateMethod === "wl-mirror" && !wlMirrorAvailable) {
            return "Duplicate requires wl-mirror (not installed).";
        }
        return "";
    }

    function firstAvailableIndex() {
        for (var i = 0; i < modes.length; i++) {
            if (modes[i].available) return i;
        }
        return -1;
    }

    function lastAvailableIndex() {
        for (var i = modes.length - 1; i >= 0; i--) {
            if (modes[i].available) return i;
        }
        return -1;
    }

    function resolveInitialSelection() {
        for (var i = 0; i < modes.length; i++) {
            if (modes[i].available && modes[i].active) return i;
        }
        return firstAvailableIndex();
    }

    function stepSelection(delta) {
        if (modes.length === 0) return;
        var idx = root.selectedIndex;
        if (idx < 0 || idx >= modes.length) {
            root.selectedIndex = delta >= 0 ? firstAvailableIndex() : lastAvailableIndex();
            return;
        }
        for (var step = 1; step <= modes.length; step++) {
            var candidate = idx + delta * step;
            if (candidate < 0 || candidate >= modes.length) break;
            if (modes[candidate].available) {
                root.selectedIndex = candidate;
                return;
            }
        }
    }

    function syncSelectionPill() {
        if (root.selectedIndex >= 0 && root.selectedIndex < modesRepeater.count) {
            var it = modesRepeater.itemAt(root.selectedIndex);
            if (it) {
                selectionPill.targetItem = it;
                return;
            }
        }
        selectionPill.targetItem = null;
    }

    function reloadStatus() {
        if (statusProc.running) return;
        root.rawOutput = "";
        root.loading = true;
        statusProc.running = true;
    }

    function activateIndex(idx) {
        if (idx < 0 || idx >= modes.length) return;
        var mode = modes[idx];
        if (!mode || !mode.available) return;
        Quickshell.execDetached([Env.binDir + "/display_share_ctl.py", "apply", mode.id, "--notify"]);
        root.requestClose();
    }

    function activateCurrent() {
        activateIndex(root.selectedIndex);
    }

    Process {
        id: statusProc
        command: [Env.binDir + "/display_share_ctl.py", "status", "--json"]
        running: true
        stdout: SplitParser {
            splitMarker: ""
            onRead: data => {
                root.rawOutput += data;
            }
        }
        onExited: (exitCode, exitStatus) => {
            root.loading = false;
            try {
                var parsed = JSON.parse(root.rawOutput.trim());
                if (parsed && typeof parsed === "object") {
                    if (parsed.wmDisplay) root.wmDisplay = parsed.wmDisplay;
                    root.connected = Boolean(parsed.connected);
                    root.wlMirrorAvailable = Boolean(parsed.wlMirrorAvailable);
                    root.duplicateMethod = parsed.duplicateMethod || "wl-mirror";
                    root.connectedSummary = parsed.connectedSummary || "No display outputs detected";
                    root.errorText = parsed.error || "";
                    if (Array.isArray(parsed.modes) && parsed.modes.length > 0) {
                        root.modes = parsed.modes;
                    }
                    root.selectedIndex = root.resolveInitialSelection();
                    Qt.callLater(root.syncSelectionPill);
                    return;
                }
            } catch (e) {
            }
            root.connected = false;
            root.connectedSummary = "Failed to inspect display outputs";
            root.errorText = "Display controller returned invalid status output";
            root.selectedIndex = -1;
            Qt.callLater(root.syncSelectionPill);
        }
    }

    onVisibleChanged: {
        if (visible && !loading) {
            reloadStatus();
        }
    }

    onScrollPrevious: stepSelection(-1)
    onScrollNext: stepSelection(1)

    onSelectedIndexChanged: syncSelectionPill()

    Keys.onUpPressed: event => {
        stepSelection(-1);
        event.accepted = true;
    }

    Keys.onDownPressed: event => {
        stepSelection(1);
        event.accepted = true;
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Home) {
            root.selectedIndex = firstAvailableIndex();
            event.accepted = true;
        } else if (event.key === Qt.Key_End) {
            root.selectedIndex = lastAvailableIndex();
            event.accepted = true;
        }
    }

    Keys.onReturnPressed: event => {
        activateCurrent();
        event.accepted = true;
    }

    Keys.onEnterPressed: event => {
        activateCurrent();
        event.accepted = true;
    }

    ActionMenu.ActionMenuSelectionPill {
        id: selectionPill
        z: 0
    }

    ColumnLayout {
        id: listCol
        z: 1
        anchors.fill: parent
        spacing: Theme.actionLayerListSpacing

        Rectangle {
            id: statusCard
            Layout.fillWidth: true
            implicitHeight: statusCol.implicitHeight + Theme.cardPadding * 2
            radius: Theme.radius
            color: Qt.alpha(Theme.overlayInk, 0.05)
            border.width: 1
            border.color: Qt.alpha(Theme.overlayInk, 0.08)

            ColumnLayout {
                id: statusCol
                anchors.fill: parent
                anchors.margins: Theme.cardPadding
                spacing: Theme.spaceXs

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spaceSm

                    Text {
                        text: root.connected ? UiCatalog.icons.display : UiCatalog.icons.laptop
                        font.family: Theme.iconFontFamily
                        font.pixelSize: Theme.fontSize + 3
                        color: root.connected ? Theme.accent : Theme.fgMuted
                        verticalAlignment: Text.AlignVCenter
                    }

                    Text {
                        Layout.fillWidth: true
                        text: root.connectedSummary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize
                        font.weight: Font.DemiBold
                        color: Theme.fg
                        elide: Text.ElideRight
                        verticalAlignment: Text.AlignVCenter
                    }

                    Rectangle {
                        implicitWidth: wmLabel.implicitWidth + Theme.spaceMd * 2
                        implicitHeight: Math.max(20, Theme.fontSize * 1.5)
                        radius: Math.max(4, Math.round(Theme.radius * 0.5))
                        color: Qt.alpha(Theme.accent, 0.16)

                        Text {
                            id: wmLabel
                            anchors.centerIn: parent
                            text: root.wmDisplay
                            font.family: Theme.fontFamily
                            font.pixelSize: Math.max(10, Theme.fontSize - 2)
                            font.weight: Font.DemiBold
                            color: Theme.accent
                        }
                    }
                }

                Text {
                    visible: root.helperNote.length > 0
                    Layout.fillWidth: true
                    text: root.helperNote
                    font.family: Theme.fontFamily
                    font.pixelSize: Math.max(10, Theme.fontSize - 1)
                    color: root.errorText.length > 0 ? Theme.danger : Theme.fgMuted
                    wrapMode: Text.Wrap
                }
            }
        }

        Repeater {
            id: modesRepeater
            model: root.modes
            delegate: ActionMenu.ActionMenuButton {
                id: btn
                Layout.fillWidth: true
                enabled: modelData.available === true
                icon: modelData.icon || ""
                label: modelData.label || ""
                secondaryText: modelData.secondary || ""
                badge: modelData.active ? "Active" : (!modelData.available ? "Unavailable" : "")
                badgeColor: modelData.active ? Theme.accent : Theme.fgMuted
                selected: root.selectedIndex === index && modelData.available === true
                focused: selected

                Component.onCompleted: {
                    if (selected) selectionPill.targetItem = this;
                }

                onSelectedChanged: {
                    if (selected) selectionPill.targetItem = this;
                }

                onPointerSelected: {
                    if (hovered && modelData.available === true) {
                        root.selectedIndex = index;
                    }
                }

                onClicked: {
                    if (modelData.available === true) {
                        root.selectedIndex = index;
                        root.activateIndex(index);
                    }
                }
            }
        }

        Item {
            Layout.fillHeight: true
        }
    }
}
