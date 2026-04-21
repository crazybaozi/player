import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Effects
import QtMultimedia

ApplicationWindow {
    id: root
    width: 1280
    height: 760
    minimumWidth: 720
    minimumHeight: 420
    visible: true
    title: "Aster Player"
    color: "#000000"
    flags: Qt.Window
    property bool hasMedia: mediaPlayer.source.toString().length > 0
    property string statusText: "请从菜单栏打开视频文件"
    property string currentMediaTitle: ""
    property string rewritePrompt: ""
    property bool overlaysInteractive: topRevealHover.hovered || bottomRevealHover.hovered || topBarHover.hovered || controlsHover.hovered || seekSlider.pressed
    property bool overlaysShown: overlaysInteractive

    function formatTime(ms) {
        const totalSeconds = Math.max(0, Math.floor(ms / 1000))
        const hours = Math.floor(totalSeconds / 3600)
        const minutes = Math.floor((totalSeconds % 3600) / 60)
        const seconds = totalSeconds % 60

        if (hours > 0) {
            return hours + ":" + String(minutes).padStart(2, "0") + ":" + String(seconds).padStart(2, "0")
        }

        return minutes + ":" + String(seconds).padStart(2, "0")
    }

    MediaPlayer {
        id: mediaPlayer
        audioOutput: AudioOutput { volume: 0.8 }
        videoOutput: videoOut
        onErrorOccurred: root.statusText = "播放失败: " + errorString
        onSourceChanged: {
            if (source.toString().length > 0) {
                root.statusText = "正在播放: " + root.currentMediaTitle
            }
        }
        onPlaybackStateChanged: {
            if (playbackState === MediaPlayer.StoppedState && root.currentMediaTitle.length > 0) {
                root.statusText = "已停止: " + root.currentMediaTitle
            }
        }
    }

    menuBar: MenuBar {
        Menu {
            title: "文件"
            Action {
                text: "打开视频..."
                onTriggered: fileDialog.open()
            }
            MenuSeparator {}
            Action {
                text: "退出"
                onTriggered: Qt.quit()
            }
        }
    }

    FileDialog {
        id: fileDialog
        title: "选择视频文件"
        fileMode: FileDialog.OpenFile
        nameFilters: [
            "视频文件 (*.mp4 *.mkv *.mov *.avi *.webm *.m4v *.flv)",
            "所有文件 (*)"
        ]
        onAccepted: {
            const selectedVideo = selectedFile.toString()
            if (selectedVideo.length === 0) {
                root.statusText = "未选择视频文件"
                return
            }
            mediaPlayer.source = selectedVideo
            root.currentMediaTitle = selectedVideo.toString().split("/").pop()
            mediaPlayer.play()
        }
    }

    Rectangle {
        anchors.fill: parent
        color: "#000000"

        VideoOutput {
            id: videoOut
            anchors.fill: parent
            fillMode: VideoOutput.PreserveAspectFit
        }

        Item {
            id: openIcon
            anchors.centerIn: parent
            width: 156
            height: 136
            visible: !root.hasMedia
            property real shimmer: -0.35

            NumberAnimation on shimmer {
                from: -0.35
                to: 1.35
                duration: 2800
                loops: Animation.Infinite
                running: openIcon.visible
            }

            ShaderEffectSource {
                id: openIconBlurSource
                anchors.fill: parent
                sourceItem: videoOut
                sourceRect: Qt.rect(openIcon.x, openIcon.y, openIcon.width, openIcon.height)
                live: true
                visible: false
            }

            Canvas {
                id: triangleMask
                anchors.fill: parent
                visible: false
                antialiasing: true

                onPaint: {
                    const ctx = getContext("2d")
                    const w = width
                    const h = height
                    ctx.reset()
                    ctx.clearRect(0, 0, w, h)

                    ctx.beginPath()
                    ctx.moveTo(w * 0.26, h * 0.16)
                    ctx.lineTo(w * 0.79, h * 0.50)
                    ctx.lineTo(w * 0.26, h * 0.84)
                    ctx.closePath()

                    // Rounded-join stroke softens triangle corners into a pill-like triangle.
                    ctx.fillStyle = "#ffffffff"
                    ctx.fill()
                    ctx.lineJoin = "round"
                    ctx.lineWidth = Math.max(12, w * 0.08)
                    ctx.strokeStyle = "#ffffffff"
                    ctx.stroke()
                }
            }

            MultiEffect {
                anchors.fill: parent
                source: openIconBlurSource
                autoPaddingEnabled: false
                blurEnabled: true
                blur: 0.85
                blurMax: 56
                saturation: -0.1
                brightness: 0.14
                maskEnabled: true
                maskSource: triangleMask
                maskThresholdMin: 0.5
                maskSpreadAtMin: 1.0
            }

            Canvas {
                id: triangleGlassOverlay
                anchors.fill: parent
                antialiasing: true

                onPaint: {
                    const ctx = getContext("2d")
                    const w = width
                    const h = height
                    ctx.reset()
                    ctx.clearRect(0, 0, w, h)

                    ctx.beginPath()
                    ctx.moveTo(w * 0.26, h * 0.16)
                    ctx.lineTo(w * 0.79, h * 0.50)
                    ctx.lineTo(w * 0.26, h * 0.84)
                    ctx.closePath()

                    const baseGradient = ctx.createLinearGradient(0, 0, w, h)
                    baseGradient.addColorStop(0.0, "rgba(255,255,255,0.36)")
                    baseGradient.addColorStop(0.35, "rgba(184,226,255,0.22)")
                    baseGradient.addColorStop(0.65, "rgba(196,154,255,0.20)")
                    baseGradient.addColorStop(1.0, "rgba(155,255,238,0.24)")
                    ctx.fillStyle = baseGradient
                    ctx.fill()

                    const bandX = w * openIcon.shimmer
                    const shimmerGradient = ctx.createLinearGradient(bandX - w * 0.25, 0, bandX + w * 0.25, h)
                    shimmerGradient.addColorStop(0.0, "rgba(255,255,255,0.0)")
                    shimmerGradient.addColorStop(0.48, "rgba(255,255,255,0.0)")
                    shimmerGradient.addColorStop(0.52, "rgba(255,255,255,0.45)")
                    shimmerGradient.addColorStop(0.58, "rgba(210,247,255,0.28)")
                    shimmerGradient.addColorStop(1.0, "rgba(255,255,255,0.0)")
                    ctx.fillStyle = shimmerGradient
                    ctx.fill()

                    ctx.lineJoin = "round"
                    ctx.lineWidth = Math.max(6, w * 0.036)
                    ctx.strokeStyle = "rgba(255,255,255,0.68)"
                    ctx.stroke()
                }
            }
        }

        MouseArea {
            anchors.fill: parent
            z: 15
            enabled: !root.hasMedia
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (!fileDialog.visible) {
                    fileDialog.open()
                }
            }
        }

        Item {
            id: topRevealZone
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: 112
            z: 20

            HoverHandler {
                id: topRevealHover
                enabled: root.hasMedia
            }
        }

        Item {
            id: topBar
            width: 248
            height: 52
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.leftMargin: 0
            anchors.topMargin: -24
            z: 30
            opacity: root.hasMedia && root.overlaysShown ? 1 : 0
            scale: root.overlaysShown ? 1 : 0.97
            visible: opacity > 0
            enabled: visible

            Behavior on opacity {
                NumberAnimation { duration: 80; easing.type: Easing.OutCubic }
            }

            Behavior on scale {
                NumberAnimation { duration: 80; easing.type: Easing.OutCubic }
            }

            HoverHandler {
                id: topBarHover
            }

            ShaderEffectSource {
                id: topBlurSource
                anchors.fill: parent
                sourceItem: videoOut
                sourceRect: Qt.rect(topBar.x, topBar.y, topBar.width, topBar.height)
                live: true
                visible: false
            }

            Rectangle {
                id: topMask
                anchors.fill: parent
                radius: 20
                visible: false
                color: "#ffffffff"
            }

            MultiEffect {
                anchors.fill: parent
                source: topBlurSource
                autoPaddingEnabled: false
                blurEnabled: true
                blur: 0.75
                blurMax: 48
                saturation: -0.15
                brightness: 0.12
                maskEnabled: true
                maskSource: topMask
                maskThresholdMin: 0.5
                maskSpreadAtMin: 1.0
            }

            Rectangle {
                anchors.fill: parent
                radius: 20
                color: "#6611151d"
                border.width: 0
            }

            Row {
                id: topButtonsRow
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.top: parent.top
                anchors.topMargin: 10
                spacing: 12

                Rectangle {
                    width: 14
                    height: 14
                    radius: 7
                    color: "#ff5f57"
                    border.width: 1
                    border.color: "#e0443e"

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.close()
                    }
                }

                Rectangle {
                    width: 14
                    height: 14
                    radius: 7
                    color: "#febc2e"
                    border.width: 1
                    border.color: "#de9f25"

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.showMinimized()
                    }
                }

                Rectangle {
                    width: 14
                    height: 14
                    radius: 7
                    color: "#28c840"
                    border.width: 1
                    border.color: "#24ab37"

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.visibility === Window.Maximized || root.visibility === Window.FullScreen) {
                                root.showNormal()
                            } else {
                                root.showMaximized()
                            }
                        }
                    }
                }
            }
        }

        Item {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 120
            z: 20

            HoverHandler {
                id: bottomRevealHover
                enabled: root.hasMedia
            }
        }

        Item {
            id: controlsPanel
            width: parent.width * 0.9
            height: 96
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 24
            z: 30
            opacity: root.hasMedia && root.overlaysShown ? 1 : 0
            scale: root.overlaysShown ? 1 : 0.98
            enabled: opacity > 0

            Behavior on opacity {
                NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
            }

            Behavior on scale {
                NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
            }

            HoverHandler {
                id: controlsHover
            }

            ShaderEffectSource {
                id: controlsBlurSource
                anchors.fill: parent
                sourceItem: videoOut
                sourceRect: Qt.rect(controlsPanel.x, controlsPanel.y, controlsPanel.width, controlsPanel.height)
                live: true
                visible: false
            }

            Rectangle {
                id: controlsMask
                anchors.fill: parent
                radius: 24
                visible: false
                color: "#ffffffff"
            }

            MultiEffect {
                anchors.fill: parent
                source: controlsBlurSource
                autoPaddingEnabled: false
                blurEnabled: true
                blur: 0.75
                blurMax: 48
                saturation: -0.15
                brightness: 0.12
                maskEnabled: true
                maskSource: controlsMask
                maskThresholdMin: 0.5
                maskSpreadAtMin: 1.0
            }

            Rectangle {
                anchors.fill: parent
                radius: 24
                color: "#6611151d"
                border.width: 0
            }

            Column {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 0

                Item {
                    width: parent.width
                    height: parent.height

                    Button {
                        id: playButton
                        width: 44
                        height: 36
                        hoverEnabled: true
                        enabled: root.hasMedia
                        text: mediaPlayer.playbackState === MediaPlayer.PlayingState ? "⏸" : "▶"
                        font.pixelSize: 17
                        onClicked: {
                            if (mediaPlayer.playbackState === MediaPlayer.PlayingState) {
                                mediaPlayer.pause()
                                root.statusText = "已暂停: " + root.currentMediaTitle
                            } else {
                                mediaPlayer.play()
                                root.statusText = "正在播放: " + root.currentMediaTitle
                            }
                        }
                    }

                    Button {
                        id: stopButton
                        x: playButton.width + 10
                        width: 44
                        height: 36
                        hoverEnabled: true
                        enabled: root.hasMedia
                        text: "⏹"
                        font.pixelSize: 16
                        onClicked: mediaPlayer.stop()
                    }

                    Label {
                        id: elapsedLabel
                        anchors.left: stopButton.right
                        anchors.leftMargin: 14
                        anchors.verticalCenter: parent.verticalCenter
                        width: 54
                        text: root.formatTime(mediaPlayer.position)
                        color: "#d8dee9"
                        horizontalAlignment: Text.AlignRight
                    }

                    Slider {
                        id: seekSlider
                        anchors.left: elapsedLabel.right
                        anchors.leftMargin: 12
                        anchors.right: durationLabel.left
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        from: 0
                        to: Math.max(mediaPlayer.duration, 1)
                        value: mediaPlayer.position
                        hoverEnabled: true
                        enabled: root.hasMedia
                        onMoved: mediaPlayer.position = value
                    }

                    Label {
                        id: durationLabel
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: 54
                        text: root.formatTime(mediaPlayer.duration)
                        color: "#d8dee9"
                    }
                }
            }
        }
    }
}
