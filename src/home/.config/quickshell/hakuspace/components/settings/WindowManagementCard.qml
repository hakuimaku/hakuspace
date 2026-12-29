pragma ComponentBehavior: Bound
import QtQuick
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"

Column {
    id: root
    objectName: "settings-window-management"
    property Item shortcutTarget: null
    property bool confirmDelete: false
    spacing: Theme.sectionGap
    Component.onCompleted: WindowModeSettings.acquire("settings-wm")
    Component.onDestruction: WindowModeSettings.release("settings-wm")

    SettingsSectionCard {
        id: hyprbarCard
        width: parent.width
        title: "Hyprbar"

        Text {
            width: parent.width
            text: "Adds familiar window titlebars (close, maximize, minimize buttons) for Floating mode."
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize - 1
            color: Theme.fgDescription
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
        }

        Text {
            width: parent.width
            text: {
                if (WindowModeSettings.progress) return WindowModeSettings.progress
                if (!WindowModeSettings.snapshot) return "Checking status…"
                if (WindowModeSettings.needsUpdate) return "Status: Update needed for your current Hyprland version"
                if (WindowModeSettings.prepared)
                    return "Status: Installed" + (WindowModeSettings.version ? " (" + WindowModeSettings.version + ")" : "") + " · Ready"
                if (WindowModeSettings.installed) return "Status: Installed · Needs update or reinstall"
                return "Status: Not installed"
            }
            color: WindowModeSettings.needsUpdate ? Theme.danger : Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
            font.weight: Font.Medium
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            Accessible.name: text
        }

        Flow {
            id: pluginActions
            width: parent.width
            spacing: Theme.spaceSm

            SettingsActionButton {
                id: installBtn
                objectName: "window-mode-install-plugin"
                settingsNavGroup: pluginActions
                visible: !WindowModeSettings.installed
                icon: UiCatalog.icons.add
                text: WindowModeSettings.action === "install" ? "Installing…" : "Install"
                width: Math.max(Theme.controlHeight * 2, implicitWidth + Theme.spaceMd)
                height: Theme.controlHeight
                selected: enabled
                enabled: WindowModeSettings.canInstall
                hoverScaleOnly: true
                hoverXScaleDelta: 0
                activeFocusOnTab: true
                Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                focused: activeFocus
                Keys.onReturnPressed: clicked()
                Keys.onSpacePressed: clicked()
                onClicked: {
                    root.confirmDelete = false
                    WindowModeSettings.installHyprbar()
                }
            }

            SettingsActionButton {
                id: updateBtn
                objectName: "window-mode-update-plugin"
                settingsNavGroup: pluginActions
                visible: WindowModeSettings.installed
                icon: UiCatalog.icons.refresh
                text: WindowModeSettings.action === "update" ? "Updating…"
                    : WindowModeSettings.needsUpdate ? "Update (Required)" : "Update"
                width: Math.max(Theme.controlHeight * 2, implicitWidth + Theme.spaceMd)
                height: Theme.controlHeight
                selected: WindowModeSettings.needsUpdate && enabled
                enabled: WindowModeSettings.canUpdate
                hoverScaleOnly: true
                hoverXScaleDelta: 0
                activeFocusOnTab: true
                Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                focused: activeFocus
                Keys.onReturnPressed: clicked()
                Keys.onSpacePressed: clicked()
                onClicked: {
                    root.confirmDelete = false
                    WindowModeSettings.updateHyprbar()
                }
            }

            SettingsActionButton {
                id: deleteBtn
                objectName: "window-mode-delete-plugin"
                settingsNavGroup: pluginActions
                visible: WindowModeSettings.installed || WindowModeSettings.effective === "floating" || WindowModeSettings.recoverable
                icon: UiCatalog.icons.trash
                text: WindowModeSettings.action === "delete" ? "Removing…"
                    : root.confirmDelete ? "Confirm delete" : "Delete"
                variant: root.confirmDelete ? "danger" : "tonal"
                idleColor: variant === "danger" ? Theme.dangerFill : Theme.surfaceQuiet
                width: Math.max(Theme.controlHeight * 2, implicitWidth + Theme.spaceMd)
                height: Theme.controlHeight
                enabled: WindowModeSettings.canDeleteHyprbar
                hoverScaleOnly: true
                hoverXScaleDelta: 0
                activeFocusOnTab: true
                Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                focused: activeFocus
                Keys.onReturnPressed: clicked()
                Keys.onSpacePressed: clicked()
                onClicked: {
                    if (root.confirmDelete) WindowModeSettings.deleteHyprbar()
                    root.confirmDelete = !root.confirmDelete
                }
            }

            SettingsActionButton {
                id: repairBtn
                objectName: "window-mode-recover"
                settingsNavGroup: pluginActions
                visible: WindowModeSettings.recoverable
                icon: UiCatalog.icons.refresh
                text: WindowModeSettings.action === "recover" ? "Repairing…" : "Repair"
                width: Math.max(Theme.controlHeight * 2, implicitWidth + Theme.spaceMd)
                height: Theme.controlHeight
                selected: enabled
                enabled: WindowModeSettings.canRecover
                hoverScaleOnly: true
                hoverXScaleDelta: 0
                activeFocusOnTab: true
                Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                focused: activeFocus
                Keys.onReturnPressed: clicked()
                Keys.onSpacePressed: clicked()
                onClicked: {
                    root.confirmDelete = false
                    WindowModeSettings.submit("recover")
                }
            }
        }

        Text {
            width: parent.width
            visible: !!text
            text: {
                if (root.confirmDelete)
                    return "This will switch back to Tiling, unload Hyprbar, and delete all its files. You can reinstall anytime."
                if (WindowModeSettings.actionError) return WindowModeSettings.actionError
                if (WindowModeSettings.readError) return WindowModeSettings.readError
                if (WindowModeSettings.actionNotice) return WindowModeSettings.actionNotice
                if (WindowModeSettings.reason && !["manifest_unavailable", "artifact_missing", "abi_mismatch"].includes(WindowModeSettings.reason))
                    return WindowModeSettings.statusMessage
                if (!WindowModeSettings.installed && WindowModeSettings.snapshot && !WindowModeSettings.busy)
                    return "Click Install to automatically download and set up Hyprbar."
                return ""
            }
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize - 1
            color: root.confirmDelete || WindowModeSettings.actionError || WindowModeSettings.readError
                ? Theme.danger : Theme.fgDescription
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
        }
    }

    SettingsSectionCard {
        id: modeCard
        width: parent.width
        title: "Window Mode"

        Text {
            width: parent.width
            text: "Tiling arranges windows automatically. Floating lets you move and resize windows freely with titlebars."
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize - 1
            color: Theme.fgDescription
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
        }

        SettingsSegmentedControl {
            id: modeControl
            objectName: "window-mode-selector"
            width: parent.width
            options: [
                {value: "tiling", label: "Tiling"},
                {value: "floating", label: "Floating"}
            ]
            value: WindowModeSettings.displayedMode === "floating" ? "floating" : "tiling"
            enabled: WindowModeSettings.canTiling || WindowModeSettings.canFloating
            shortcutTarget: root.shortcutTarget
            onChosen: value => {
                root.confirmDelete = false
                WindowModeSettings.submit(value)
            }
        }

        Text {
            width: parent.width
            visible: !WindowModeSettings.prepared && !!WindowModeSettings.snapshot && !WindowModeSettings.busy
            text: WindowModeSettings.needsUpdate
                ? "Click Update above to rebuild Hyprbar and re-enable Floating mode."
                : "Install Hyprbar above to unlock Floating mode."
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize - 1
            color: Theme.fgDescription
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
        }

        Row {
            id: hyprbarToggleRow
            width: parent.width
            visible: WindowModeSettings.installed
            spacing: Theme.spaceSm
            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, parent.width - hyprbarToggle.width - parent.spacing)
                spacing: Theme.spaceXs
                Text {
                    width: parent.width
                    text: "Show titlebars"
                    color: Theme.fg
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize
                    font.weight: Font.Medium
                    wrapMode: Text.Wrap
                }
                Text {
                    width: parent.width
                    text: WindowModeSettings.effective !== "floating"
                        ? "Switch to Floating mode to toggle titlebars. Tip: Press SUPER + SHIFT + W anytime to hide or show titlebars."
                        : "Show or hide window titlebars. Tip: Press SUPER + SHIFT + W anytime to quickly toggle."
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 1
                    color: Theme.fgDescription
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                }
            }
            SettingsSwitch {
                id: hyprbarToggle
                objectName: "window-mode-hyprbar-toggle"
                anchors.verticalCenter: parent.verticalCenter
                Accessible.name: "Show titlebars"
                checked: WindowModeSettings.barsEnabled
                enabled: WindowModeSettings.canToggleBars
                shortcutTarget: root.shortcutTarget
                onToggled: value => {
                    root.confirmDelete = false
                    WindowModeSettings.setBarsVisible(value)
                }
            }
        }
    }
}
