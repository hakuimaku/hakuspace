import QtQuick
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"
import ".."

TopModule {
    id: root
    required property string screenName
    property bool compact: false

    visible: ShellHealth.showIndicator
    readonly property bool advisoryOnly: !ShellHealth.degraded && ShellHealth.hasAdvisory
    hoverAxis: compact ? "vertical" : "horizontal"
    compactVisual: compact

    // Render custom centered row on horizontal bars so icon/label padding matches Logo and Workspaces.
    icon: compact ? (advisoryOnly ? UiCatalog.icons.warning : UiCatalog.icons.bug) : ""
    text: ""
    implicitWidth: verticalPresentation
        ? ScreenGeometry.leftModuleTouchSize
        : Math.max(implicitHeight, pillRow.implicitWidth + Theme.pad * 2 + (hovered ? 12 : 0))
    radius: compact ? Theme.radius : height / 2
    color: hovered ? Theme.accent : (advisoryOnly ? Theme.warning : Theme.dangerFill)
    foregroundColor: hovered ? Theme.onAccentColor : (advisoryOnly ? Theme.onWarningColor : Theme.onAccentColor)
    tooltip: {
        if (ShellHealth.degraded) {
            var lines = ["Hikai service issues (" + ShellHealth.issueCount + ") — click to open Backend Switcher"]
            var list = ShellHealth.issues
            for (var i = 0; i < Math.min(list.length, 3); i++) {
                lines.push("• " + list[i].label + ": " + list[i].detail)
            }
            if (list.length > 3) lines.push("• +" + (list.length - 3) + " more")
            return lines.join("\n")
        }
        if (ShellHealth.hasAdvisory) {
            return ShellHealth.advisoryTitle + " — click to open Backend Switcher\n• " + ShellHealth.advisoryDetail
        }
        return ""
    }

    Accessible.role: Accessible.Button
    Accessible.name: advisoryOnly ? "LabWC compatibility notice" : "Hikai service bugs"

    Row {
        id: pillRow
        visible: !root.compact
        anchors.centerIn: parent
        spacing: Theme.spaceXs + 2
        scale: root.visualScale

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.advisoryOnly ? UiCatalog.icons.warning : UiCatalog.icons.bug
            font.family: Theme.iconFontFamily
            font.pixelSize: Theme.fontSize
            font.weight: Font.Bold
            color: root.foregroundColor
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.advisoryOnly
                ? "LabWC"
                : ("Bugs" + (ShellHealth.issueCount > 1 ? " (" + ShellHealth.issueCount + ")" : ""))
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
            font.weight: Font.Bold
            color: root.foregroundColor
        }
    }

    onClicked: {
        TooltipManager.dismiss()
        UiState.openActionMenu(root.screenName, "backend")
    }
}
