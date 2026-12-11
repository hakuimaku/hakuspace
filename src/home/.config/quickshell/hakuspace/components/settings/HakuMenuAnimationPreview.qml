import QtQuick
import QtQuick.Window
import "../../services"

Rectangle {
    id: root
    objectName: "settings-hakumenu-animation-preview"

    property string style: "expand"
    property real currentWidth: targetWidth
    property real currentHeight: 0

    readonly property bool activeOnScreen: visible && Window.visibility !== Window.Hidden
    readonly property real barTop: 6
    readonly property real barHeight: 10
    readonly property real menuTop: barTop + barHeight
    readonly property real targetWidth: Math.round(width * 0.58)
    readonly property real targetHeight: Math.round(height * 0.62)
    readonly property real seedWidth: Math.min(18, targetWidth)
    readonly property string styleLabel: style === "slide" ? "Slide" : style === "reveal" ? "Reveal" : "Expand"

    radius: Theme.radius
    color: Qt.tint(Theme.surface, Qt.alpha(Theme.overlayInk, 0.04))
    border.width: 1
    border.color: Theme.hoverMuted
    clip: true

    function resetAndStart() {
        loopAnim.stop()
        if (!activeOnScreen) {
            currentWidth = targetWidth
            currentHeight = targetHeight
            return
        }
        loopAnim.start()
    }

    onStyleChanged: resetAndStart()
    onActiveOnScreenChanged: resetAndStart()
    onWidthChanged: if (activeOnScreen && !loopAnim.running) resetAndStart()
    Component.onCompleted: resetAndStart()

    // Subtle desktop background grid inside the miniature monitor.
    Item {
        anchors.fill: parent
        opacity: 0.04
        Repeater {
            model: 5
            Rectangle {
                required property int index
                y: (index + 1) * Math.round(root.height / 6)
                width: root.width
                height: 1
                color: Theme.fg
            }
        }
        Repeater {
            model: 7
            Rectangle {
                required property int index
                x: (index + 1) * Math.round(root.width / 8)
                width: 1
                height: root.height
                color: Theme.fg
            }
        }
    }

    // Miniature top status bar cue.
    Rectangle {
        id: miniBar
        x: 6
        y: root.barTop
        width: Math.max(0, parent.width - 12)
        height: root.barHeight
        radius: 5
        color: Qt.alpha(Theme.fg, 0.08)

        Row {
            anchors.left: parent.left
            anchors.leftMargin: 5
            anchors.verticalCenter: parent.verticalCenter
            spacing: 3
            Repeater {
                model: 3
                Rectangle {
                    required property int index
                    width: index === 0 ? 8 : 4
                    height: 3
                    radius: 1.5
                    color: index === 0 ? Theme.accent : Qt.alpha(Theme.fg, 0.35)
                }
            }
        }
    }

    // Miniature HakuMenu surface attached to the bottom of the top bar.
    Rectangle {
        id: miniMenu
        x: Math.round((root.width - width) / 2)
        y: root.menuTop
        width: Math.max(0, root.currentWidth)
        height: Math.max(0, root.currentHeight)
        visible: width > 0.5 && height > 0.5
        topLeftRadius: 0
        topRightRadius: 0
        bottomLeftRadius: Math.min(8, width / 2, height / 2)
        bottomRightRadius: Math.min(8, width / 2, height / 2)
        color: Theme.surface
        border.width: 1
        border.color: Qt.alpha(Theme.fg, 0.16)
        clip: true

        Item {
            anchors.top: parent.top
            anchors.horizontalCenter: parent.horizontalCenter
            width: root.targetWidth
            height: root.targetHeight
            opacity: root.style === "reveal" && root.targetHeight > 0
                ? Math.max(0, Math.min(1, (root.currentHeight / root.targetHeight - 0.35) / 0.65))
                : 1

            Column {
                anchors.fill: parent
                anchors.margins: 8
                spacing: 5

                // Miniature Menu / Performance tabs.
                Row {
                    width: parent.width
                    spacing: 6
                    Column {
                        width: (parent.width - 6) / 2
                        spacing: 3
                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 24
                            height: 3
                            radius: 1.5
                            color: Theme.accent
                        }
                        Rectangle {
                            width: parent.width
                            height: 1.5
                            radius: 0.75
                            color: Theme.accent
                        }
                    }
                    Column {
                        width: (parent.width - 6) / 2
                        spacing: 3
                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 30
                            height: 3
                            radius: 1.5
                            color: Qt.alpha(Theme.fg, 0.32)
                        }
                        Rectangle {
                            width: parent.width
                            height: 1
                            color: Qt.alpha(Theme.fg, 0.12)
                        }
                    }
                }

                // Miniature search pill.
                Rectangle {
                    width: parent.width
                    height: 10
                    radius: 5
                    color: Qt.alpha(Theme.fg, 0.08)
                }

                // Miniature menu rows.
                Repeater {
                    model: 3
                    Rectangle {
                        required property int index
                        width: parent.width
                        height: 10
                        radius: 4
                        color: index === 0 ? Qt.alpha(Theme.accent, 0.14) : Qt.alpha(Theme.fg, 0.05)

                        Row {
                            anchors.left: parent.left
                            anchors.leftMargin: 5
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4
                            Rectangle {
                                width: 4
                                height: 4
                                radius: 2
                                anchors.verticalCenter: parent.verticalCenter
                                color: index === 0 ? Theme.accent : Qt.alpha(Theme.fg, 0.35)
                            }
                            Rectangle {
                                width: index === 0 ? 44 : index === 1 ? 56 : 38
                                height: 3
                                radius: 1.5
                                anchors.verticalCenter: parent.verticalCenter
                                color: Qt.alpha(Theme.fg, index === 0 ? 0.6 : 0.28)
                            }
                        }
                    }
                }
            }
        }
    }

    // Style badge in bottom-right corner.
    Rectangle {
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 6
        height: 18
        width: badgeText.implicitWidth + 12
        radius: 9
        color: Qt.alpha(Theme.surface, 0.82)
        border.width: 1
        border.color: Qt.alpha(Theme.fg, 0.12)

        Text {
            id: badgeText
            anchors.centerIn: parent
            text: root.styleLabel
            color: Theme.fgDim
            font.family: Theme.fontFamily
            font.pixelSize: Math.max(9, Theme.fontSize - 4)
        }
    }

    SequentialAnimation {
        id: loopAnim
        loops: Animation.Infinite
        running: false

        ScriptAction {
            script: {
                root.currentWidth = root.style === "expand" ? root.seedWidth : root.targetWidth
                root.currentHeight = 0
            }
        }

        ParallelAnimation {
            NumberAnimation {
                target: root
                property: "currentWidth"
                from: root.style === "expand" ? root.seedWidth : root.targetWidth
                to: root.targetWidth
                duration: root.style === "expand" ? HAnimation.hakuMenuExpandOpenDuration : root.style === "reveal" ? HAnimation.slow : HAnimation.hakuMenuOpenDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: HAnimation.dockOpenCurve
            }
            NumberAnimation {
                target: root
                property: "currentHeight"
                from: 0
                to: root.targetHeight
                duration: root.style === "expand" ? HAnimation.hakuMenuExpandOpenDuration : root.style === "reveal" ? HAnimation.slow : HAnimation.hakuMenuOpenDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.style === "reveal" ? HAnimation.shellCurve : HAnimation.hakuMenuOpenCurve
            }
        }

        PauseAnimation { duration: 760 }

        ParallelAnimation {
            NumberAnimation {
                target: root
                property: "currentWidth"
                from: root.targetWidth
                to: root.style === "expand" ? root.seedWidth : root.targetWidth
                duration: root.style === "expand" ? HAnimation.hakuMenuExpandCloseDuration : root.style === "reveal" ? HAnimation.slow : HAnimation.hakuMenuCloseDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: HAnimation.dockCloseCurve
            }
            NumberAnimation {
                target: root
                property: "currentHeight"
                from: root.targetHeight
                to: 0
                duration: root.style === "expand" ? HAnimation.hakuMenuExpandCloseDuration : root.style === "reveal" ? HAnimation.slow : HAnimation.hakuMenuCloseDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.style === "reveal" ? HAnimation.shellCurve : HAnimation.hakuMenuCloseCurve
            }
        }

        PauseAnimation { duration: 240 }
    }
}
