pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import QtQuick.Layouts
import "../../../services"
import "../../../config/UiCatalog.js" as UiCatalog

Item {
    id: root
    property bool previewMode: false
    property bool hiddenByFullscreen: false
    readonly property bool active: !previewMode && !hiddenByFullscreen
    property bool ready: false
    property bool subscribed: false
    function syncSubscription() {
        if (!ready || active === subscribed)
            return;
        subscribed = active;
        if (subscribed)
            SysStats.acquireExtended();
        else
            SysStats.releaseExtended();
    }
    onActiveChanged: syncSubscription()
    Component.onCompleted: {
        ready = true;
        syncSubscription();
    }
    Component.onDestruction: {
        if (subscribed) {
            subscribed = false;
            SysStats.releaseExtended();
        }
    }
    readonly property string temperatureText: previewMode ? "52°C"
        : SysStats.hasTemp && SysStats.temp > 0 ? Math.round(SysStats.temp) + "°C" : ""

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.spaceSm
        RowLayout {
            Layout.fillWidth: true
            Rectangle {
                implicitWidth: badge.implicitWidth + Theme.spaceSm * 2
                implicitHeight: badge.implicitHeight + Theme.spaceXs * 2
                radius: height / 2
                color: Qt.alpha(Theme.accent, Theme.isLight ? 0.12 : 0.18)
                Row {
                    id: badge
                    anchors.centerIn: parent
                    spacing: Theme.spaceXs
                    Text { anchors.verticalCenter: parent.verticalCenter; text: UiCatalog.taskManagerIcons.cpu; color: Theme.accent; font.family: Theme.iconFontFamily; font.pixelSize: Theme.iconSm }
                    Text { anchors.verticalCenter: parent.verticalCenter; text: "Monitor"; color: Theme.fg; font.family: Theme.fontFamily; font.pixelSize: Theme.fontSm; font.weight: Font.DemiBold }
                }
            }
            Item { Layout.fillWidth: true }
            Rectangle {
                visible: root.temperatureText !== ""
                implicitWidth: temperature.implicitWidth + Theme.spaceSm * 2
                implicitHeight: temperature.implicitHeight + Theme.spaceXs * 2
                radius: height / 2
                color: Qt.alpha(Theme.accent, Theme.isLight ? 0.08 : 0.11)
                Text { id: temperature; anchors.centerIn: parent; text: root.temperatureText; color: Theme.fgMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontXs }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Theme.spaceSm
            Repeater {
                model: ["cpu", "gpu", "ram"]
                Rectangle {
                    id: pill
                    required property string modelData
                    objectName: "metric-" + modelData
                    readonly property string metricId: modelData
                    property bool showUsed: false
                    readonly property real rawPercent: {
                        if (root.previewMode)
                            return metricId === "cpu" ? 24 : metricId === "gpu" ? 18 : 48;
                        if (metricId === "cpu")
                            return SysStats.hasCpu ? SysStats.cpu : NaN;
                        if (metricId === "gpu")
                            return SysStats.hasGpu ? SysStats.gpu : NaN;
                        return SysStats.ram;
                    }
                    readonly property string valueText: Number.isFinite(rawPercent) ? Math.round(rawPercent) + "%" : "—"
                    readonly property string usedValueText: {
                        if (root.previewMode)
                            return metricId === "cpu" ? "52°C · 3.2 GHz" : metricId === "gpu" ? "2.0 GB" : "7.7 GB";
                        if (metricId === "ram")
                            return SysStats.ramUsedStr || "—";
                        if (metricId === "gpu")
                            return SysStats.gpuMemoryUsedStr || (SysStats.hasGpuMemory
                                ? Math.round(SysStats.gpuMemoryPercent) + "%"
                                : SysStats.gpuBackend === "unsupported" ? "N/A" : "—");
                        const temp = root.temperatureText;
                        const freq = SysStats.cpuUsedStr;
                        return temp && freq ? temp + " · " + freq : temp || freq || "—";
                    }
                    readonly property string displayValueText: pill.showUsed ? usedValueText : valueText
                    property real animatedPercent: Number.isFinite(rawPercent) ? Math.max(0, Math.min(100, rawPercent)) : 0
                    Behavior on animatedPercent {
                        enabled: !root.previewMode && !root.hiddenByFullscreen
                        NumberAnimation { duration: HAnimation.fast; easing.type: Easing.OutCubic }
                    }
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 1
                    radius: Theme.radius
                    color: Qt.alpha(Theme.accent, Theme.isLight ? 0.08 : 0.11)
                    border.width: 1
                    border.color: activeFocus ? Theme.accent : Qt.alpha(Theme.accent, Theme.isLight ? 0.14 : 0.18)
                    scale: hover.hovered && root.active ? 1.03 : 1
                    Behavior on scale { enabled: root.active; NumberAnimation { duration: HAnimation.fast } }
                    HoverHandler { id: hover; enabled: root.active }
                    Accessible.role: Accessible.Button
                    Accessible.name: modelData.toUpperCase() + " " + displayValueText
                    Accessible.description: "Toggle percentage and hardware details"
                    Accessible.onPressAction: if (root.active) pill.showUsed = !pill.showUsed
                    activeFocusOnTab: root.active
                    Keys.onSpacePressed: if (root.active) showUsed = !showUsed
                    Keys.onReturnPressed: if (root.active) showUsed = !showUsed
                    MouseArea {
                        anchors.fill: parent
                        enabled: root.active
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.showUsed = !pill.showUsed
                    }
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: Theme.spaceXs
                        spacing: Theme.spaceXs
                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Item {
                                id: gauge
                                objectName: "gauge-" + pill.metricId
                                anchors.centerIn: parent
                                width: Math.max(0, Math.min(parent.width, parent.height))
                                height: width
                                readonly property real strokeWidth: Math.max(4, Math.round(width * 0.11))
                                readonly property real arcRadius: Math.max(0, (width - strokeWidth) / 2)
                                Shape {
                                    anchors.fill: parent
                                    preferredRendererType: Shape.CurveRenderer
                                    ShapePath {
                                        fillColor: "transparent"
                                        strokeColor: Qt.alpha(Theme.accent, Theme.isLight ? 0.16 : 0.20)
                                        strokeWidth: gauge.strokeWidth
                                        capStyle: ShapePath.RoundCap
                                        PathAngleArc {
                                            centerX: gauge.width / 2; centerY: gauge.height / 2
                                            radiusX: gauge.arcRadius; radiusY: gauge.arcRadius
                                            startAngle: 135; sweepAngle: 270
                                        }
                                    }
                                }
                                Shape {
                                    anchors.fill: parent
                                    preferredRendererType: Shape.CurveRenderer
                                    visible: pill.animatedPercent > 0.5
                                    ShapePath {
                                        fillColor: "transparent"
                                        strokeColor: Theme.accent
                                        strokeWidth: gauge.strokeWidth
                                        capStyle: ShapePath.RoundCap
                                        PathAngleArc {
                                            centerX: gauge.width / 2; centerY: gauge.height / 2
                                            radiusX: gauge.arcRadius; radiusY: gauge.arcRadius
                                            startAngle: 135
                                            sweepAngle: 270 * Math.max(0, Math.min(100, pill.animatedPercent)) / 100
                                        }
                                    }
                                }
                                Text {
                                    anchors.centerIn: parent
                                    width: Math.max(0, parent.width - Theme.spaceSm)
                                    text: pill.displayValueText
                                    horizontalAlignment: Text.AlignHCenter
                                    fontSizeMode: Text.Fit
                                    minimumPixelSize: Theme.fontXs * 0.65
                                    color: Theme.fg
                                    font { family: Theme.fontFamily; pixelSize: pill.showUsed ? Theme.fontSm : Theme.fontTitle; bold: true }
                                }
                            }
                        }
                        Row {
                            Layout.alignment: Qt.AlignHCenter
                            spacing: Theme.spaceXs
                            Text { anchors.verticalCenter: parent.verticalCenter; text: pill.metricId === "cpu" ? UiCatalog.taskManagerIcons.cpu : pill.metricId === "gpu" ? UiCatalog.taskManagerIcons.gpu : UiCatalog.taskManagerIcons.memory; color: Theme.accent; font.family: Theme.iconFontFamily; font.pixelSize: Theme.iconSm }
                            Text { anchors.verticalCenter: parent.verticalCenter; text: pill.modelData.toUpperCase(); color: Theme.fg; font.family: Theme.fontFamily; font.pixelSize: Theme.fontXs; font.weight: Font.DemiBold }
                        }
                    }
                }
            }
        }
    }
}
