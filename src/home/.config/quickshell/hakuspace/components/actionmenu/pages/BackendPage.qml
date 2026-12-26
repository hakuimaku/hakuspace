import QtQuick
import QtQuick.Layouts
import Quickshell
import "../../../services"
import "../../../config/UiCatalog.js" as UiCatalog
import ".." as ActionMenu
import "../../ui" as UI

ActionMenu.ActionMenuPage {
    id: root

    title: "Shell Backend"
    subtitle: "Current: " + (currentBackend === "hikai" ? "Hikai" : "Classic")
    icon: UiCatalog.icons.backend
    geometryProfile: (degraded || advisory) ? "exitReport" : "option"

    readonly property var backends: UiCatalog.actionMenuShellBackends
    readonly property string currentBackend: AppState.shellBackend
    readonly property bool degraded: ShellHealth.degraded
    readonly property bool advisory: ShellHealth.hasAdvisory
    readonly property var issues: ShellHealth.issues
    property int selectedIndex: 0
    property bool switchingBackend: false

    function syncSelectedIndex() {
        var preferredId = (degraded || advisory) ? "classic" : currentBackend;
        for (var i = 0; i < backends.length; i++) {
            if (backends[i].id === preferredId) {
                selectedIndex = i;
                break;
            }
        }
    }

    Component.onCompleted: syncSelectedIndex()
    onDegradedChanged: syncSelectedIndex()
    onAdvisoryChanged: syncSelectedIndex()

    function activateBackend(backendId) {
        if (!backendId || ShellActions.backendBusy) return;
        if (backendId === root.currentBackend) {
            root.requestClose();
            return;
        }
        root.switchingBackend = ShellActions.switchBackend(backendId);
    }

    Connections {
        target: ShellActions
        function onBackendFinished(success) {
            if (!root.switchingBackend) return;
            root.switchingBackend = false;
            if (success) root.requestClose();
        }
    }

    function activateIndex(idx) {
        if (idx < 0 || idx >= backends.length) return;
        activateBackend(backends[idx].id);
    }

    function activateCurrent() {
        activateIndex(root.selectedIndex);
    }

    onScrollPrevious: {
        if (backends.length > 0) {
            root.selectedIndex = Math.max(0, root.selectedIndex - 1);
        }
    }

    onScrollNext: {
        if (backends.length > 0) {
            root.selectedIndex = Math.min(backends.length - 1, root.selectedIndex + 1);
        }
    }

    onSelectedIndexChanged: {
        var it = (backendsRepeater.count > root.selectedIndex && root.selectedIndex >= 0)
            ? backendsRepeater.itemAt(root.selectedIndex)
            : null;
        if (it) selectionPill.targetItem = it;
    }

    Keys.onUpPressed: event => {
        if (backends.length > 0) {
            root.selectedIndex = Math.max(0, root.selectedIndex - 1);
            event.accepted = true;
        }
    }

    Keys.onDownPressed: event => {
        if (backends.length > 0) {
            root.selectedIndex = Math.min(backends.length - 1, root.selectedIndex + 1);
            event.accepted = true;
        }
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Home && backends.length > 0) {
            root.selectedIndex = 0;
            event.accepted = true;
        } else if (event.key === Qt.Key_End && backends.length > 0) {
            root.selectedIndex = backends.length - 1;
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

        Text {
            Layout.fillWidth: true
            visible: ShellActions.backendBusy || !!ShellActions.backendError
            text: ShellActions.backendBusy ? "Switching backend…" : ShellActions.backendError
            textFormat: Text.PlainText
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSm
            color: ShellActions.backendBusy ? Theme.fgMuted : Theme.danger
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
        }

        UI.Banner {
            id: healthBanner
            objectName: "backendHealthBanner"
            visible: root.degraded
            Layout.fillWidth: true
            tone: "danger"
            variant: "card"
            emphasized: true
            clickable: true
            icon: UiCatalog.icons.bug
            title: "Hikai degraded mode (" + root.issues.length + " issue" + (root.issues.length === 1 ? "" : "s") + ")"
            message: "Recommended: switch back to Classic mode until these errors are resolved.\n"
                + (copied ? "Copied log path: " : "Click box to copy log path: ")
                + ShellHealth.logPath
            actionText: "Retry"

            property bool copied: false

            Timer {
                id: copiedTimer
                interval: 1800
                onTriggered: healthBanner.copied = false
            }

            onActionClicked: ShellHealth.retryNow()
            onClicked: {
                Quickshell.execDetached(["wl-copy", "--", ShellHealth.logPath]);
                healthBanner.copied = true;
                copiedTimer.restart();
            }

            Flickable {
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(contentHeight, 136)
                contentWidth: width
                contentHeight: issueList.implicitHeight
                clip: true
                interactive: contentHeight > height
                boundsBehavior: Flickable.StopAtBounds

                ColumnLayout {
                    id: issueList
                    width: parent.width
                    spacing: Theme.spaceXs

                    Repeater {
                        model: root.issues
                        delegate: ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            Text {
                                Layout.fillWidth: true
                                text: "• " + modelData.label
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMd
                                font.weight: Font.Bold
                                color: healthBanner.foregroundColor
                                elide: Text.ElideRight
                            }

                            Text {
                                Layout.fillWidth: true
                                Layout.leftMargin: Theme.spaceMd
                                text: modelData.detail
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSm
                                color: healthBanner.mutedForegroundColor
                                wrapMode: Text.Wrap
                            }
                        }
                    }
                }
            }
        }

        UI.Banner {
            id: advisoryBanner
            objectName: "backendAdvisoryBanner"
            visible: root.advisory && !root.degraded
            Layout.fillWidth: true
            tone: "warning"
            variant: "card"
            emphasized: true
            icon: UiCatalog.icons.warning
            title: ShellHealth.advisoryTitle
            message: ShellHealth.advisoryDetail
        }

        Repeater {
            id: backendsRepeater
            model: root.backends
            delegate: ActionMenu.ActionMenuButton {
                id: btn
                readonly property bool isRecommendedFallback: (root.degraded || root.advisory) && modelData.id === "classic" && root.currentBackend !== "classic"
                readonly property bool isNotRecommended: root.advisory && modelData.id === "hikai"
                Layout.fillWidth: true
                icon: modelData.icon
                label: modelData.label
                secondaryText: isRecommendedFallback
                    ? (root.degraded ? "Recommended fallback" : "Recommended on LabWC")
                    : (isNotRecommended ? "Limited support on LabWC · Not recommended" : modelData.secondary)
                badge: modelData.id === root.currentBackend ? "Active" : (isRecommendedFallback ? "Recommended" : "")
                badgeColor: isRecommendedFallback ? Theme.warning : Theme.accent
                selected: root.selectedIndex === index
                focused: selected

                Component.onCompleted: {
                    if (selected) selectionPill.targetItem = this;
                }

                onSelectedChanged: {
                    if (selected) selectionPill.targetItem = this;
                }

                onPointerSelected: {
                    if (hovered) root.selectedIndex = index;
                }

                onClicked: {
                    root.selectedIndex = index;
                    root.activateBackend(modelData.id);
                }
            }
        }

        Item {
            Layout.fillHeight: true
        }
    }
}
