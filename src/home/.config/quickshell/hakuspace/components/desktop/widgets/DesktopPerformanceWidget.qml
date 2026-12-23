pragma ComponentBehavior: Bound
import QtQuick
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
            TaskManagerService.acquire();
        else
            TaskManagerService.release();
    }
    onActiveChanged: syncSubscription()
    Component.onCompleted: {
        ready = true;
        syncSubscription();
    }
    Component.onDestruction: {
        if (subscribed) {
            subscribed = false;
            TaskManagerService.release();
        }
    }
    readonly property var snapshot: previewMode ? ({
            cpu: {
                usage: 24,
                temperatureC: 52,
                frequencyHighestMHz: 3200
            },
            gpus: [
                {
                    usage: 18,
                    memoryUsed: 2147483648,
                    memoryTotal: 8589934592
                }
            ],
            memory: {
                percent: 48,
                used: 8246337208,
                total: 17179869184
            }
        }) : active ? TaskManagerService.snapshot : ({})
    function bytes(value) {
        if (value === null || value === undefined || !Number.isFinite(value))
            return "Unavailable";
        let units = ["B", "KiB", "MiB", "GiB", "TiB"];
        let unit = 0;
        while (Math.abs(value) >= 1024 && unit < units.length - 1) {
            value /= 1024;
            unit++;
        }
        return value.toFixed(unit ? 1 : 0) + " " + units[unit];
    }

    function compactCapacity(used, total) {
        if (!Number.isFinite(used) || used < 0)
            return "—";
        if (!Number.isFinite(total) || total <= 0)
            return bytes(used);
        let units = ["B", "K", "M", "G", "T", "P", "E"];
        let unit = Math.min(units.length - 1, Math.max(0, Math.floor(Math.log(total) / Math.log(1024))));
        let divisor = Math.pow(1024, unit);
        return Number((used / divisor).toFixed(1)) + "/" + Number((total / divisor).toFixed(1)) + units[unit];
    }

    readonly property var cpu: snapshot.cpu || ({})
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
                    Text { text: UiCatalog.taskManagerIcons.cpu; color: Theme.accent; font.family: Theme.iconFontFamily; font.pixelSize: Theme.iconSm }
                    Text { text: "Monitor"; color: Theme.fg; font.family: Theme.fontFamily; font.pixelSize: Theme.fontSm; font.weight: Font.DemiBold }
                }
            }
            Item { Layout.fillWidth: true }
            Rectangle {
                visible: Number.isFinite(root.cpu.temperatureC)
                implicitWidth: temperature.implicitWidth + Theme.spaceSm * 2
                implicitHeight: temperature.implicitHeight + Theme.spaceXs * 2
                radius: height / 2
                color: Qt.alpha(Theme.accent, Theme.isLight ? 0.08 : 0.11)
                Text { id: temperature; anchors.centerIn: parent; text: Math.round(root.cpu.temperatureC || 0) + "°C"; color: Theme.fgMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fontXs }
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
                    readonly property var snapshot: root.snapshot
                    property bool showUsed: false
                readonly property real rawPercent: {
                    if (metricId === "cpu") {
                        let c = snapshot && snapshot.cpu ? snapshot.cpu : ({});
                        return Number.isFinite(c.usage) ? c.usage : NaN;
                    }
                    if (metricId === "gpu") {
                        let gpus = snapshot && Array.isArray(snapshot.gpus) ? snapshot.gpus : [];
                        let g = gpus[0] || ({});
                        return Number.isFinite(g.usage) ? g.usage : NaN;
                    }
                    let m = snapshot && snapshot.memory ? snapshot.memory : ({});
                    return Number.isFinite(m.percent) ? m.percent : NaN;
                }

                readonly property string valueText: {
                    return Number.isFinite(rawPercent) ? Math.round(rawPercent) + "%" : "—";
                }
                readonly property string usedValueText: {
                    if (metricId === "ram") {
                        let m = snapshot && snapshot.memory ? snapshot.memory : ({});
                        return root.compactCapacity(m.used, m.total);
                    }
                    if (metricId === "gpu") {
                        let gpus = snapshot && Array.isArray(snapshot.gpus) ? snapshot.gpus : [];
                        let g = gpus[0] || ({});
                        if (g.memoryType === "shared")
                            return "Shared";
                        if (Number.isFinite(g.memoryUsed))
                            return root.compactCapacity(g.memoryUsed, g.memoryTotal);
                        if (Number.isFinite(g.temperatureC))
                            return Math.round(g.temperatureC) + " °C";
                        return "—";
                    }
                    let c = snapshot && snapshot.cpu ? snapshot.cpu : ({});
                    let freqRaw = c.frequencyHighestMHz !== undefined && c.frequencyHighestMHz !== null ? c.frequencyHighestMHz : (c.frequencyMHz !== undefined && c.frequencyMHz !== null ? c.frequencyMHz : c.frequencyAverageMHz);
                    let hasTemp = Number.isFinite(c.temperatureC);
                    let hasFreq = Number.isFinite(freqRaw) && freqRaw > 0;
                    if (hasTemp && hasFreq) {
                        let freqShort = freqRaw >= 1000 ? (freqRaw / 1000).toFixed(1) + "G" : Math.round(freqRaw) + "M";
                        return Math.round(c.temperatureC) + "°C\n" + freqShort;
                    }
                    if (hasTemp)
                        return Math.round(c.temperatureC) + " °C";
                    if (hasFreq)
                        return freqRaw >= 1000 ? (freqRaw / 1000).toFixed(1) + " GHz" : Math.round(freqRaw) + " MHz";
                    return "—";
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
                            Canvas {
                                id: gauge
                                objectName: "gauge-" + pill.metricId
                                anchors.centerIn: parent
                                width: Math.max(0, Math.min(parent.width, parent.height))
                                height: width
                                readonly property color progressColor: Theme.accent
                                readonly property color trackColor: Qt.alpha(Theme.accent, Theme.isLight ? 0.16 : 0.20)
                                readonly property real percent: pill.animatedPercent
                                onPercentChanged: requestPaint()
                                onProgressColorChanged: requestPaint()
                                onTrackColorChanged: requestPaint()
                                onWidthChanged: requestPaint()
                                onHeightChanged: requestPaint()
                                onPaint: {
                                    const ctx = getContext("2d");
                                    ctx.reset();
                                    const stroke = Theme.spaceSm;
                                    const radius = (width - stroke) / 2;
                                    if (radius <= 0) return;
                                    const start = Math.PI * 0.75;
                                    const sweep = Math.PI * 1.5;
                                    ctx.lineWidth = stroke;
                                    ctx.lineCap = "round";
                                    ctx.beginPath();
                                    ctx.arc(width / 2, height / 2, radius, start, start + sweep);
                                    ctx.strokeStyle = trackColor.toString();
                                    ctx.stroke();
                                    if (percent > 0) {
                                        ctx.beginPath();
                                        ctx.arc(width / 2, height / 2, radius, start, start + sweep * percent / 100);
                                        ctx.strokeStyle = progressColor.toString();
                                        ctx.stroke();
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
                            Text { text: pill.metricId === "cpu" ? UiCatalog.taskManagerIcons.cpu : pill.metricId === "gpu" ? UiCatalog.taskManagerIcons.gpu : UiCatalog.taskManagerIcons.memory; color: Theme.accent; font.family: Theme.iconFontFamily; font.pixelSize: Theme.iconSm }
                            Text { text: pill.modelData.toUpperCase(); color: Theme.fg; font.family: Theme.fontFamily; font.pixelSize: Theme.fontXs; font.weight: Font.DemiBold }
                        }
                    }
                }
            }
        }
    }
}
