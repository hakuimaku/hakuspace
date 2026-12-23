import QtQuick
import "../../config/UiCatalog.js" as UiCatalog
import "../../services"
import "../ui" as UI

Column {
    id: root
    width: 170
    spacing: 10
    enabled: ImageEditor.ready
    // Selected objects keep their own style until the user explicitly edits a control.
    readonly property var selected: ImageEditor.selectedAnnotation >= 0 ? ImageEditor.annotations[ImageEditor.selectedAnnotation] : null
    readonly property real strokeWidth: selected ? selected.width : ImageEditor.inkWidth
    readonly property real opacityValue: selected ? selected.opacity : ImageEditor.inkOpacity
    readonly property string colorValue: selected ? selected.color : ImageEditor.inkColor
    function style(color, width, opacity) { ImageEditor.styleAnnotation(color, width, opacity) }

    Text { text: "Crop ratio"; color: Theme.fg; font.pixelSize: Theme.fontSize }
    Flow {
        width: parent.width; spacing: 4
        Repeater {
            model: [{label: "Free", ratio: 0}, {label: "1:1", ratio: 1}, {label: "4:3", ratio: 4/3}, {label: "16:9", ratio: 16/9}]
            UI.Button {
                required property var modelData
                width: 76; height: 32; text: modelData.label
                enabled: ImageEditor.mode !== "avatar" || modelData.ratio === 1
                selected: ImageEditor.cropRatio === modelData.ratio
                onClicked: ImageEditor.setRatio(modelData.ratio)
            }
        }
    }
    Text { text: "Color"; color: Theme.fg; font.pixelSize: Theme.fontSize }
    Flow {
        width: parent.width; spacing: 4
        Repeater {
            model: ["#ff3b30", "#ffcc00", "#34c759", "#007aff", "#ffffff", "#000000"]
            UI.Button {
                required property string modelData
                width: 48; height: 32; icon: root.colorValue === modelData ? UiCatalog.icons.check : "●"
                foregroundColor: modelData
                Accessible.name: "Annotation color " + modelData
                onClicked: root.style(modelData, root.strokeWidth, root.opacityValue)
            }
        }
    }
    Text { text: "Width " + Math.round(root.strokeWidth * 1000); color: Theme.fg; font.pixelSize: Theme.fontSize }
    UI.Slider {
        width: parent.width; from: 0.001; to: 0.04; stepSize: 0.001
        value: root.strokeWidth
        Accessible.name: "Annotation width"
        onMoved: if (!pressed) root.style(root.colorValue, value, root.opacityValue)
        onPressedChanged: if (!pressed) root.style(root.colorValue, value, root.opacityValue)
    }
    Text { text: "Opacity " + Math.round(root.opacityValue * 100) + "%"; color: Theme.fg; font.pixelSize: Theme.fontSize }
    UI.Slider {
        width: parent.width; from: 0.05; to: 1; stepSize: 0.05
        value: root.opacityValue
        Accessible.name: "Annotation opacity"
        onMoved: if (!pressed) root.style(root.colorValue, root.strokeWidth, value)
        onPressedChanged: if (!pressed) root.style(root.colorValue, root.strokeWidth, value)
    }
    Text { visible: ImageEditor.mode !== "avatar"; text: "Output resolution"; color: Theme.fg; font.pixelSize: Theme.fontSize }
    Row {
        visible: ImageEditor.mode !== "avatar"; spacing: 4
        Repeater {
            model: [1, 0.75, 0.5]
            UI.Button {
                required property real modelData
                width: 50; height: 32; text: Math.round(modelData * 100) + "%"
                selected: ImageEditor.outputScale === modelData
                onClicked: ImageEditor.setOutput(modelData, ImageEditor.encodeQuality)
            }
        }
    }
    Item {
        width: parent.width
        height: qualityLabel.implicitHeight
        visible: ImageEditor.mode === "file"
        Text {
            id: qualityLabel
            anchors.left: parent.left
            text: "Quality"
            color: Theme.fg
            font.pixelSize: Theme.fontSize
        }
        Text {
            anchors.right: parent.right
            text: ImageEditor.encodeQuality + "%"
            color: Theme.fgDescription
            font.pixelSize: Theme.fontSize
        }
    }
    UI.Slider {
        visible: ImageEditor.mode === "file"
        width: parent.width; from: 1; to: 100; value: ImageEditor.encodeQuality
        Accessible.name: "JPEG or WebP encode quality"
        onMoved: if (!pressed) ImageEditor.setOutput(ImageEditor.outputScale, value)
        onPressedChanged: if (!pressed) ImageEditor.setOutput(ImageEditor.outputScale, value)
    }
    UI.Button {
        width: parent.width; height: 36; text: "Delete annotation"
        enabled: root.selected !== null
        onClicked: ImageEditor.deleteAnnotation()
    }
    UI.Button {
        width: parent.width; height: 36; text: "Reset"
        onClicked: ImageEditor.reset()
    }
}
