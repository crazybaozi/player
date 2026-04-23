#include "whispertranscriber.h"

#include <QDir>
#include <QFileInfo>
#include <QFile>
#include <QProcessEnvironment>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QThread>
#include <QtGlobal>

WhisperTranscriber::WhisperTranscriber(QObject *parent) : QObject(parent) {
    m_process.setProcessChannelMode(QProcess::SeparateChannels);
    m_translateProcess.setProcessChannelMode(QProcess::SeparateChannels);

    connect(&m_process, &QProcess::readyReadStandardOutput, this, &WhisperTranscriber::parseProcessOutput);
    connect(&m_process, &QProcess::readyReadStandardError, this, &WhisperTranscriber::parseProcessOutput);

    connect(
        &m_process,
        &QProcess::finished,
        this,
        [this](int exitCode, QProcess::ExitStatus exitStatus) {
            m_running = false;
            emit runningChanged();

            const QString combinedOutput = (
                QString::fromUtf8(m_outputBuffer)
                + QString::fromUtf8(m_process.readAllStandardOutput())
                + QString::fromUtf8(m_process.readAllStandardError())
            ).trimmed();
            m_outputBuffer.clear();

            if (exitStatus != QProcess::NormalExit || exitCode != 0) {
                if (m_usingFasterWhisper && !m_legacyRetryAttempted) {
                    emit debugMessage(QStringLiteral("faster-whisper失败，自动回退到openai-whisper CLI"));
                    m_legacyRetryAttempted = true;
                    startLegacyWhisperCli();
                    return;
                }
                finishWithError(combinedOutput.isEmpty() ? QStringLiteral("Whisper 执行失败。") : combinedOutput);
                return;
            }

            const QString generatedSubtitlePath = resolveGeneratedSubtitlePath();
            if (generatedSubtitlePath.isEmpty()) {
                finishWithError(QStringLiteral("字幕生成失败，未找到输出文件。"));
                return;
            }

            QFileInfo subtitleInfo(generatedSubtitlePath);
            emit debugMessage(QStringLiteral("Whisper转写成功: %1").arg(subtitleInfo.fileName()));
            emit transcriptionSucceeded(subtitleInfo.absoluteFilePath());
        }
    );

    connect(&m_translateProcess, &QProcess::readyReadStandardOutput, this, &WhisperTranscriber::parseTranslationOutput);
    connect(&m_translateProcess, &QProcess::readyReadStandardError, this, &WhisperTranscriber::parseTranslationOutput);
    connect(
        &m_translateProcess,
        &QProcess::finished,
        this,
        [this](int exitCode, QProcess::ExitStatus exitStatus) {
            parseTranslationOutput();
            m_translating = false;
            emit translatingChanged();

            const QString mergedTail = (
                QString::fromUtf8(m_translateOutputBuffer)
                + QString::fromUtf8(m_translateProcess.readAllStandardOutput())
                + QString::fromUtf8(m_translateProcess.readAllStandardError())
            ).trimmed();
            m_translateOutputBuffer.clear();

            if (exitStatus != QProcess::NormalExit || exitCode != 0) {
                const QString details = m_translateLastError.isEmpty() ? mergedTail : m_translateLastError;
                emit translationFailed(details.isEmpty() ? QStringLiteral("字幕翻译失败。") : details);
                return;
            }

            if (!QFileInfo::exists(m_translateOutputPath)) {
                emit translationFailed(QStringLiteral("翻译未生成字幕文件。"));
                return;
            }

            emit translationProgress(100);
            emit translationSucceeded(m_translateOutputPath, m_translateTargetLanguage);
        }
    );
}

bool WhisperTranscriber::running() const {
    return m_running;
}

bool WhisperTranscriber::translating() const {
    return m_translating;
}

void WhisperTranscriber::setTranscriptionThreads(int threads) {
    m_transcriptionThreads = qMax(0, threads);
}

int WhisperTranscriber::transcriptionThreads() const {
    return m_transcriptionThreads;
}

QVariantMap WhisperTranscriber::checkRuntimeDependencies() const {
    QVariantMap result;
    result.insert(QStringLiteral("ok"), false);

    const QString whisperExecutable = QStandardPaths::findExecutable(QStringLiteral("whisper"));
    const QString ffmpegExecutable = QStandardPaths::findExecutable(QStringLiteral("ffmpeg"));
    result.insert(QStringLiteral("whisperPath"), whisperExecutable);
    result.insert(QStringLiteral("ffmpegPath"), ffmpegExecutable);

    if (whisperExecutable.isEmpty() || ffmpegExecutable.isEmpty()) {
        QStringList missing;
        if (whisperExecutable.isEmpty()) {
            missing << QStringLiteral("whisper");
        }
        if (ffmpegExecutable.isEmpty()) {
            missing << QStringLiteral("ffmpeg");
        }

        const QString installGuide =
            QStringLiteral("缺少依赖: %1\n安装命令:\n")
                .arg(missing.join(QStringLiteral(", "))) +
            QStringLiteral("brew install ffmpeg pipx\n")
            + QStringLiteral("pipx install openai-whisper\n")
            + QStringLiteral("pipx ensurepath\n")
            + QStringLiteral("重启播放器后再试。");

        result.insert(QStringLiteral("message"), installGuide);
        return result;
    }

    QProcess probe;
    probe.setProcessChannelMode(QProcess::MergedChannels);
    probe.start(whisperExecutable, QStringList{QStringLiteral("--help")});
    if (!probe.waitForFinished(5000) || probe.exitStatus() != QProcess::NormalExit || probe.exitCode() != 0) {
        const QString probeOutput = QString::fromUtf8(probe.readAllStandardOutput()).trimmed();
        const QString installGuide =
            QStringLiteral("whisper 命令不可用，请重新安装。\n安装命令:\n")
            + QStringLiteral("pipx install --force openai-whisper\n")
            + QStringLiteral("若仍失败，请检查 Python/pipx 环境。\n")
            + (probeOutput.isEmpty() ? QString() : QStringLiteral("详情: %1").arg(probeOutput.left(220)));
        result.insert(QStringLiteral("message"), installGuide);
        return result;
    }

    result.insert(QStringLiteral("ok"), true);
    result.insert(QStringLiteral("message"), QStringLiteral("依赖检查通过"));
    return result;
}

QVariantList WhisperTranscriber::parseSrtFile(const QUrl &subtitleUrl) {
    const QString subtitlePath = localPathFromUrl(subtitleUrl);

    QFile file(subtitlePath);
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        return {};
    }

    const QString content = QString::fromUtf8(file.readAll());
    const QStringList blocks = content.split(QRegularExpression(QStringLiteral("\\r?\\n\\r?\\n")), Qt::SkipEmptyParts);

    QVariantList cues;
    for (const QString &block : blocks) {
        const QStringList lines = block.split(QRegularExpression(QStringLiteral("\\r?\\n")), Qt::SkipEmptyParts);
        if (lines.size() < 2) {
            continue;
        }

        int timeLineIndex = -1;
        for (int i = 0; i < lines.size(); ++i) {
            if (lines.at(i).contains(QStringLiteral("-->"))) {
                timeLineIndex = i;
                break;
            }
        }
        if (timeLineIndex < 0) {
            continue;
        }

        const QString timeLine = lines.at(timeLineIndex);
        const QStringList timeParts = timeLine.split(QStringLiteral("-->"));
        if (timeParts.size() != 2) {
            continue;
        }

        const double startSeconds = parseTimestampToSeconds(timeParts.at(0).trimmed().replace(',', '.'));
        const double endSeconds = parseTimestampToSeconds(timeParts.at(1).trimmed().replace(',', '.'));
        if (endSeconds <= startSeconds) {
            continue;
        }

        QString text;
        for (int i = timeLineIndex + 1; i < lines.size(); ++i) {
            if (!text.isEmpty()) {
                text += QChar('\n');
            }
            text += lines.at(i).trimmed();
        }
        if (text.isEmpty()) {
            continue;
        }

        QVariantMap cue;
        cue.insert(QStringLiteral("startMs"), static_cast<qint64>(startSeconds * 1000.0));
        cue.insert(QStringLiteral("endMs"), static_cast<qint64>(endSeconds * 1000.0));
        cue.insert(QStringLiteral("text"), text);
        cues.append(cue);
    }

    return cues;
}

void WhisperTranscriber::translateSubtitle(
    const QUrl &subtitleUrl,
    const QString &sourceLanguage,
    const QString &targetLanguage,
    const QString &miniMaxApiKey
) {
    if (m_translating) {
        emit translationFailed(QStringLiteral("字幕翻译正在进行，请稍候。"));
        return;
    }

    const QString subtitlePath = localPathFromUrl(subtitleUrl);
    QFileInfo subtitleInfo(subtitlePath);
    if (!subtitleInfo.exists()) {
        emit translationFailed(QStringLiteral("字幕文件不存在。"));
        return;
    }

    QString pythonExecutable = QDir::homePath() + QStringLiteral("/.local/pipx/venvs/openai-whisper/bin/python");
    if (!QFileInfo::exists(pythonExecutable)) {
        pythonExecutable = QStandardPaths::findExecutable(QStringLiteral("python3"));
    }
    if (pythonExecutable.isEmpty()) {
        emit translationFailed(QStringLiteral("未找到 python3，无法执行字幕翻译。"));
        return;
    }

    const QString normalizedSource = normalizeLanguageCode(sourceLanguage);
    const QString normalizedTarget = normalizeLanguageCode(targetLanguage);
    if (normalizedTarget.isEmpty() || normalizedTarget == QStringLiteral("auto")) {
        emit translationFailed(QStringLiteral("请选择目标语言。"));
        return;
    }

    const QString engine = miniMaxApiKey.trimmed().isEmpty() ? QStringLiteral("local") : QStringLiteral("minimax");
    m_translateOutputPath = translatedSubtitlePath(subtitlePath, normalizedTarget);
    m_translateTargetLanguage = normalizedTarget;
    m_translateOutputBuffer.clear();
    m_translateLastError.clear();

    static const QString kTranslatorScript = QString::fromUtf8(R"PY(
import concurrent.futures
import json
import os
import re
import sys
import anthropic

def parse_srt(path):
    with open(path, "r", encoding="utf-8", errors="ignore") as f:
        content = f.read().strip()
    blocks = re.split(r"\r?\n\r?\n", content)
    cues = []
    for block in blocks:
        lines = [ln.rstrip() for ln in re.split(r"\r?\n", block) if ln.strip()]
        if len(lines) < 2:
            continue
        idx = 1 if "-->" in lines[1] else 0
        if idx >= len(lines) or "-->" not in lines[idx]:
            continue
        text = "\n".join(lines[idx + 1:]).strip()
        if not text:
            continue
        cues.append({"time": lines[idx], "text": text})
    return cues

def write_srt(path, cues):
    with open(path, "w", encoding="utf-8") as f:
        for i, cue in enumerate(cues, 1):
            f.write(str(i) + "\n")
            f.write(cue["time"] + "\n")
            f.write(cue["text"].strip() + "\n\n")

def normalize_lang(code):
    if not code:
        return ""
    val = code.strip().lower().replace("_", "-")
    mapping = {
        "zh-cn": "zh",
        "zh-hans": "zh",
        "zh-hant": "zt",
        "pt-br": "pt",
        "pt-pt": "pt",
        "en-us": "en",
        "en-gb": "en",
    }
    return mapping.get(val, val)

def detect_source_lang(text):
    try:
        import langid  # type: ignore
        lang, _ = langid.classify(text)
        return normalize_lang(lang)
    except Exception:
        return "en"

def build_local_translator(src, tgt):
    try:
        import argostranslate.package  # type: ignore
        import argostranslate.translate  # type: ignore
    except Exception:
        raise RuntimeError("本地翻译依赖缺失，请执行: pip3 install argostranslate langid")

    def refresh_lookup():
        langs = argostranslate.translate.get_installed_languages()
        return {normalize_lang(l.code): l for l in langs}

    def install_pair(from_code, to_code, available):
        pkg = next((p for p in available if normalize_lang(p.from_code) == from_code and normalize_lang(p.to_code) == to_code), None)
        if pkg is None:
            return False
        print(f"安装本地翻译模型: {from_code}->{to_code}", flush=True)
        install_path = pkg.download()
        argostranslate.package.install_from_path(install_path)
        return True

    lookup = refresh_lookup()
    from_lang = lookup.get(src)
    to_lang = lookup.get(tgt)
    if from_lang and to_lang:
        try:
            return ("direct", from_lang.get_translation(to_lang), None)
        except Exception:
            pass

    argostranslate.package.update_package_index()
    available = argostranslate.package.get_available_packages()
    install_pair(src, tgt, available)
    lookup = refresh_lookup()
    from_lang = lookup.get(src)
    to_lang = lookup.get(tgt)
    if from_lang and to_lang:
        try:
            return ("direct", from_lang.get_translation(to_lang), None)
        except Exception:
            pass

    # Fallback route for language pairs without a direct Argos package, e.g. ja -> zh.
    if src != "en" and tgt != "en":
        install_pair(src, "en", available)
        install_pair("en", tgt, available)
        lookup = refresh_lookup()
        src_lang = lookup.get(src)
        en_lang = lookup.get("en")
        tgt_lang = lookup.get(tgt)
        if src_lang and en_lang and tgt_lang:
            first = src_lang.get_translation(en_lang)
            second = en_lang.get_translation(tgt_lang)
            return ("pivot", first, second)

    raise RuntimeError(f"未找到可用的本地翻译路径: {src}->{tgt}")

def local_translate_batch(texts, translator_bundle, max_workers, executor=None):
    mode, first, second = translator_bundle

    def translate_one(text):
        if mode == "direct":
            return first.translate(text)
        return second.translate(first.translate(text))

    if max_workers <= 1 or len(texts) < 8:
        return [translate_one(text) for text in texts]
    if executor is not None:
        return list(executor.map(translate_one, texts))
    with concurrent.futures.ThreadPoolExecutor(max_workers=max_workers) as local_executor:
        return list(local_executor.map(translate_one, texts))

def minimax_translate_batch(texts, src, tgt, key):
    endpoint_base = "https://api.minimaxi.com/anthropic"
    numbered_inputs = [{"id": idx, "text": text} for idx, text in enumerate(texts)]
    prompt = {
        "task": "subtitle_translation_strict_json",
        "source_language": src,
        "target_language": tgt,
        "requirements": [
            "忠实原意，不遗漏信息，不擅自扩写。",
            "符合影视字幕表达，简洁、自然、口语化。",
            "保留人名、地名、术语、数字、时间与标点。",
            "如原句为口语/敬语，目标语保持对应语气。",
            "每条输入必须产出一条对应输出，顺序严格一致。",
            "禁止输出解释、注释、前后缀说明。",
            "禁止使用 Markdown 代码块。",
            "仅输出可被 json.loads 直接解析的 JSON 字符串。"
        ],
        "inputs": numbered_inputs
    }
    system_prompt = (
        "你是资深影视字幕译者。\n"
        "你必须只输出纯 JSON，不允许任何额外字符。\n"
        "允许格式仅两种：\n"
        "1) {\"translations\":[{\"id\":0,\"text\":\"...\"}, ...]}\n"
        "2) [{\"id\":0,\"text\":\"...\"}, ...]\n"
        "id 必须与输入 id 对应，数量与顺序必须一致。\n"
        "不要输出 markdown 代码块，不要输出解释文本。"
    )
    client = anthropic.Anthropic(api_key=key, base_url=endpoint_base)
    message = client.messages.create(
        model="MiniMax-M2.7",
        max_tokens=4096,
        temperature=0.0,
        system=system_prompt,
        messages=[
            {
                "role": "user",
                "content": [
                    {
                        "type": "text",
                        "text": json.dumps(prompt, ensure_ascii=False)
                    }
                ]
            }
        ]
    )
    text_chunks = []
    for block in getattr(message, "content", []) or []:
        block_type = getattr(block, "type", None)
        if block_type is None and isinstance(block, dict):
            block_type = block.get("type")
        if block_type == "text":
            text_val = getattr(block, "text", None)
            if text_val is None and isinstance(block, dict):
                text_val = block.get("text")
            if text_val:
                text_chunks.append(str(text_val))
    content = "\n".join(text_chunks).strip()

    def clean_content(raw):
        text = (raw or "").strip()
        if text.startswith("```"):
            text = re.sub(r"^```(?:json)?\\s*", "", text, flags=re.IGNORECASE)
            text = re.sub(r"\\s*```$", "", text)
        start_obj = text.find("{")
        start_arr = text.find("[")
        starts = [x for x in [start_obj, start_arr] if x >= 0]
        if starts:
            start = min(starts)
            text = text[start:]
        end_obj = text.rfind("}")
        end_arr = text.rfind("]")
        end = max(end_obj, end_arr)
        if end >= 0:
            text = text[:end + 1]
        return text.strip()

    def parse_translations(raw):
        cleaned = clean_content(raw)
        parsed = json.loads(cleaned)
        if isinstance(parsed, dict):
            if isinstance(parsed.get("translations"), list):
                parsed = parsed["translations"]
            elif isinstance(parsed.get("data"), list):
                parsed = parsed["data"]
        if not isinstance(parsed, list):
            raise RuntimeError("json 结构不是列表")

        result = []
        for item in parsed:
            if isinstance(item, dict):
                if "text" in item:
                    result.append(str(item.get("text", "")).strip())
                elif "translation" in item:
                    result.append(str(item.get("translation", "")).strip())
                else:
                    result.append(json.dumps(item, ensure_ascii=False))
            else:
                result.append(str(item).strip())
        return result

    try:
        parsed_lines = parse_translations(content)
        if len(parsed_lines) == len(texts):
            return parsed_lines
    except Exception:
        pass

    fallback = [line.strip() for line in clean_content(content).splitlines() if line.strip()]
    if len(fallback) == len(texts):
        return fallback
    raise RuntimeError("MiniMax 返回内容无法解析为字幕列表")

def main():
    input_path, output_path, source_lang, target_lang, engine, api_key = sys.argv[1:7]
    source_lang = normalize_lang(source_lang)
    target_lang = normalize_lang(target_lang)
    cues = parse_srt(input_path)
    if not cues:
        raise RuntimeError("字幕文件为空或格式无效")
    print("PROGRESS:1", flush=True)

    joined = "\n".join(c["text"] for c in cues[:30])
    if source_lang in ("", "auto"):
        source_lang = detect_source_lang(joined)

    if source_lang == target_lang:
        write_srt(output_path, cues)
        print("PROGRESS:100", flush=True)
        print(f"DONE:{output_path}", flush=True)
        return

    texts = [c["text"] for c in cues]
    total = len(texts)
    batch_size = 20
    batch_tasks = [(i, texts[i:i + batch_size]) for i in range(0, total, batch_size)]
    translated = [None] * total

    if engine == "minimax":
        completed = 0
        for start_idx, batch in batch_tasks:
            batch_out = minimax_translate_batch(batch, source_lang, target_lang, api_key)
            if len(batch_out) != len(batch):
                raise RuntimeError("翻译条目数量不匹配")
            translated[start_idx:start_idx + len(batch)] = batch_out
            completed += len(batch)
            progress = int((completed * 100) / max(1, total))
            print(f"PROGRESS:{progress}", flush=True)
    else:
        translator_bundle = build_local_translator(source_lang, target_lang)
        completed = 0
        max_workers = min(4, max(1, (os.cpu_count() or 4) // 2))
        print(f"本地翻译并行线程: {max_workers}", flush=True)
        with concurrent.futures.ThreadPoolExecutor(max_workers=max_workers) as executor:
            for start_idx, batch in batch_tasks:
                batch_out = local_translate_batch(batch, translator_bundle, max_workers, executor)
                if len(batch_out) != len(batch):
                    raise RuntimeError("翻译条目数量不匹配")
                translated[start_idx:start_idx + len(batch)] = batch_out
                completed += len(batch)
                progress = int((completed * 100) / max(1, total))
                print(f"PROGRESS:{progress}", flush=True)

    if any(x is None for x in translated):
        raise RuntimeError("翻译结果不完整")

    output_cues = [{"time": cue["time"], "text": translated[idx]} for idx, cue in enumerate(cues)]
    write_srt(output_path, output_cues)
    print(f"DONE:{output_path}", flush=True)

if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(f"ERROR:{exc}", flush=True)
        sys.exit(1)
)PY");

    QStringList args;
    args << QStringLiteral("-u")
         << QStringLiteral("-c")
         << kTranslatorScript
         << subtitleInfo.absoluteFilePath()
         << m_translateOutputPath
         << (normalizedSource.isEmpty() ? QStringLiteral("auto") : normalizedSource)
         << normalizedTarget
         << engine
         << miniMaxApiKey.trimmed();

    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    env.insert(QStringLiteral("PYTHONUNBUFFERED"), QStringLiteral("1"));
    env.insert(QStringLiteral("PYTHONIOENCODING"), QStringLiteral("utf-8"));
    m_translateProcess.setProcessEnvironment(env);

    m_translating = true;
    emit translatingChanged();
    emit translationProgress(0);
    emit debugMessage(QStringLiteral("开始字幕翻译: %1 -> %2 (%3)")
                          .arg(normalizedSource.isEmpty() ? QStringLiteral("auto") : normalizedSource,
                               normalizedTarget,
                               engine == QStringLiteral("minimax") ? QStringLiteral("minimax") : QStringLiteral("本地")));

    m_translateProcess.start(pythonExecutable, args);
    if (!m_translateProcess.waitForStarted(3000)) {
        m_translating = false;
        emit translatingChanged();
        emit translationFailed(QStringLiteral("启动字幕翻译进程失败。"));
    }
}

void WhisperTranscriber::cancelTranslation() {
    if (!m_translating) {
        return;
    }
    m_translateLastError = QStringLiteral("翻译已停止。");
    if (m_translateProcess.state() != QProcess::NotRunning) {
        m_translateProcess.terminate();
        if (!m_translateProcess.waitForFinished(1200)) {
            m_translateProcess.kill();
        }
    }
}

QString WhisperTranscriber::subtitlePathForVideo(const QUrl &videoUrl) const {
    const QString videoPath = localPathFromUrl(videoUrl);
    QFileInfo videoInfo(videoPath);
    if (!videoInfo.exists()) {
        return QString();
    }

    const QString subtitleDir = subtitleStorageDirectory();
    if (subtitleDir.isEmpty()) {
        return QString();
    }

    return subtitleDir + QLatin1Char('/') + videoInfo.completeBaseName() + QStringLiteral(".srt");
}

bool WhisperTranscriber::subtitleExistsForVideo(const QUrl &videoUrl) const {
    const QString subtitlePath = subtitlePathForVideo(videoUrl);
    if (subtitlePath.isEmpty()) {
        return false;
    }
    return QFileInfo::exists(subtitlePath);
}

bool WhisperTranscriber::deleteSubtitleFile(const QUrl &subtitleUrl) const {
    const QString subtitlePath = localPathFromUrl(subtitleUrl);
    if (subtitlePath.isEmpty()) {
        return false;
    }
    if (!QFileInfo::exists(subtitlePath)) {
        return true;
    }
    return QFile::remove(subtitlePath);
}

void WhisperTranscriber::transcribeVideo(const QUrl &videoUrl, const QString &modelName) {
    if (m_running) {
        emit transcriptionFailed(QStringLiteral("Whisper 正在运行，请稍候。"));
        return;
    }

    if (!videoUrl.isLocalFile()) {
        emit transcriptionFailed(QStringLiteral("仅支持本地视频文件转字幕。"));
        return;
    }

    const QVariantMap deps = checkRuntimeDependencies();
    if (!deps.value(QStringLiteral("ok")).toBool()) {
        emit transcriptionFailed(deps.value(QStringLiteral("message")).toString());
        return;
    }
    const QString whisperExecutable = deps.value(QStringLiteral("whisperPath")).toString();

    const QString inputPath = localPathFromUrl(videoUrl);
    QFileInfo inputInfo(inputPath);
    if (!inputInfo.exists()) {
        emit transcriptionFailed(QStringLiteral("视频文件不存在。"));
        return;
    }

    const QString outputDir = subtitleStorageDirectory();
    if (outputDir.isEmpty()) {
        emit transcriptionFailed(QStringLiteral("无法创建字幕目录。"));
        return;
    }

    m_expectedSubtitlePath = subtitlePathForVideo(videoUrl);
    m_outputDir = outputDir;
    m_inputBaseName = inputInfo.completeBaseName();
    m_lastPercent = -1;
    m_outputBuffer.clear();
    m_totalDurationSeconds = 0.0;
    m_elapsedTimer.invalidate();

    const QString ffprobeExecutable = QStandardPaths::findExecutable(QStringLiteral("ffprobe"));
    if (!ffprobeExecutable.isEmpty()) {
        QProcess durationProbe;
        QStringList probeArgs;
        probeArgs << QStringLiteral("-v") << QStringLiteral("error")
                  << QStringLiteral("-show_entries") << QStringLiteral("format=duration")
                  << QStringLiteral("-of") << QStringLiteral("default=nk=1:nw=1")
                  << inputInfo.absoluteFilePath();
        durationProbe.start(ffprobeExecutable, probeArgs);
        if (durationProbe.waitForFinished(5000) && durationProbe.exitStatus() == QProcess::NormalExit && durationProbe.exitCode() == 0) {
            const QString durationText = QString::fromUtf8(durationProbe.readAllStandardOutput()).trimmed();
            bool ok = false;
            const double parsed = durationText.toDouble(&ok);
            if (ok && parsed > 0.0) {
                m_totalDurationSeconds = parsed;
            }
        }
    }

    const QString selectedModel = modelName.trimmed().isEmpty() ? QStringLiteral("base") : modelName.trimmed();
    emit debugMessage(QStringLiteral("开始转写: 模型=%1").arg(selectedModel));
    m_whisperExecutable = whisperExecutable;
    m_inputPath = inputInfo.absoluteFilePath();
    m_selectedModel = selectedModel;
    m_legacyRetryAttempted = false;
    m_usingFasterWhisper = false;
    m_baseArgs = {
        inputInfo.absoluteFilePath(),
        QStringLiteral("--model"), selectedModel,
        QStringLiteral("--verbose"), QStringLiteral("False"),
        QStringLiteral("--output_format"), QStringLiteral("srt"),
        QStringLiteral("--output_dir"), outputDir,
        QStringLiteral("--fp16"), QStringLiteral("False"),
        QStringLiteral("--temperature"), QStringLiteral("0"),
        QStringLiteral("--beam_size"), QStringLiteral("1"),
        QStringLiteral("--best_of"), QStringLiteral("1"),
        QStringLiteral("--condition_on_previous_text"), QStringLiteral("False")
    };
    startWhisperProcess();
}

void WhisperTranscriber::finishWithError(const QString &message) {
    emit transcriptionFailed(message);
}

void WhisperTranscriber::parseProcessOutput() {
    const QByteArray stdoutChunk = m_process.readAllStandardOutput();
    if (!stdoutChunk.isEmpty()) {
        m_outputBuffer.append(stdoutChunk);
    }
    const QByteArray stderrChunk = m_process.readAllStandardError();
    if (!stderrChunk.isEmpty()) {
        m_outputBuffer.append(stderrChunk);
    }

    auto nextDelimiterIndex = [this]() -> int {
        const int newlineIndex = m_outputBuffer.indexOf('\n');
        const int carriageIndex = m_outputBuffer.indexOf('\r');
        if (newlineIndex < 0) {
            return carriageIndex;
        }
        if (carriageIndex < 0) {
            return newlineIndex;
        }
        return qMin(newlineIndex, carriageIndex);
    };

    int delimiterIndex = nextDelimiterIndex();
    while (delimiterIndex >= 0) {
        const QByteArray lineBytes = m_outputBuffer.left(delimiterIndex);
        m_outputBuffer.remove(0, delimiterIndex + 1);

        const QString line = QString::fromUtf8(lineBytes).trimmed();
        if (!line.isEmpty()) {
            if (line.startsWith(QStringLiteral("PROGRESS:"), Qt::CaseInsensitive)) {
                const int percent = qBound(0, line.mid(9).trimmed().toInt(), 100);
                const double elapsed = static_cast<double>(m_elapsedTimer.elapsed()) / 1000.0;
                int etaSeconds = -1;
                if (percent > 0 && elapsed > 0.3) {
                    const double estimatedTotal = elapsed * 100.0 / static_cast<double>(percent);
                    etaSeconds = qMax(0, static_cast<int>(estimatedTotal - elapsed));
                }
                if (percent > m_lastPercent || (percent == m_lastPercent && etaSeconds >= 0)) {
                    m_lastPercent = qMax(m_lastPercent, percent);
                    emit transcriptionProgress(percent, etaSeconds);
                }
                delimiterIndex = nextDelimiterIndex();
                continue;
            }

            // tqdm output updates frequently with carriage returns, e.g. "43%|..."
            const QRegularExpression percentRegex(QStringLiteral("(\\d{1,3})%\\|"));
            const QRegularExpressionMatch percentMatch = percentRegex.match(line);
            if (percentMatch.hasMatch()) {
                const int percent = qBound(0, percentMatch.captured(1).toInt(), 100);
                const double elapsed = static_cast<double>(m_elapsedTimer.elapsed()) / 1000.0;
                int etaSeconds = -1;
                if (percent > 0 && elapsed > 0.3) {
                    const double estimatedTotal = elapsed * 100.0 / static_cast<double>(percent);
                    etaSeconds = qMax(0, static_cast<int>(estimatedTotal - elapsed));
                }
                if (percent > m_lastPercent || (percent == m_lastPercent && etaSeconds >= 0)) {
                    m_lastPercent = qMax(m_lastPercent, percent);
                    emit transcriptionProgress(percent, etaSeconds);
                }
            }

            const QRegularExpression segmentRegex(
                QStringLiteral("^\\[(.+?)\\s*-->\\s*(.+?)\\]")
            );
            const QRegularExpressionMatch match = segmentRegex.match(line);
            if (match.hasMatch()) {
                const double endSeconds = parseTimestampToSeconds(match.captured(2));
                if (m_totalDurationSeconds > 0.1 && endSeconds > 0.0) {
                    const double bounded = qMin(endSeconds, m_totalDurationSeconds);
                    const int percent = qBound(0, static_cast<int>((bounded / m_totalDurationSeconds) * 100.0), 100);
                    if (percent > m_lastPercent) {
                        m_lastPercent = percent;
                        int etaSeconds = -1;
                        const double elapsed = static_cast<double>(m_elapsedTimer.elapsed()) / 1000.0;
                        if (elapsed > 0.3 && bounded > 0.1) {
                            const double speed = bounded / elapsed;
                            if (speed > 0.01) {
                                etaSeconds = qMax(0, static_cast<int>((m_totalDurationSeconds - bounded) / speed));
                            }
                        }
                        emit transcriptionProgress(percent, etaSeconds);
                    }
                }
            }
        }

        delimiterIndex = nextDelimiterIndex();
    }
}

double WhisperTranscriber::parseTimestampToSeconds(const QString &text) {
    const QStringList parts = text.trimmed().split(':');
    if (parts.size() == 2) {
        bool okMin = false;
        bool okSec = false;
        const double minutes = parts.at(0).toDouble(&okMin);
        const double seconds = parts.at(1).toDouble(&okSec);
        if (okMin && okSec) {
            return minutes * 60.0 + seconds;
        }
    }
    if (parts.size() == 3) {
        bool okHour = false;
        bool okMin = false;
        bool okSec = false;
        const double hours = parts.at(0).toDouble(&okHour);
        const double minutes = parts.at(1).toDouble(&okMin);
        const double seconds = parts.at(2).toDouble(&okSec);
        if (okHour && okMin && okSec) {
            return hours * 3600.0 + minutes * 60.0 + seconds;
        }
    }
    return 0.0;
}

QString WhisperTranscriber::localPathFromUrl(const QUrl &url) {
    if (url.isLocalFile()) {
        return url.toLocalFile();
    }

    QString path = url.toString();
    if (path.startsWith(QStringLiteral("file://"))) {
        path = QUrl(path).toLocalFile();
    }
    return path;
}

QString WhisperTranscriber::subtitleStorageDirectory() {
    QString baseDir = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
    if (baseDir.isEmpty()) {
        baseDir = QDir::homePath() + QStringLiteral("/.aster-player");
    }

    QDir dir(baseDir);
    if (!dir.exists() && !dir.mkpath(QStringLiteral("."))) {
        return QString();
    }

    const QString subtitleDirPath = dir.filePath(QStringLiteral("subtitles"));
    QDir subtitleDir(subtitleDirPath);
    if (!subtitleDir.exists() && !subtitleDir.mkpath(QStringLiteral("."))) {
        return QString();
    }
    return subtitleDirPath;
}

QString WhisperTranscriber::normalizeLanguageCode(const QString &code) {
    QString normalized = code.trimmed().toLower();
    if (normalized.isEmpty()) {
        return QString();
    }
    normalized.replace(QLatin1Char('_'), QLatin1Char('-'));
    if (normalized == QStringLiteral("zh-cn") || normalized == QStringLiteral("zh-hans")) {
        return QStringLiteral("zh");
    }
    if (normalized == QStringLiteral("zh-hant")) {
        return QStringLiteral("zt");
    }
    if (normalized == QStringLiteral("pt-br") || normalized == QStringLiteral("pt-pt")) {
        return QStringLiteral("pt");
    }
    if (normalized == QStringLiteral("en-us") || normalized == QStringLiteral("en-gb")) {
        return QStringLiteral("en");
    }
    return normalized;
}

QString WhisperTranscriber::translatedSubtitlePath(const QString &subtitlePath, const QString &targetLanguage) {
    QFileInfo info(subtitlePath);
    const QString normalizedTarget = normalizeLanguageCode(targetLanguage);
    const QString suffix = QStringLiteral(".") + normalizedTarget;
    QString base = info.completeBaseName();
    if (base.endsWith(suffix, Qt::CaseInsensitive)) {
        return info.absoluteFilePath();
    }
    return info.absolutePath() + QLatin1Char('/') + base + suffix + QStringLiteral(".srt");
}

void WhisperTranscriber::startWhisperProcess() {
    const int detectedThreads = qMax(1, QThread::idealThreadCount());
    m_currentCpuThreads = m_transcriptionThreads > 0 ? m_transcriptionThreads : detectedThreads;
    emit debugMessage(QStringLiteral("Whisper启动设备: cpu，多线程=%1（自动检测=%2）").arg(m_currentCpuThreads).arg(detectedThreads));
    m_running = true;
    emit runningChanged();
    if (!m_elapsedTimer.isValid()) {
        m_elapsedTimer.start();
        emit transcriptionProgress(0, -1);
    }

    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    // Force Python CLI output to flush continuously, otherwise progress can stay at 0 until process exits.
    env.insert(QStringLiteral("PYTHONUNBUFFERED"), QStringLiteral("1"));
    env.insert(QStringLiteral("PYTHONIOENCODING"), QStringLiteral("utf-8"));
    m_process.setProcessEnvironment(env);

    QString pythonExecutable = QDir::homePath() + QStringLiteral("/.local/pipx/venvs/openai-whisper/bin/python");
    if (!QFileInfo::exists(pythonExecutable)) {
        pythonExecutable = QStandardPaths::findExecutable(QStringLiteral("python3"));
    }

    static const QString kFasterWhisperScript = QString::fromUtf8(R"PY(
import os
import sys
from faster_whisper import WhisperModel

def fmt(ts):
    ts = max(0.0, float(ts))
    h = int(ts // 3600)
    m = int((ts % 3600) // 60)
    s = ts - h * 3600 - m * 60
    return f"{h:02d}:{m:02d}:{s:06.3f}".replace(".", ",")

def main():
    input_path, model_name, output_dir, threads = sys.argv[1:5]
    threads = max(1, int(threads))
    base_name = os.path.splitext(os.path.basename(input_path))[0]
    out_path = os.path.join(output_dir, base_name + ".srt")

    model = WhisperModel(model_name, device="cpu", compute_type="int8", cpu_threads=threads, num_workers=1)
    segments, info = model.transcribe(
        input_path,
        task="transcribe",
        beam_size=1,
        best_of=1,
        temperature=0.0,
        condition_on_previous_text=False
    )

    total_duration = float(getattr(info, "duration", 0.0) or 0.0)
    last_percent = -1
    with open(out_path, "w", encoding="utf-8") as f:
        for idx, seg in enumerate(segments, 1):
            start = float(seg.start)
            end = float(seg.end)
            text = (seg.text or "").strip()
            if not text:
                continue
            f.write(f"{idx}\n{fmt(start)} --> {fmt(end)}\n{text}\n\n")
            if total_duration > 0.1:
                percent = max(0, min(100, int((end / total_duration) * 100)))
                if percent > last_percent:
                    last_percent = percent
                    print(f"PROGRESS:{percent}", flush=True)

if __name__ == "__main__":
    main()
)PY");

    if (!pythonExecutable.isEmpty()) {
        m_usingFasterWhisper = true;
        QStringList args;
        args << QStringLiteral("-u")
             << QStringLiteral("-c")
             << kFasterWhisperScript
             << m_inputPath
             << m_selectedModel
             << m_outputDir
             << QString::number(m_currentCpuThreads);
        m_process.start(pythonExecutable, args);
        if (m_process.waitForStarted(3000)) {
            return;
        }
    }

    m_legacyRetryAttempted = true;
    startLegacyWhisperCli();
}

void WhisperTranscriber::startLegacyWhisperCli() {
    QStringList args = m_baseArgs;
    args << QStringLiteral("--device") << QStringLiteral("cpu")
         << QStringLiteral("--threads") << QString::number(m_currentCpuThreads);
    m_usingFasterWhisper = false;
    m_process.start(m_whisperExecutable, args);

    if (!m_process.waitForStarted(3000)) {
        m_running = false;
        emit runningChanged();
        finishWithError(QStringLiteral("启动 whisper 失败。"));
    }
}

void WhisperTranscriber::parseTranslationOutput() {
    const QByteArray stdoutChunk = m_translateProcess.readAllStandardOutput();
    if (!stdoutChunk.isEmpty()) {
        m_translateOutputBuffer.append(stdoutChunk);
    }
    const QByteArray stderrChunk = m_translateProcess.readAllStandardError();
    if (!stderrChunk.isEmpty()) {
        m_translateOutputBuffer.append(stderrChunk);
    }

    auto nextDelimiterIndex = [this]() -> int {
        const int newlineIndex = m_translateOutputBuffer.indexOf('\n');
        const int carriageIndex = m_translateOutputBuffer.indexOf('\r');
        if (newlineIndex < 0) {
            return carriageIndex;
        }
        if (carriageIndex < 0) {
            return newlineIndex;
        }
        return qMin(newlineIndex, carriageIndex);
    };

    int delimiterIndex = nextDelimiterIndex();
    while (delimiterIndex >= 0) {
        const QByteArray lineBytes = m_translateOutputBuffer.left(delimiterIndex);
        m_translateOutputBuffer.remove(0, delimiterIndex + 1);
        const QString line = QString::fromUtf8(lineBytes).trimmed();
        if (line.startsWith(QStringLiteral("PROGRESS:"), Qt::CaseInsensitive)) {
            const int percent = qBound(0, line.mid(9).trimmed().toInt(), 100);
            emit translationProgress(percent);
        } else if (line.startsWith(QStringLiteral("ERROR:"), Qt::CaseInsensitive)) {
            m_translateLastError = line.mid(6).trimmed();
        } else if (line.startsWith(QStringLiteral("DONE:"), Qt::CaseInsensitive)) {
            const QString path = line.mid(5).trimmed();
            if (!path.isEmpty()) {
                m_translateOutputPath = path;
            }
        } else if (line.contains(QStringLiteral("No module named 'argostranslate'"))) {
            m_translateLastError = QStringLiteral("本地翻译依赖缺失。请安装: pip3 install argostranslate langid");
        } else if (line.contains(QStringLiteral("HTTP Error 401"))) {
            m_translateLastError = QStringLiteral("MiniMax Key 无效或已过期。");
        } else if (!line.isEmpty()) {
            emit debugMessage(line);
        }
        delimiterIndex = nextDelimiterIndex();
    }
}

QString WhisperTranscriber::resolveGeneratedSubtitlePath() const {
    if (QFileInfo::exists(m_expectedSubtitlePath)) {
        return m_expectedSubtitlePath;
    }

    if (m_outputDir.isEmpty() || m_inputBaseName.isEmpty()) {
        return QString();
    }

    const QString expectedBase = m_inputBaseName.normalized(QString::NormalizationForm_D);
    const QDir dir(m_outputDir);
    const QFileInfoList candidates = dir.entryInfoList(QStringList() << QStringLiteral("*.srt"), QDir::Files, QDir::Time);
    for (const QFileInfo &info : candidates) {
        const QString candidateBase = info.completeBaseName().normalized(QString::NormalizationForm_D);
        if (candidateBase.compare(expectedBase, Qt::CaseSensitive) == 0) {
            return info.absoluteFilePath();
        }
    }

    return QString();
}

