import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Effects
import QtMultimedia
import QtCore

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
    property string statusText: "点击加载视频"
    property string currentMediaTitle: ""
    property string rewritePrompt: ""
    property string selectedWhisperModel: "base"
    property bool subtitleJobRunning: whisperTranscriber && whisperTranscriber.running
    property bool subtitleTaskActive: false
    property int subtitleTaskProgress: 0
    property int subtitleTaskEtaSeconds: -1
    property bool subtitleTranslateActive: false
    property int subtitleTranslateProgress: 0
    property string subtitleTranslateTarget: ""
    property string subtitleTranslateSource: "auto"
    property string miniMaxApiKey: ""
    property string pendingTranslateSourceVideo: ""
    property string pendingTranslateBasePath: ""
    property var loadedSubtitleCues: []
    property string activeSubtitlePath: ""
    property string currentSubtitleText: ""
    property int currentSubtitleIndex: -1
    property string debugToastText: ""
    property bool debugToastVisible: false
    property bool overlaysInteractive: topRevealHover.hovered || bottomRevealHover.hovered || topBarHover.hovered || controlsHover.hovered || seekSlider.pressed || subtitleModelPanel.visible || aiEditorPanel.visible || subtitleModelHover.hovered || aiEditorHover.hovered
    property bool overlaysShown: overlaysInteractive

    Settings {
        id: appSettings
        property string miniMaxApiKey: ""
        property int transcriptionThreads: 4
    }

    Component.onCompleted: {
        if (appSettings.transcriptionThreads <= 0) {
            appSettings.transcriptionThreads = 4
        }
        whisperTranscriber.setTranscriptionThreads(appSettings.transcriptionThreads)
    }

    Dialog {
        id: miniMaxKeyDialog
        title: "配置 MiniMax API Key"
        width: 400
        height: 180
        anchors.centerIn: parent
        modal: true
        standardButtons: Dialog.Ok | Dialog.Cancel

        Column {
            anchors.fill: parent
            anchors.margins: 20
            spacing: 10

            Label {
                text: "请输入您的 MiniMax API Key:"
                font.pixelSize: 14
            }

            TextField {
                id: settingsKeyField
                width: parent.width
                text: appSettings.miniMaxApiKey
                placeholderText: "留空则使用本地翻译"
                echoMode: TextInput.Password
            }
        }

        onAccepted: {
            appSettings.miniMaxApiKey = settingsKeyField.text.trim()
        }
        onOpened: {
            settingsKeyField.text = appSettings.miniMaxApiKey
            settingsKeyField.forceActiveFocus()
        }
    }

    ListModel {
        id: playbackHistoryModel
    }

    ListModel {
        id: subtitleHistoryModel
    }

    ListModel {
        id: subtitleLanguageModel
        ListElement { label: "原文"; code: "orig" }
        ListElement { label: "中文"; code: "zh" }
        ListElement { label: "英文"; code: "en" }
        ListElement { label: "日文"; code: "ja" }
        ListElement { label: "韩文"; code: "ko" }
        ListElement { label: "法文"; code: "fr" }
        ListElement { label: "德文"; code: "de" }
        ListElement { label: "西班牙文"; code: "es" }
        ListElement { label: "俄文"; code: "ru" }
        ListElement { label: "阿拉伯文"; code: "ar" }
    }

    ListModel {
        id: subtitleSourceLanguageModel
        ListElement { label: "自动检测"; code: "auto" }
        ListElement { label: "英语"; code: "en" }
        ListElement { label: "中文"; code: "zh" }
        ListElement { label: "日语"; code: "ja" }
        ListElement { label: "韩语"; code: "ko" }
        ListElement { label: "法语"; code: "fr" }
        ListElement { label: "德语"; code: "de" }
        ListElement { label: "西班牙语"; code: "es" }
        ListElement { label: "俄语"; code: "ru" }
        ListElement { label: "阿拉伯语"; code: "ar" }
    }

    function displayNameForPath(path) {
        const cleanPath = path.toString()
        const name = cleanPath.split("/").pop()
        return decodeURIComponent(name)
    }

    function addPlaybackHistory(path) {
        const cleanPath = path.toString()
        if (cleanPath.length === 0) {
            return
        }

        for (let i = 0; i < playbackHistoryModel.count; i++) {
            if (playbackHistoryModel.get(i).path === cleanPath) {
                playbackHistoryModel.remove(i)
                break
            }
        }

        playbackHistoryModel.insert(0, {
            title: displayNameForPath(cleanPath),
            path: cleanPath,
            at: Qt.formatTime(new Date(), "hh:mm:ss")
        })

        if (playbackHistoryModel.count > 30) {
            playbackHistoryModel.remove(playbackHistoryModel.count - 1)
        }
    }

    function addSubtitleHistory(path, sourceVideoPath, languageCode, baseSubtitlePath) {
        const cleanPath = path.toString()
        if (cleanPath.length === 0) {
            return
        }
        const cleanSourceVideo = (sourceVideoPath && sourceVideoPath.toString().length > 0)
            ? sourceVideoPath.toString()
            : mediaPlayer.source.toString()
        const langCode = languageCode && languageCode.toString().length > 0 ? languageCode.toString() : "orig"
        const cleanBaseSubtitlePath = (baseSubtitlePath && baseSubtitlePath.toString().length > 0)
            ? baseSubtitlePath.toString()
            : cleanPath

        for (let i = 0; i < subtitleHistoryModel.count; i++) {
            const item = subtitleHistoryModel.get(i)
            if (item.path === cleanPath) {
                subtitleHistoryModel.remove(i)
                break
            }
        }

        subtitleHistoryModel.insert(0, {
            title: displayNameForPath(cleanPath),
            path: cleanPath,
            sourceVideo: cleanSourceVideo,
            langCode: langCode,
            basePath: cleanBaseSubtitlePath,
            at: Qt.formatTime(new Date(), "hh:mm:ss")
        })

        if (subtitleHistoryModel.count > 30) {
            subtitleHistoryModel.remove(subtitleHistoryModel.count - 1)
        }
    }

    function playFromHistory(path) {
        const cleanPath = path.toString()
        if (cleanPath.length === 0) {
            return
        }

        mediaPlayer.source = cleanPath
        root.currentMediaTitle = root.displayNameForPath(cleanPath)
        root.addPlaybackHistory(cleanPath)
        mediaPlayer.play()
        root.statusText = "正在播放: " + root.currentMediaTitle
    }

    function findSubtitleVariant(basePath, languageCode) {
        const cleanBase = basePath ? basePath.toString() : ""
        const cleanLang = languageCode ? languageCode.toString() : "orig"
        for (let i = 0; i < subtitleHistoryModel.count; i++) {
            const item = subtitleHistoryModel.get(i)
            if (item.basePath === cleanBase && item.langCode === cleanLang) {
                return item
            }
        }
        return null
    }

    function requestSubtitleLanguage(path, sourceVideoPath, basePath, currentLang) {
        const targetLang = subtitleLanguageModel.get(subtitleLanguageCombo.currentIndex).code
        if (targetLang === "orig" || targetLang === currentLang) {
            root.loadSubtitleFromPath(path, sourceVideoPath)
            return
        }

        const cleanBase = basePath && basePath.toString().length > 0 ? basePath.toString() : path.toString()
        const existing = root.findSubtitleVariant(cleanBase, targetLang)
        if (existing) {
            root.loadSubtitleFromPath(existing.path, existing.sourceVideo)
            return
        }

        root.subtitleTranslateActive = true
        root.subtitleTranslateProgress = 0
        root.subtitleTranslateTarget = targetLang
        root.pendingTranslateSourceVideo = sourceVideoPath ? sourceVideoPath.toString() : mediaPlayer.source.toString()
        root.pendingTranslateBasePath = cleanBase
        whisperTranscriber.translateSubtitle(
            cleanBase,
            subtitleSourceLanguageModel.get(subtitleSourceLanguageCombo.currentIndex).code,
            targetLang,
            appSettings.miniMaxApiKey
        )
    }

    function translateActiveSubtitle() {
        if (!root.activeSubtitlePath) {
            root.showDebugToast("请先在列表中点击加载一个字幕")
            return
        }

        let activeItem = null
        for (let i = 0; i < subtitleHistoryModel.count; i++) {
            if (subtitleHistoryModel.get(i).path === root.activeSubtitlePath) {
                activeItem = subtitleHistoryModel.get(i)
                break
            }
        }

        if (!activeItem) {
            root.showDebugToast("未找到当前字幕信息")
            return
        }

        const targetLang = subtitleLanguageModel.get(subtitleLanguageCombo.currentIndex).code
        if (targetLang === "orig") {
            root.showDebugToast("请选择目标翻译语言")
            return
        }

        root.requestSubtitleLanguage(activeItem.path, activeItem.sourceVideo, activeItem.basePath, activeItem.langCode)
    }

    function resetPlayerToIdle() {
        mediaPlayer.stop()
        mediaPlayer.source = ""
        root.currentMediaTitle = ""
        root.loadedSubtitleCues = []
        root.activeSubtitlePath = ""
        root.currentSubtitleIndex = -1
        root.currentSubtitleText = ""
        root.statusText = "点击加载视频"
    }

    function startSubtitleTranscription(modelName) {
        const model = modelName && modelName.length > 0 ? modelName : "base"
        root.selectedWhisperModel = model
        root.subtitleTaskActive = true
        root.subtitleTaskProgress = 0
        root.subtitleTaskEtaSeconds = -1
        root.statusText = "正在生成字幕(" + model + ")..."
        whisperTranscriber.transcribeVideo(mediaPlayer.source, model)
    }

    function applyTranscriptionThreadSetting(threads) {
        const normalized = Math.max(0, Math.floor(threads))
        appSettings.transcriptionThreads = normalized
        whisperTranscriber.setTranscriptionThreads(normalized)
        if (normalized === 0) {
            root.showDebugToast("转写线程: 自动")
        } else {
            root.showDebugToast("转写线程: " + normalized)
        }
    }

    function ensureSubtitleDependenciesReady() {
        const deps = whisperTranscriber.checkRuntimeDependencies()
        const ok = deps && deps["ok"] === true
        if (ok) {
            return true
        }
        const message = deps && deps["message"] ? deps["message"] : "字幕依赖检测失败"
        root.statusText = message
        root.showDebugToast(message)
        return false
    }

    function formatEtaSeconds(seconds) {
        if (seconds < 0) {
            return "--:--"
        }
        const mins = Math.floor(seconds / 60)
        const secs = Math.max(0, seconds % 60)
        return String(mins).padStart(2, "0") + ":" + String(secs).padStart(2, "0")
    }

    function showDebugToast(message) {
        if (!message || message.length === 0) {
            return
        }
        root.debugToastText = message
        root.debugToastVisible = true
        debugToastHideTimer.restart()
    }

    function loadSubtitleFromPath(path, sourceVideoPath) {
        const cues = whisperTranscriber.parseSrtFile(path)
        if (!cues || cues.length === 0) {
            root.statusText = "字幕加载失败或文件为空"
            return
        }
        const sourceVideo = sourceVideoPath ? sourceVideoPath.toString() : ""
        if (sourceVideo.length > 0 && mediaPlayer.source.toString() !== sourceVideo) {
            mediaPlayer.source = sourceVideo
            root.currentMediaTitle = root.displayNameForPath(sourceVideo)
            root.addPlaybackHistory(sourceVideo)
        }
        root.loadedSubtitleCues = cues
        root.activeSubtitlePath = path.toString()
        root.currentSubtitleIndex = -1
        root.currentSubtitleText = ""
        root.updateSubtitleForPosition(mediaPlayer.position)
        if (sourceVideo.length > 0) {
            mediaPlayer.play()
            root.statusText = "已加载字幕并打开视频: " + root.displayNameForPath(path)
        } else {
            root.statusText = "已加载字幕: " + root.displayNameForPath(path)
        }
    }

    function updateSubtitleForPosition(positionMs) {
        if (!root.loadedSubtitleCues || root.loadedSubtitleCues.length === 0) {
            root.currentSubtitleText = ""
            return
        }

        let left = 0
        let right = root.loadedSubtitleCues.length - 1
        let matchedIndex = -1

        while (left <= right) {
            const mid = Math.floor((left + right) / 2)
            const cue = root.loadedSubtitleCues[mid]
            const startMs = Number(cue.startMs)
            const endMs = Number(cue.endMs)
            if (positionMs < startMs) {
                right = mid - 1
            } else if (positionMs > endMs) {
                left = mid + 1
            } else {
                matchedIndex = mid
                break
            }
        }

        if (matchedIndex >= 0) {
            root.currentSubtitleIndex = matchedIndex
            root.currentSubtitleText = root.loadedSubtitleCues[matchedIndex].text
        } else {
            root.currentSubtitleIndex = -1
            root.currentSubtitleText = ""
        }
    }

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

    function canStartWindowDrag(x, y) {
        if (!root.hasMedia) {
            return false
        }

        const topBlocked = topRevealZone.height
        const bottomBlocked = 120
        const rightBlocked = rightMenuPanel.width

        if (y <= topBlocked) {
            return false
        }
        if (y >= (root.height - bottomBlocked)) {
            return false
        }
        if (x >= (root.width - rightBlocked)) {
            return false
        }
        return true
    }

    function applyAiEditCommand(prompt) {
        const text = prompt.trim()
        if (text.length === 0) {
            return "请输入 AI 编辑指令"
        }
        if (!root.hasMedia) {
            return "请先打开一个视频"
        }

        let handled = false

        const fastForwardMatch = text.match(/快进\s*(\d+)/)
        if (fastForwardMatch) {
            const seconds = Math.max(1, parseInt(fastForwardMatch[1], 10))
            mediaPlayer.position = Math.min(mediaPlayer.duration, mediaPlayer.position + seconds * 1000)
            root.statusText = "AI 编辑: 快进 " + seconds + " 秒"
            handled = true
        }

        const rewindMatch = text.match(/(后退|回退|快退)\s*(\d+)/)
        if (!handled && rewindMatch) {
            const seconds = Math.max(1, parseInt(rewindMatch[2], 10))
            mediaPlayer.position = Math.max(0, mediaPlayer.position - seconds * 1000)
            root.statusText = "AI 编辑: 回退 " + seconds + " 秒"
            handled = true
        }

        if (!handled && (text.indexOf("静音") !== -1 || text.indexOf("mute") !== -1)) {
            mediaPlayer.audioOutput.volume = 0
            root.statusText = "AI 编辑: 已静音"
            handled = true
        }

        if (!handled && (text.indexOf("恢复音量") !== -1 || text.indexOf("取消静音") !== -1)) {
            mediaPlayer.audioOutput.volume = 0.8
            root.statusText = "AI 编辑: 音量已恢复"
            handled = true
        }

        if (!handled && (text.indexOf("加速") !== -1 || text.indexOf("快放") !== -1)) {
            mediaPlayer.playbackRate = 1.5
            root.statusText = "AI 编辑: 已切换 1.5x"
            handled = true
        }

        if (!handled && (text.indexOf("慢放") !== -1 || text.indexOf("减速") !== -1)) {
            mediaPlayer.playbackRate = 0.75
            root.statusText = "AI 编辑: 已切换 0.75x"
            handled = true
        }

        if (!handled && (text.indexOf("正常速度") !== -1 || text.indexOf("原速") !== -1)) {
            mediaPlayer.playbackRate = 1.0
            root.statusText = "AI 编辑: 已恢复 1.0x"
            handled = true
        }

        if (!handled) {
            root.statusText = "AI 编辑: 暂不支持该指令（已记录）"
        }
        return root.statusText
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
        onMediaStatusChanged: {
            if (mediaStatus === MediaPlayer.EndOfMedia && root.currentMediaTitle.length > 0) {
                root.resetPlayerToIdle()
            }
        }
        onPositionChanged: function(pos) {
            root.updateSubtitleForPosition(pos)
        }
    }

    Connections {
        target: whisperTranscriber
        function onTranscriptionSucceeded(subtitlePath) {
            root.statusText = "字幕已生成: " + subtitlePath
            root.addSubtitleHistory(subtitlePath, mediaPlayer.source, "orig", subtitlePath)
            root.subtitleTaskProgress = 100
            root.subtitleTaskEtaSeconds = 0
            root.subtitleTaskActive = false
        }
        function onTranscriptionFailed(errorMessage) {
            root.statusText = "字幕生成失败: " + errorMessage
            root.subtitleTaskActive = false
        }
        function onTranscriptionProgress(percent, etaSeconds) {
            root.subtitleTaskActive = true
            root.subtitleTaskProgress = percent
            root.subtitleTaskEtaSeconds = etaSeconds
        }
        function onDebugMessage(message) {
            root.showDebugToast(message)
        }
        function onTranslationProgress(percent) {
            root.subtitleTranslateActive = true
            root.subtitleTranslateProgress = percent
        }
        function onTranslationSucceeded(subtitlePath, targetLanguage) {
            root.subtitleTranslateActive = false
            root.subtitleTranslateProgress = 100
            root.addSubtitleHistory(subtitlePath, root.pendingTranslateSourceVideo, targetLanguage, root.pendingTranslateBasePath)
            root.loadSubtitleFromPath(subtitlePath, root.pendingTranslateSourceVideo)
            root.statusText = "字幕翻译完成(" + targetLanguage + "): " + root.displayNameForPath(subtitlePath)
            root.showDebugToast(root.statusText)
        }
        function onTranslationFailed(errorMessage) {
            root.subtitleTranslateActive = false
            if (errorMessage.indexOf("已停止") !== -1) {
                root.statusText = "字幕翻译已停止"
            } else {
                root.statusText = "字幕翻译失败: " + errorMessage
            }
            root.showDebugToast(root.statusText)
        }
    }

    Timer {
        id: debugToastHideTimer
        interval: 3200
        repeat: false
        onTriggered: root.debugToastVisible = false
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

        Menu {
            title: "设置"
            Action {
                text: "MiniMax API Key..."
                onTriggered: miniMaxKeyDialog.open()
            }
            MenuSeparator {}
            Menu {
                title: "转写线程数"
                Action {
                    text: "自动"
                    checkable: true
                    checked: appSettings.transcriptionThreads === 0
                    onTriggered: root.applyTranscriptionThreadSetting(0)
                }
                Action {
                    text: "4"
                    checkable: true
                    checked: appSettings.transcriptionThreads === 4
                    onTriggered: root.applyTranscriptionThreadSetting(4)
                }
                Action {
                    text: "6"
                    checkable: true
                    checked: appSettings.transcriptionThreads === 6
                    onTriggered: root.applyTranscriptionThreadSetting(6)
                }
                Action {
                    text: "8"
                    checkable: true
                    checked: appSettings.transcriptionThreads === 8
                    onTriggered: root.applyTranscriptionThreadSetting(8)
                }
                Action {
                    text: "10"
                    checkable: true
                    checked: appSettings.transcriptionThreads === 10
                    onTriggered: root.applyTranscriptionThreadSetting(10)
                }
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
            root.addPlaybackHistory(selectedVideo)
            const autoSubtitlePath = whisperTranscriber.subtitlePathForVideo(selectedVideo)
            if (autoSubtitlePath.length > 0 && whisperTranscriber.subtitleExistsForVideo(selectedVideo)) {
                root.addSubtitleHistory(autoSubtitlePath, selectedVideo, "orig", autoSubtitlePath)
            }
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

        Rectangle {
            visible: root.currentSubtitleText.length > 0
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: controlsPanel.top
            anchors.bottomMargin: 18
            width: Math.min(parent.width * 0.72, 860)
            height: subtitleText.implicitHeight + 18
            radius: 10
            color: "#8f000000"
            z: 40

            Text {
                id: subtitleText
                anchors.fill: parent
                anchors.margins: 9
                text: root.currentSubtitleText
                color: "#f6f8fc"
                wrapMode: Text.Wrap
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                font.pixelSize: 19
                font.weight: Font.Medium
            }
        }

        Rectangle {
            visible: root.debugToastVisible
            anchors.right: parent.right
            anchors.rightMargin: rightMenuPanel.width + 14
            anchors.top: parent.top
            anchors.topMargin: 20
            width: Math.min(parent.width * 0.42, 480)
            height: debugToastLabel.implicitHeight + 16
            radius: 10
            color: "#dd152034"
            border.width: 1
            border.color: "#66d9e7ff"
            z: 90

            Label {
                id: debugToastLabel
                anchors.fill: parent
                anchors.margins: 8
                text: root.debugToastText
                color: "#eff4ff"
                wrapMode: Text.Wrap
                font.pixelSize: 12
            }
        }

        Rectangle {
            id: rightMenuPanel
            property bool popupOpen: subtitleLanguageCombo.popup.visible || subtitleSourceLanguageCombo.popup.visible
            property bool expanded: rightPanelHover.hovered || popupOpen
            width: expanded ? 284 : 42
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.right: parent.right
            anchors.topMargin: 0
            anchors.bottomMargin: 0
            anchors.rightMargin: 0
            color: "transparent"
            z: 25
            clip: true

            Behavior on width {
                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
            }

            HoverHandler {
                id: rightPanelHover
            }

            ShaderEffectSource {
                id: rightMenuBlurSource
                anchors.fill: parent
                sourceItem: videoOut
                sourceRect: Qt.rect(rightMenuPanel.x, rightMenuPanel.y, rightMenuPanel.width, rightMenuPanel.height)
                live: true
                visible: false
            }

            Rectangle {
                id: rightMenuMask
                anchors.fill: parent
                color: "#ffffffff"
                visible: false
            }

            MultiEffect {
                anchors.fill: parent
                source: rightMenuBlurSource
                autoPaddingEnabled: false
                blurEnabled: true
                blur: 0.75
                blurMax: 48
                saturation: -0.15
                brightness: 0.12
                maskEnabled: true
                maskSource: rightMenuMask
                maskThresholdMin: 0.5
                maskSpreadAtMin: 1.0
            }

            Rectangle {
                anchors.fill: parent
                color: "#6611151d"
                border.width: 0
            }

            Column {
                anchors.fill: parent
                anchors.margins: 12
                spacing: 10

                Item {
                    width: parent.width
                    height: 24

                    Rectangle {
                        id: searchArrowButton
                        visible: rightMenuPanel.expanded
                        width: 30
                        height: 22
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        radius: 7
                        color: searchArrowMouseArea.pressed ? "#45ffffff"
                                                           : (searchArrowMouseArea.containsMouse ? "#2fffffff" : "#20ffffff")
                        border.width: 1
                        border.color: "#44ffffff"

                        Canvas {
                            anchors.centerIn: parent
                            width: 14
                            height: 12
                            antialiasing: true
                            onPaint: {
                                const ctx = getContext("2d")
                                ctx.reset()
                                ctx.clearRect(0, 0, width, height)
                                ctx.strokeStyle = "#dce6f7"
                                ctx.lineWidth = 1.4
                                ctx.lineCap = "round"
                                ctx.lineJoin = "round"

                                // Search circle + arrow tail
                                ctx.beginPath()
                                ctx.arc(4.5, 4.5, 3.2, 0, Math.PI * 2)
                                ctx.stroke()
                                ctx.beginPath()
                                ctx.moveTo(7.2, 7.2)
                                ctx.lineTo(10.2, 10.2)
                                ctx.stroke()

                                // Right arrow
                                ctx.beginPath()
                                ctx.moveTo(7, 2.5)
                                ctx.lineTo(12, 6)
                                ctx.lineTo(7, 9.5)
                                ctx.stroke()
                            }
                        }

                        MouseArea {
                            id: searchArrowMouseArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.statusText = "右侧搜索功能入口已触发"
                        }
                    }
                }

                Item {
                    visible: rightMenuPanel.expanded
                    width: parent.width
                    height: 26

                    Label {
                        text: "播放历史"
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        color: "#eef3ff"
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                    }

                    Rectangle {
                        id: clearHistoryButton
                        width: 28
                        height: 22
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        radius: 7
                        color: clearHistoryMouseArea.pressed ? "#45ffffff"
                                                           : (clearHistoryMouseArea.containsMouse ? "#2fffffff" : "#20ffffff")
                        border.width: 1
                        border.color: "#44ffffff"

                        Canvas {
                            anchors.centerIn: parent
                            width: 12
                            height: 12
                            antialiasing: true
                            onPaint: {
                                const ctx = getContext("2d")
                                ctx.reset()
                                ctx.clearRect(0, 0, width, height)
                                ctx.strokeStyle = "#dce6f7"
                                ctx.lineWidth = 1.3
                                ctx.lineCap = "round"

                                // Eraser-ish clear history icon
                                ctx.beginPath()
                                ctx.moveTo(2, 8)
                                ctx.lineTo(7, 3)
                                ctx.lineTo(10, 6)
                                ctx.lineTo(5, 11)
                                ctx.closePath()
                                ctx.stroke()

                                ctx.beginPath()
                                ctx.moveTo(7, 3)
                                ctx.lineTo(5, 1)
                                ctx.stroke()
                            }
                        }

                        MouseArea {
                            id: clearHistoryMouseArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: playbackHistoryModel.clear()
                        }
                    }
                }

                Rectangle {
                    visible: rightMenuPanel.expanded
                    width: parent.width
                    height: (parent.height - 56) / 2
                    radius: 10
                    color: "#2a10161d"
                    border.width: 1
                    border.color: "#2dffffff"

                    ListView {
                        anchors.fill: parent
                        anchors.margins: 8
                        clip: true
                        model: playbackHistoryModel
                        spacing: 6
                        delegate: Rectangle {
                            width: ListView.view.width
                            height: 44
                            radius: 8
                            color: historyItemMouseArea.containsMouse ? "#3b2a3a56" : "#2a1b2330"
                            border.width: historyItemMouseArea.containsMouse ? 1 : 0
                            border.color: "#5ad9e7ff"

                            Column {
                                anchors.fill: parent
                                anchors.margins: 8
                                spacing: 2

                                Label {
                                    width: parent.width
                                    text: title
                                    color: "#e8eefc"
                                    elide: Text.ElideRight
                                    font.pixelSize: 12
                                }
                                Label {
                                    text: at
                                    color: "#9facbf"
                                    font.pixelSize: 11
                                }
                            }

                            MouseArea {
                                id: historyItemMouseArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onDoubleClicked: root.playFromHistory(path)
                            }
                        }

                        Label {
                            visible: playbackHistoryModel.count === 0
                            anchors.centerIn: parent
                            text: "暂无播放记录"
                            color: "#95a3b8"
                            font.pixelSize: 12
                        }
                    }
                }

                Label {
                    visible: rightMenuPanel.expanded
                    text: "字幕列表"
                    color: "#eef3ff"
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }

                Rectangle {
                    visible: rightMenuPanel.expanded
                    width: parent.width
                    height: (parent.height - 56) / 2
                    radius: 10
                    color: "#2a10161d"
                    border.width: 1
                    border.color: "#2dffffff"

                    Column {
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 6

                        Row {
                            width: parent.width
                            height: 30
                            spacing: 6

                            ComboBox {
                                id: subtitleSourceLanguageCombo
                                width: 86
                                height: 28
                                model: subtitleSourceLanguageModel
                                textRole: "label"
                                currentIndex: 0
                                enabled: true
                                palette.text: "#eef3ff"
                                palette.buttonText: "#eef3ff"
                                palette.window: "#1c2433"
                                palette.base: "#1c2433"
                                palette.highlight: "#3a4a66"
                                palette.highlightedText: "#ffffff"
                            }

                            Label {
                                width: 14
                                height: 28
                                text: "→"
                                color: "#c8d8ee"
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                font.pixelSize: 14
                                font.weight: Font.DemiBold
                            }

                            ComboBox {
                                id: subtitleLanguageCombo
                                width: 80
                                height: 28
                                model: subtitleLanguageModel
                                textRole: "label"
                                currentIndex: 0
                                palette.text: "#eef3ff"
                                palette.buttonText: "#eef3ff"
                                palette.window: "#1c2433"
                                palette.base: "#1c2433"
                                palette.highlight: "#3a4a66"
                                palette.highlightedText: "#ffffff"
                            }

                            Rectangle {
                                width: 46
                                height: 28
                                radius: 4
                                color: root.subtitleTranslateActive
                                    ? (translateMouseArea.pressed ? "#a8e35b5b" : (translateMouseArea.containsMouse ? "#88d44c4c" : "#66c73f3f"))
                                    : (translateMouseArea.pressed ? "#50ffffff" : (translateMouseArea.containsMouse ? "#30ffffff" : "#1affffff"))
                                border.width: 1
                                border.color: root.subtitleTranslateActive ? "#e6ffb0b0" : "#40ffffff"

                                Text {
                                    anchors.centerIn: parent
                                    text: root.subtitleTranslateActive ? "停止" : "翻译"
                                    color: "#eef3ff"
                                    font.pixelSize: 12
                                }

                                MouseArea {
                                    id: translateMouseArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (root.subtitleTranslateActive) {
                                            whisperTranscriber.cancelTranslation()
                                        } else {
                                            root.translateActiveSubtitle()
                                        }
                                    }
                                }
                            }
                        }

                        ListView {
                        width: parent.width
                        height: parent.height - 36
                        clip: true
                        model: subtitleHistoryModel
                        spacing: 6
                        header: Rectangle {
                            visible: root.subtitleTaskActive || root.subtitleTranslateActive
                            width: ListView.view.width
                            height: (root.subtitleTaskActive || root.subtitleTranslateActive) ? 54 : 0
                            radius: 8
                            color: "#3a233654"
                            border.width: 1
                            border.color: "#68d9e7ff"

                            Column {
                                anchors.fill: parent
                                anchors.margins: 8
                                spacing: 4

                                Label {
                                    width: parent.width
                                    text: root.subtitleTaskActive
                                        ? ("转写中  " + root.subtitleTaskProgress + "%    剩余 " + root.formatEtaSeconds(root.subtitleTaskEtaSeconds))
                                        : ("翻译中(" + root.subtitleTranslateTarget + ")  " + root.subtitleTranslateProgress + "%")
                                    color: "#e8eefc"
                                    font.pixelSize: 11
                                }

                                Rectangle {
                                    width: parent.width
                                    height: 6
                                    radius: 3
                                    color: "#22344666"

                                    Rectangle {
                                        width: parent.width * ((root.subtitleTaskActive ? root.subtitleTaskProgress : root.subtitleTranslateProgress) / 100.0)
                                        height: parent.height
                                        radius: 3
                                        color: "#7be7ff"
                                    }
                                }
                            }
                        }
                        delegate: Rectangle {
                            width: ListView.view.width
                            height: 44
                            radius: 8
                            color: subtitleItemMouseArea.containsMouse ? "#3b2a3a56" : "#2a1b2330"
                            border.width: activeSubtitlePath === path ? 1 : 0
                            border.color: "#7be7ff"

                            Column {
                                anchors.fill: parent
                                anchors.margins: 8
                                spacing: 2

                                Label {
                                    width: parent.width - 28
                                    text: title + (langCode && langCode !== "orig" ? (" · " + langCode.toUpperCase()) : "")
                                    color: "#e8eefc"
                                    elide: Text.ElideRight
                                    font.pixelSize: 12
                                }
                                Label {
                                    text: at
                                    color: "#9facbf"
                                    font.pixelSize: 11
                                }
                            }

                            MouseArea {
                                id: subtitleItemMouseArea
                                anchors.left: parent.left
                                anchors.right: deleteSubtitleButton.left
                                anchors.top: parent.top
                                anchors.bottom: parent.bottom
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.loadSubtitleFromPath(path, sourceVideo)
                            }

                            Rectangle {
                                id: deleteSubtitleButton
                                width: 20
                                height: 20
                                radius: 6
                                anchors.right: parent.right
                                anchors.rightMargin: 6
                                anchors.verticalCenter: parent.verticalCenter
                                color: deleteSubtitleMouseArea.pressed ? "#52ff6f6f"
                                                                      : (deleteSubtitleMouseArea.containsMouse ? "#42ff6f6f" : "#22ffffff")
                                border.width: 1
                                border.color: "#55ffffff"

                                Text {
                                    anchors.centerIn: parent
                                    text: "×"
                                    color: "#f3f6ff"
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    id: deleteSubtitleMouseArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        const deleted = whisperTranscriber.deleteSubtitleFile(path)
                                        if (deleted) {
                                            subtitleHistoryModel.remove(index)
                                            if (root.activeSubtitlePath === path) {
                                                root.activeSubtitlePath = ""
                                                root.loadedSubtitleCues = []
                                                root.currentSubtitleText = ""
                                                root.currentSubtitleIndex = -1
                                            }
                                            root.statusText = "已删除字幕: " + root.displayNameForPath(path)
                                        } else {
                                            root.statusText = "删除字幕失败"
                                        }
                                    }
                                }
                            }
                        }

                        Label {
                            visible: subtitleHistoryModel.count === 0
                            anchors.centerIn: parent
                            text: "暂无字幕文件"
                            color: "#95a3b8"
                            font.pixelSize: 12
                        }
                    }
                    }
                }
            }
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

        MouseArea {
            id: windowDragMouseArea
            anchors.fill: parent
            z: 18
            enabled: root.hasMedia
            acceptedButtons: Qt.LeftButton
            pressAndHoldInterval: 130
            cursorShape: Qt.ArrowCursor

            property point clickPos: "0,0"
            property bool isDragging: false

            onPressed: function(mouse) {
                clickPos = Qt.point(mouse.x, mouse.y)
                isDragging = false
            }

            onPressAndHold: function(mouse) {
                if (root.canStartWindowDrag(mouse.x, mouse.y)) {
                    isDragging = true
                }
            }

            onPositionChanged: function(mouse) {
                if (isDragging && pressed) {
                    root.x += mouse.x - clickPos.x
                    root.y += mouse.y - clickPos.y
                }
            }

            onReleased: {
                isDragging = false
            }
        }

        Item {
            id: topBorderDragZone
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.topMargin: -38
            height: 45
            z: 26

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton
                preventStealing: true
                cursorShape: Qt.ArrowCursor

                property point clickPos: Qt.point(0, 0)

                onPressed: function(mouse) {
                    clickPos = Qt.point(mouse.x, mouse.y)
                }

                onPositionChanged: function(mouse) {
                    if (pressed) {
                        root.x += mouse.x - clickPos.x
                        root.y += mouse.y - clickPos.y
                    }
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
            opacity: (!root.hasMedia || root.overlaysShown) ? 1 : 0
            scale: (!root.hasMedia || root.overlaysShown) ? 1 : 0.97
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

            Row {
                id: topButtonsRow
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.top: parent.top
                anchors.topMargin: 10
                spacing: 9
                property bool symbolsVisible: trafficLightsHover.hovered

                HoverHandler {
                    id: trafficLightsHover
                }

                Rectangle {
                    width: 12
                    height: 12
                    radius: 6
                    color: "#ff5f57"
                    border.width: 1
                    border.color: "#df4742"

                    Canvas {
                        anchors.fill: parent
                        visible: topButtonsRow.symbolsVisible
                        antialiasing: true
                        onPaint: {
                            const ctx = getContext("2d")
                            ctx.reset()
                            ctx.clearRect(0, 0, width, height)
                            ctx.strokeStyle = "#4f120f"
                            ctx.lineWidth = 1.15
                            ctx.lineCap = "round"
                            ctx.beginPath()
                            ctx.moveTo(width * 0.30, height * 0.30)
                            ctx.lineTo(width * 0.70, height * 0.70)
                            ctx.moveTo(width * 0.70, height * 0.30)
                            ctx.lineTo(width * 0.30, height * 0.70)
                            ctx.stroke()
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.close()
                    }
                }

                Rectangle {
                    width: 12
                    height: 12
                    radius: 6
                    color: "#febc2e"
                    border.width: 1
                    border.color: "#df9f23"

                    Canvas {
                        anchors.fill: parent
                        visible: topButtonsRow.symbolsVisible
                        antialiasing: true
                        onPaint: {
                            const ctx = getContext("2d")
                            ctx.reset()
                            ctx.clearRect(0, 0, width, height)
                            ctx.strokeStyle = "#5a3d0b"
                            ctx.lineWidth = 1.15
                            ctx.lineCap = "round"
                            ctx.beginPath()
                            ctx.moveTo(width * 0.28, height * 0.50)
                            ctx.lineTo(width * 0.72, height * 0.50)
                            ctx.stroke()
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.showMinimized()
                    }
                }

                Rectangle {
                    width: 12
                    height: 12
                    radius: 6
                    color: "#28c840"
                    border.width: 1
                    border.color: "#1ead33"

                    Canvas {
                        anchors.fill: parent
                        visible: topButtonsRow.symbolsVisible
                        antialiasing: true
                        onPaint: {
                            const ctx = getContext("2d")
                            ctx.reset()
                            ctx.clearRect(0, 0, width, height)
                            ctx.strokeStyle = "#124f1b"
                            ctx.lineWidth = 1.15
                            ctx.lineCap = "round"
                            ctx.beginPath()
                            ctx.moveTo(width * 0.28, height * 0.50)
                            ctx.lineTo(width * 0.72, height * 0.50)
                            ctx.moveTo(width * 0.50, height * 0.28)
                            ctx.lineTo(width * 0.50, height * 0.72)
                            ctx.stroke()
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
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

                    Rectangle {
                        id: aiEditButton
                        width: 44
                        height: 36
                        radius: 10
                        color: aiEditButtonMouseArea.pressed ? "#f2ffffff"
                                                            : (aiEditButtonMouseArea.containsMouse ? "#deffffff" : "#c8ffffff")
                        border.width: 1
                        border.color: "#f5ffffff"
                        opacity: root.hasMedia ? 1 : 0.45

                        Canvas {
                            anchors.centerIn: parent
                            width: 16
                            height: 16
                            antialiasing: true
                            onPaint: {
                                const ctx = getContext("2d")
                                ctx.reset()
                                ctx.clearRect(0, 0, width, height)
                                ctx.strokeStyle = "#1c2433"
                                ctx.fillStyle = "#1c2433"
                                ctx.lineWidth = 2
                                ctx.lineCap = "round"

                                // Wand body
                                ctx.beginPath()
                                ctx.moveTo(3, 13)
                                ctx.lineTo(11, 5)
                                ctx.stroke()

                                // Sparkle star
                                ctx.beginPath()
                                ctx.moveTo(12, 1)
                                ctx.lineTo(12, 5)
                                ctx.moveTo(10, 3)
                                ctx.lineTo(14, 3)
                                ctx.moveTo(10.7, 1.7)
                                ctx.lineTo(13.3, 4.3)
                                ctx.moveTo(13.3, 1.7)
                                ctx.lineTo(10.7, 4.3)
                                ctx.stroke()
                            }
                        }

                        MouseArea {
                            id: aiEditButtonMouseArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            enabled: root.hasMedia
                            onClicked: {
                                aiEditorPanel.visible = true
                                aiPromptInput.forceActiveFocus()
                            }
                        }
                    }

                    Rectangle {
                        id: subtitleButton
                        x: aiEditButton.width + 10
                        width: 44
                        height: 36
                        property real wavePhase: 0
                        radius: 10
                        color: subtitleButtonMouseArea.pressed ? "#f2ffffff"
                                                              : (subtitleButtonMouseArea.containsMouse ? "#deffffff" : "#c8ffffff")
                        border.width: 1
                        border.color: "#f5ffffff"
                        opacity: root.hasMedia ? 1 : 0.45

                        NumberAnimation on wavePhase {
                            running: root.subtitleJobRunning
                            loops: Animation.Infinite
                            from: 0
                            to: Math.PI * 2
                            duration: 900
                        }

                        Canvas {
                            anchors.centerIn: parent
                            width: 20
                            height: 14
                            antialiasing: true
                            onPaint: {
                                const ctx = getContext("2d")
                                ctx.reset()
                                ctx.clearRect(0, 0, width, height)
                                ctx.strokeStyle = "#1c2433"
                                ctx.lineWidth = 1.5
                                ctx.strokeRect(1, 1, width - 2, height - 3)
                                ctx.font = "bold 8px sans-serif"
                                ctx.fillStyle = "#1c2433"
                                ctx.textAlign = "center"
                                ctx.textBaseline = "middle"
                                ctx.fillText("CC", width / 2, height / 2)
                            }
                        }

                        Canvas {
                            id: subtitleWaveOverlay
                            anchors.fill: parent
                            anchors.margins: 5
                            visible: root.subtitleJobRunning
                            antialiasing: true
                            onPaint: {
                                const ctx = getContext("2d")
                                ctx.reset()
                                ctx.clearRect(0, 0, width, height)
                                ctx.strokeStyle = "#1c2433"
                                ctx.lineWidth = 1.6
                                ctx.lineCap = "round"

                                const waveCount = 3
                                const amplitude = 1.5
                                const periods = 1.25
                                for (let row = 0; row < waveCount; row++) {
                                    const y = ((row + 1) * height) / (waveCount + 1)
                                    const phase = subtitleButton.wavePhase + row * 0.9
                                    ctx.beginPath()
                                    for (let x = 0; x <= width; x++) {
                                        const angle = (x / width) * (Math.PI * 2 * periods) + phase
                                        const py = y + Math.sin(angle) * amplitude
                                        if (x === 0) {
                                            ctx.moveTo(x, py)
                                        } else {
                                            ctx.lineTo(x, py)
                                        }
                                    }
                                    ctx.stroke()
                                }
                            }
                        }

                        onWavePhaseChanged: subtitleWaveOverlay.requestPaint()

                        MouseArea {
                            id: subtitleButtonMouseArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            enabled: root.hasMedia && !root.subtitleJobRunning
                            onClicked: {
                                if (!root.ensureSubtitleDependenciesReady()) {
                                    return
                                }
                                subtitleModelPanel.visible = true
                            }
                        }
                    }

                    Rectangle {
                        id: playButton
                        x: subtitleButton.x + subtitleButton.width + 10
                        width: 44
                        height: 36
                        radius: 10
                        color: playButtonMouseArea.pressed ? "#f2ffffff"
                                                          : (playButtonMouseArea.containsMouse ? "#deffffff" : "#c8ffffff")
                        border.width: 1
                        border.color: "#f5ffffff"
                        opacity: root.hasMedia ? 1 : 0.45

                        Canvas {
                            id: playGlyph
                            anchors.centerIn: parent
                            width: 14
                            height: 14
                            antialiasing: true

                            onPaint: {
                                const ctx = getContext("2d")
                                ctx.reset()
                                ctx.clearRect(0, 0, width, height)
                                ctx.fillStyle = "#1c2433"

                                if (mediaPlayer.playbackState === MediaPlayer.PlayingState) {
                                    const barWidth = 4
                                    const barGap = 3
                                    ctx.fillRect(1, 1, barWidth, height - 2)
                                    ctx.fillRect(1 + barWidth + barGap, 1, barWidth, height - 2)
                                } else {
                                    ctx.beginPath()
                                    ctx.moveTo(2, 1)
                                    ctx.lineTo(width - 1, height / 2)
                                    ctx.lineTo(2, height - 1)
                                    ctx.closePath()
                                    ctx.fill()
                                }
                            }
                        }

                        Connections {
                            target: mediaPlayer
                            function onPlaybackStateChanged() {
                                playGlyph.requestPaint()
                            }
                        }

                        MouseArea {
                            id: playButtonMouseArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            enabled: root.hasMedia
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
                    }

                    Rectangle {
                        id: subtitleModelPanel
                        visible: false
                        width: 278
                        height: 118
                        anchors.left: subtitleButton.left
                        anchors.bottom: subtitleButton.top
                        anchors.bottomMargin: 10
                        radius: 14
                        color: "#db0f1422"
                        border.width: 1
                        border.color: "#55ffffff"

                        HoverHandler {
                            id: subtitleModelHover
                        }

                        Column {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 8

                            Label {
                                text: "选择 Whisper 档位"
                                color: "#eff4ff"
                                font.pixelSize: 13
                                font.weight: Font.Medium
                            }

                            Row {
                                spacing: 6

                                Repeater {
                                    model: ["tiny", "base", "small", "medium", "large"]
                                    delegate: Rectangle {
                                        width: 46
                                        height: 26
                                        radius: 8
                                        color: modelData === root.selectedWhisperModel ? "#e0ffffff"
                                                                                       : "#36ffffff"
                                        border.width: 1
                                        border.color: modelData === root.selectedWhisperModel ? "#ffffff" : "#66ffffff"

                                        Text {
                                            anchors.centerIn: parent
                                            text: modelData
                                            color: "#1c2433"
                                            font.pixelSize: 11
                                            font.weight: Font.Medium
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                root.startSubtitleTranscription(modelData)
                                                subtitleModelPanel.visible = false
                                            }
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                width: 62
                                height: 24
                                radius: 7
                                color: subtitleModelCancelMouseArea.pressed ? "#60ffffff"
                                                                           : (subtitleModelCancelMouseArea.containsMouse ? "#4bffffff" : "#36ffffff")
                                border.width: 1
                                border.color: "#66ffffff"

                                Text {
                                    anchors.centerIn: parent
                                    text: "取消"
                                    color: "#eef3ff"
                                    font.pixelSize: 11
                                }

                                MouseArea {
                                    id: subtitleModelCancelMouseArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: subtitleModelPanel.visible = false
                                }
                            }
                        }
                    }

                    Rectangle {
                        id: aiEditorPanel
                        visible: false
                        width: Math.min(parent.width, 420)
                        height: 112
                        anchors.left: parent.left
                        anchors.bottom: parent.top
                        anchors.bottomMargin: 10
                        radius: 14
                        color: "#db0f1422"
                        border.width: 1
                        border.color: "#55ffffff"

                        HoverHandler {
                            id: aiEditorHover
                        }

                        Column {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 8

                            Label {
                                text: "AI 编辑指令"
                                color: "#eff4ff"
                                font.pixelSize: 13
                                font.weight: Font.Medium
                            }

                            TextField {
                                id: aiPromptInput
                                width: parent.width
                                placeholderText: "例如: 快进15秒 / 慢放 / 静音"
                                text: root.rewritePrompt
                                onTextChanged: root.rewritePrompt = text
                                onAccepted: {
                                    root.applyAiEditCommand(aiPromptInput.text)
                                    aiEditorPanel.visible = false
                                }
                            }

                            Row {
                                spacing: 8

                                Rectangle {
                                    width: 62
                                    height: 28
                                    radius: 8
                                    color: aiApplyButtonMouseArea.pressed ? "#f2ffffff"
                                                                          : (aiApplyButtonMouseArea.containsMouse ? "#deffffff" : "#c8ffffff")
                                    border.width: 1
                                    border.color: "#f5ffffff"

                                    Text {
                                        anchors.centerIn: parent
                                        text: "应用"
                                        color: "#1c2433"
                                        font.pixelSize: 12
                                        font.weight: Font.Medium
                                    }

                                    MouseArea {
                                        id: aiApplyButtonMouseArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.applyAiEditCommand(aiPromptInput.text)
                                            aiEditorPanel.visible = false
                                        }
                                    }
                                }

                                Rectangle {
                                    width: 62
                                    height: 28
                                    radius: 8
                                    color: aiCloseButtonMouseArea.pressed ? "#60ffffff"
                                                                          : (aiCloseButtonMouseArea.containsMouse ? "#4bffffff" : "#36ffffff")
                                    border.width: 1
                                    border.color: "#66ffffff"

                                    Text {
                                        anchors.centerIn: parent
                                        text: "取消"
                                        color: "#eef3ff"
                                        font.pixelSize: 12
                                    }

                                    MouseArea {
                                        id: aiCloseButtonMouseArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: aiEditorPanel.visible = false
                                    }
                                }
                            }
                        }
                    }

                    Label {
                        id: elapsedLabel
                        anchors.left: playButton.right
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
