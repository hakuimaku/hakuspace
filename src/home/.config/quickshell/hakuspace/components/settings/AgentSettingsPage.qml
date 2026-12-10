import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import Quickshell
import "../../services"
import "../../config/SettingsCatalog.js" as Catalog

SettingsCategoryPage {
    id: root
    category: "Agent"
    excludedGroups: ["Repository", "LLM Storage"]

    Component.onCompleted: {
        if (!AgentSettingsStore.anyBusy) AgentSettingsStore.reload()
    }

    leadingContent: Component {
        Column {
            id: customColumn
            width: parent ? parent.width : 0
            spacing: Theme.sectionGap
            readonly property string settingsNavSection: "Repository"

            readonly property string savedRepoPath: AgentSettingsStore.savedValues.repo.repoPath || "~/.local/share/hakuspace/tensey"
            property string repoDraft: savedRepoPath
            readonly property string savedStorageDir: String(SettingsCoordinator.read("agent.env.storageDir") || "")
            property string storageDraft: savedStorageDir
            readonly property string savedLlamaServer: String(SettingsCoordinator.read("agent.env.llamaServer") || "")
            property string serverDraft: savedLlamaServer

            readonly property bool repoDraftChanged: repoDraft.trim().length > 0
                && Catalog.folderPath(repoDraft.trim(), Quickshell.env("HOME")) !== Catalog.folderPath(savedRepoPath, Quickshell.env("HOME"))
            readonly property bool repoControlsLocked: !AgentSettingsStore.ready || AgentSettingsStore.anyBusy || AgentService.busy

            Connections {
                target: AgentSettingsStore
                function onSavedValuesChanged() {
                    customColumn.repoDraft = customColumn.savedRepoPath
                    customColumn.storageDraft = customColumn.savedStorageDir
                    customColumn.serverDraft = customColumn.savedLlamaServer
                }
            }

            function reveal(id) {
                if (id === "agent.repo.repoPath") {
                    repoField.forceActiveFocus()
                    return repoCard
                }
                if (id === "agent.env.storageDir") {
                    storageField.forceActiveFocus()
                    return storageCard
                }
                if (id === "agent.env.llamaServer") {
                    serverField.forceActiveFocus()
                    return storageCard
                }
                return null
            }

            function commitStorage(nextPath) {
                var clean = String(nextPath || "").trim()
                storageDraft = clean
                SettingsCoordinator.set("agent.env.storageDir", clean, false)
            }

            function commitLlamaServer(nextPath) {
                var clean = String(nextPath || "").trim()
                serverDraft = clean
                SettingsCoordinator.set("agent.env.llamaServer", clean, false)
            }

            SettingsSectionCard {
                id: repoCard
                width: parent.width
                title: "Repository"
                highlighted: root.highlightedId === "agent.repo.repoPath"

                Text {
                    width: parent.width
                    text: "Isolated Tensey repository managed by HakuSpace (default ~/.local/share/hakuspace/tensey). Moving this path safely relocates the cloned repo with lock and active-process checks."
                    color: Theme.fgDescription
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 1
                    wrapMode: Text.Wrap
                }

                Row {
                    width: parent.width
                    spacing: Theme.spaceSm

                    Rectangle {
                        width: 8
                        height: 8
                        radius: 4
                        anchors.verticalCenter: parent.verticalCenter
                        color: AgentSettingsStore.repoError ? Theme.danger
                            : AgentSettingsStore.repoBusy ? Theme.accent
                            : AgentSettingsStore.repoStatus.installed ? Theme.accent
                            : Theme.warning
                    }

                    Text {
                        width: Math.max(0, parent.width - 16)
                        wrapMode: Text.Wrap
                        color: Theme.fg
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                        text: {
                            var r = AgentSettingsStore.repoStatus
                            if (AgentSettingsStore.repoBusy) return AgentSettingsStore.repoMessage || "Working on repository…"
                            if (r.installed) {
                                var ver = r.branch ? (r.branch + (r.commit ? " @ " + r.commit : "")) : "local copy"
                                return "Installed (" + ver + ") · " + r.displayPath
                            }
                            return "Not cloned yet · Target: " + (r.displayPath || "~/.local/share/hakuspace/tensey")
                        }
                    }
                }

                Row {
                    width: parent.width
                    spacing: Theme.spaceSm

                    TextField {
                        id: repoField
                        ContextMenu.menu: null
                        property bool settingsNavItem: true
                        property string settingsNavRole: "input"
                        verticalAlignment: TextInput.AlignVCenter
                        leftPadding: Theme.spaceLg
                        rightPadding: Theme.spaceLg
                        topPadding: Theme.spaceSm
                        bottomPadding: Theme.spaceSm
                        width: Math.max(0, parent.width - repoBrowse.width - parent.spacing)
                        height: Theme.comfortableControlHeight
                        enabled: !customColumn.repoControlsLocked
                        text: customColumn.repoDraft
                        placeholderText: "~/.local/share/hakuspace/tensey"
                        placeholderTextColor: Theme.fgDim
                        color: Theme.fg
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                        selectByMouse: true
                        Accessible.name: "Tensey repository path"
                        Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                        background: Rectangle {
                            radius: Theme.radius
                            color: Theme.hoverMuted
                            border.width: repoField.activeFocus ? 1 : 0
                            border.color: Theme.accent
                        }
                        onTextEdited: customColumn.repoDraft = text
                    }

                    SettingsActionButton {
                        id: repoBrowse
                        width: 100
                        height: Theme.comfortableControlHeight
                        text: "󰉋 Browse"
                        enabled: !customColumn.repoControlsLocked
                        activeFocusOnTab: true
                        focused: activeFocus
                        Accessible.name: "Browse Tensey repository folder"
                        onClicked: {
                            repoFolderDialog.lease = UiState.beginNativeDialog("settings")
                            repoFolderDialog.open()
                        }
                        Keys.onReturnPressed: clicked()
                        Keys.onSpacePressed: clicked()
                    }
                }

                Flow {
                    width: parent.width
                    spacing: Theme.spaceSm

                    SettingsActionButton {
                        height: Theme.comfortableControlHeight
                        width: 132
                        text: AgentSettingsStore.repoStatus.installed ? "Move Repo" : "Save Path"
                        selected: customColumn.repoDraftChanged
                        enabled: customColumn.repoDraftChanged && !customColumn.repoControlsLocked
                        activeFocusOnTab: true
                        focused: activeFocus
                        onClicked: AgentSettingsStore.moveRepo(customColumn.repoDraft.trim())
                        Keys.onReturnPressed: clicked()
                        Keys.onSpacePressed: clicked()
                    }

                    SettingsActionButton {
                        height: Theme.comfortableControlHeight
                        width: 132
                        text: AgentSettingsStore.repoStatus.installed ? "Update Repo" : "Clone Repo"
                        enabled: !customColumn.repoControlsLocked
                            && (!AgentSettingsStore.repoStatus.installed || AgentSettingsStore.repoStatus.isGitRepo)
                        activeFocusOnTab: true
                        focused: activeFocus
                        onClicked: {
                            if (AgentSettingsStore.repoStatus.installed) AgentSettingsStore.updateRepo()
                            else AgentSettingsStore.cloneRepo()
                        }
                        Keys.onReturnPressed: clicked()
                        Keys.onSpacePressed: clicked()
                    }

                    SettingsActionButton {
                        height: Theme.comfortableControlHeight
                        width: 124
                        text: "Default Path"
                        enabled: !customColumn.repoControlsLocked
                            && Catalog.folderPath(customColumn.repoDraft.trim(), Quickshell.env("HOME"))
                                !== Catalog.folderPath("~/.local/share/hakuspace/tensey", Quickshell.env("HOME"))
                        activeFocusOnTab: true
                        focused: activeFocus
                        onClicked: customColumn.repoDraft = "~/.local/share/hakuspace/tensey"
                        Keys.onReturnPressed: clicked()
                        Keys.onSpacePressed: clicked()
                    }
                }

                Text {
                    width: parent.width
                    visible: !!text
                    wrapMode: Text.Wrap
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 2
                    color: AgentSettingsStore.repoError ? Theme.danger
                        : AgentService.busy ? Theme.warning
                        : AgentSettingsStore.repoStatus.warning ? Theme.warning
                        : Theme.fgDescription
                    text: AgentSettingsStore.repoError
                        || (AgentService.busy ? "Agent is currently busy; repository actions are temporarily locked." : "")
                        || AgentSettingsStore.repoMessage
                        || AgentSettingsStore.repoStatus.warning
                        || ""
                }
            }

            SettingsSectionCard {
                id: storageCard
                width: parent.width
                title: "LLM Storage"
                highlighted: root.highlightedId === "agent.env.storageDir" || root.highlightedId === "agent.env.llamaServer"

                Column {
                    width: parent.width
                    spacing: Theme.spaceSm

                    Text {
                        width: parent.width
                        text: "LLM storage path"
                        color: Theme.fg
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize + 1
                        font.weight: Font.DemiBold
                        wrapMode: Text.Wrap
                    }

                    Text {
                        width: parent.width
                        text: "Source directory for GGUF models and llama.cpp (TENSEY_STORAGE_DIR in ~/.config/tensey/.env). Files are never moved when changing this path; leave empty to use Tensey's default."
                        color: Theme.fgDescription
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                        wrapMode: Text.Wrap
                    }

                    Row {
                        width: parent.width
                        spacing: Theme.spaceSm

                        TextField {
                            id: storageField
                            ContextMenu.menu: null
                            property bool settingsNavItem: true
                            property string settingsNavRole: "input"
                            verticalAlignment: TextInput.AlignVCenter
                            leftPadding: Theme.spaceLg
                            rightPadding: Theme.spaceLg
                            topPadding: Theme.spaceSm
                            bottomPadding: Theme.spaceSm
                            width: Math.max(0, parent.width - storageBrowse.width - storageDefault.width - parent.spacing * 2)
                            height: Theme.comfortableControlHeight
                            enabled: AgentSettingsStore.ready && !AgentSettingsStore.loading
                            text: customColumn.storageDraft
                            placeholderText: "Tensey default (" + (AgentSettingsStore.storageStatus.displayPath || "~/.local/share/tensey") + ")"
                            placeholderTextColor: Theme.fgDim
                            color: Theme.fg
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 1
                            selectByMouse: true
                            Accessible.name: "LLM storage path"
                            Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                            background: Rectangle {
                                radius: Theme.radius
                                color: Theme.hoverMuted
                                border.width: storageField.activeFocus ? 1 : 0
                                border.color: Theme.accent
                            }
                            onTextEdited: customColumn.storageDraft = text
                            onEditingFinished: customColumn.commitStorage(text)
                        }

                        SettingsActionButton {
                            id: storageBrowse
                            width: 100
                            height: Theme.comfortableControlHeight
                            text: "󰉋 Browse"
                            enabled: AgentSettingsStore.ready && !AgentSettingsStore.loading
                            activeFocusOnTab: true
                            focused: activeFocus
                            Accessible.name: "Browse LLM storage folder"
                            onClicked: {
                                storageFolderDialog.lease = UiState.beginNativeDialog("settings")
                                storageFolderDialog.open()
                            }
                            Keys.onReturnPressed: clicked()
                            Keys.onSpacePressed: clicked()
                        }

                        SettingsActionButton {
                            id: storageDefault
                            width: 96
                            height: Theme.comfortableControlHeight
                            text: "Default"
                            enabled: AgentSettingsStore.ready && !AgentSettingsStore.loading && customColumn.storageDraft.trim().length > 0
                            activeFocusOnTab: true
                            focused: activeFocus
                            Accessible.name: "Reset LLM storage path to Tensey default"
                            onClicked: customColumn.commitStorage("")
                            Keys.onReturnPressed: clicked()
                            Keys.onSpacePressed: clicked()
                        }
                    }

                    Rectangle {
                        width: parent.width
                        height: storageBannerText.implicitHeight + Theme.spaceMd * 2
                        radius: Theme.radius
                        visible: AgentSettingsStore.ready
                        readonly property string sev: AgentSettingsStore.storageStatus.severity || "ok"
                        color: sev === "error" ? Qt.alpha(Theme.danger, 0.14)
                            : sev === "warning" ? Qt.alpha(Theme.warning, 0.14)
                            : Qt.alpha(Theme.hoverMuted, 0.5)
                        border.width: sev === "ok" ? 0 : 1
                        border.color: sev === "error" ? Theme.danger : Theme.warning

                        Text {
                            id: storageBannerText
                            x: Theme.spaceMd
                            y: Theme.spaceMd
                            width: Math.max(0, parent.width - Theme.spaceMd * 2)
                            wrapMode: Text.Wrap
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 2
                            color: parent.sev === "error" ? Theme.danger
                                : parent.sev === "warning" ? Theme.warning
                                : Theme.fgDescription
                            text: {
                                var st = AgentSettingsStore.storageStatus
                                if (st.warning) return (parent.sev === "error" ? "⚠ " : "• ") + st.warning
                                var found = Array.isArray(st.modelsFound) && st.modelsFound.length
                                    ? st.modelsFound.join(", ")
                                    : "none"
                                return "Active path: " + st.displayPath + " · Models found: " + found + (st.llamaServerExists ? " · llama-server ready" : "")
                            }
                        }
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 1
                    color: Theme.hoverMuted
                }

                Column {
                    width: parent.width
                    spacing: Theme.spaceSm

                    Text {
                        width: parent.width
                        text: "llama-server binary path"
                        color: Theme.fg
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize + 1
                        font.weight: Font.DemiBold
                        wrapMode: Text.Wrap
                    }

                    Text {
                        width: parent.width
                        text: "Optional explicit path to llama-server (TENSEY_LLAMA_SERVER). Leave empty to auto-detect inside LLM storage or PATH."
                        color: Theme.fgDescription
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 1
                        wrapMode: Text.Wrap
                    }

                    Row {
                        width: parent.width
                        spacing: Theme.spaceSm

                        TextField {
                            id: serverField
                            ContextMenu.menu: null
                            property bool settingsNavItem: true
                            property string settingsNavRole: "input"
                            verticalAlignment: TextInput.AlignVCenter
                            leftPadding: Theme.spaceLg
                            rightPadding: Theme.spaceLg
                            topPadding: Theme.spaceSm
                            bottomPadding: Theme.spaceSm
                            width: Math.max(0, parent.width - serverAuto.width - parent.spacing)
                            height: Theme.comfortableControlHeight
                            enabled: AgentSettingsStore.ready && !AgentSettingsStore.loading
                            text: customColumn.serverDraft
                            placeholderText: "Auto-detect (" + (AgentSettingsStore.storageStatus.llamaServerPath || "llama-server") + ")"
                            placeholderTextColor: Theme.fgDim
                            color: Theme.fg
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 1
                            selectByMouse: true
                            Accessible.name: "llama-server binary path"
                            Keys.forwardTo: root.shortcutTarget ? [root.shortcutTarget] : []
                            background: Rectangle {
                                radius: Theme.radius
                                color: Theme.hoverMuted
                                border.width: serverField.activeFocus ? 1 : 0
                                border.color: Theme.accent
                            }
                            onTextEdited: customColumn.serverDraft = text
                            onEditingFinished: customColumn.commitLlamaServer(text)
                        }

                        SettingsActionButton {
                            id: serverAuto
                            width: 96
                            height: Theme.comfortableControlHeight
                            text: "Auto"
                            enabled: AgentSettingsStore.ready && !AgentSettingsStore.loading && customColumn.serverDraft.trim().length > 0
                            activeFocusOnTab: true
                            focused: activeFocus
                            Accessible.name: "Reset llama-server binary path to auto-detect"
                            onClicked: customColumn.commitLlamaServer("")
                            Keys.onReturnPressed: clicked()
                            Keys.onSpacePressed: clicked()
                        }
                    }

                    Text {
                        width: parent.width
                        visible: !!AgentSettingsStore.storageStatus.llamaServerWarning
                        wrapMode: Text.Wrap
                        color: Theme.warning
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 2
                        text: "⚠ " + (AgentSettingsStore.storageStatus.llamaServerWarning || "")
                    }
                }
            }

            FolderDialog {
                id: repoFolderDialog
                property int lease: 0
                title: "Select Tensey repository folder"
                currentFolder: WallpaperService.fileUrl(Catalog.folderPath(customColumn.repoDraft || "~/.local/share/hakuspace/tensey", Quickshell.env("HOME")))
                onAccepted: {
                    customColumn.repoDraft = decodeURIComponent(String(selectedFolder).substring(7))
                    UiState.endNativeDialog(lease)
                }
                onRejected: UiState.endNativeDialog(lease)
                Component.onDestruction: UiState.endNativeDialog(lease)
            }

            FolderDialog {
                id: storageFolderDialog
                property int lease: 0
                title: "Select LLM storage folder"
                currentFolder: WallpaperService.fileUrl(Catalog.folderPath(customColumn.storageDraft || AgentSettingsStore.storageStatus.effectivePath || "~/.local/share/tensey", Quickshell.env("HOME")))
                onAccepted: {
                    customColumn.commitStorage(decodeURIComponent(String(selectedFolder).substring(7)))
                    UiState.endNativeDialog(lease)
                }
                onRejected: UiState.endNativeDialog(lease)
                Component.onDestruction: UiState.endNativeDialog(lease)
            }
        }
    }
}
