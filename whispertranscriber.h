#pragma once

#include <QObject>
#include <QElapsedTimer>
#include <QProcess>
#include <QUrl>
#include <QVariantList>
#include <QVariantMap>

class WhisperTranscriber : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool running READ running NOTIFY runningChanged)
    Q_PROPERTY(bool translating READ translating NOTIFY translatingChanged)

public:
    explicit WhisperTranscriber(QObject *parent = nullptr);

    bool running() const;
    bool translating() const;

    Q_INVOKABLE void transcribeVideo(const QUrl &videoUrl, const QString &modelName = QStringLiteral("base"));
    Q_INVOKABLE void translateSubtitle(
        const QUrl &subtitleUrl,
        const QString &sourceLanguage,
        const QString &targetLanguage,
        const QString &miniMaxApiKey = QString()
    );
    Q_INVOKABLE void cancelTranslation();
    Q_INVOKABLE void setTranscriptionThreads(int threads);
    Q_INVOKABLE int transcriptionThreads() const;
    Q_INVOKABLE QVariantList parseSrtFile(const QUrl &subtitleUrl);
    Q_INVOKABLE QVariantMap checkRuntimeDependencies() const;
    Q_INVOKABLE QString subtitlePathForVideo(const QUrl &videoUrl) const;
    Q_INVOKABLE bool subtitleExistsForVideo(const QUrl &videoUrl) const;
    Q_INVOKABLE bool deleteSubtitleFile(const QUrl &subtitleUrl) const;

signals:
    void runningChanged();
    void translatingChanged();
    void transcriptionSucceeded(const QString &subtitlePath);
    void transcriptionFailed(const QString &errorMessage);
    void transcriptionProgress(int percent, int etaSeconds);
    void translationSucceeded(const QString &subtitlePath, const QString &targetLanguage);
    void translationFailed(const QString &errorMessage);
    void translationProgress(int percent);
    void debugMessage(const QString &message);

private:
    void finishWithError(const QString &message);
    void parseProcessOutput();
    static double parseTimestampToSeconds(const QString &text);
    static QString localPathFromUrl(const QUrl &url);
    static QString subtitleStorageDirectory();
    static QString normalizeLanguageCode(const QString &code);
    static QString translatedSubtitlePath(const QString &subtitlePath, const QString &targetLanguage);
    void startWhisperProcess();
    void startLegacyWhisperCli();
    void parseTranslationOutput();
    QString resolveGeneratedSubtitlePath() const;

    QProcess m_process;
    bool m_running = false;
    QString m_expectedSubtitlePath;
    double m_totalDurationSeconds = 0.0;
    int m_lastPercent = -1;
    QElapsedTimer m_elapsedTimer;
    QByteArray m_outputBuffer;
    QString m_whisperExecutable;
    QStringList m_baseArgs;
    QString m_inputPath;
    QString m_selectedModel;
    int m_currentCpuThreads = 1;
    bool m_usingFasterWhisper = false;
    bool m_legacyRetryAttempted = false;
    QString m_outputDir;
    QString m_inputBaseName;

    QProcess m_translateProcess;
    bool m_translating = false;
    QByteArray m_translateOutputBuffer;
    QString m_translateOutputPath;
    QString m_translateTargetLanguage;
    QString m_translateLastError;
    int m_transcriptionThreads = 0;
};

