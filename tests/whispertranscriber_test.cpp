#include <QFile>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTest>
#include <QUrl>
#include <QVariantList>

#include "whispertranscriber.h"

class WhisperTranscriberTest : public QObject {
    Q_OBJECT

private slots:
    void parseSrtFile_parsesBasicCues();
    void translateSubtitle_sameLanguage_passthroughWorks();
    void translateSubtitle_missingTarget_emitsFailure();
};

void WhisperTranscriberTest::parseSrtFile_parsesBasicCues() {
    QTemporaryDir tempDir;
    QVERIFY2(tempDir.isValid(), "Failed to create temporary directory");

    const QString inputPath = tempDir.filePath(QStringLiteral("sample.srt"));
    QFile inputFile(inputPath);
    QVERIFY2(inputFile.open(QIODevice::WriteOnly | QIODevice::Text), "Failed to write test subtitle");
    inputFile.write(
        "1\n"
        "00:00:01,000 --> 00:00:02,500\n"
        "Hello\n"
        "\n"
        "2\n"
        "00:00:03,000 --> 00:00:05,000\n"
        "World\n"
        "\n"
    );
    inputFile.close();

    WhisperTranscriber transcriber;
    const QVariantList cues = transcriber.parseSrtFile(QUrl::fromLocalFile(inputPath));

    QCOMPARE(cues.size(), 2);
    QCOMPARE(cues.at(0).toMap().value(QStringLiteral("startMs")).toLongLong(), 1000LL);
    QCOMPARE(cues.at(0).toMap().value(QStringLiteral("endMs")).toLongLong(), 2500LL);
    QCOMPARE(cues.at(0).toMap().value(QStringLiteral("text")).toString(), QStringLiteral("Hello"));
    QCOMPARE(cues.at(1).toMap().value(QStringLiteral("text")).toString(), QStringLiteral("World"));
}

void WhisperTranscriberTest::translateSubtitle_sameLanguage_passthroughWorks() {
    const QString python = QStandardPaths::findExecutable(QStringLiteral("python3"));
    if (python.isEmpty()) {
        QSKIP("python3 not found on PATH; skipping translation execution test.");
    }

    QTemporaryDir tempDir;
    QVERIFY2(tempDir.isValid(), "Failed to create temporary directory");

    const QString inputPath = tempDir.filePath(QStringLiteral("translate_case.srt"));
    QFile inputFile(inputPath);
    QVERIFY2(inputFile.open(QIODevice::WriteOnly | QIODevice::Text), "Failed to write translation test subtitle");
    inputFile.write(
        "1\n"
        "00:00:01,000 --> 00:00:03,000\n"
        "Hello test line\n"
        "\n"
    );
    inputFile.close();

    WhisperTranscriber transcriber;
    QSignalSpy successSpy(&transcriber, &WhisperTranscriber::translationSucceeded);
    QSignalSpy failureSpy(&transcriber, &WhisperTranscriber::translationFailed);

    transcriber.translateSubtitle(QUrl::fromLocalFile(inputPath), QStringLiteral("en"), QStringLiteral("en"));

    QTRY_VERIFY_WITH_TIMEOUT(successSpy.count() > 0 || failureSpy.count() > 0, 10000);
    QCOMPARE(failureSpy.count(), 0);
    QVERIFY(successSpy.count() > 0);

    const QVariantList args = successSpy.takeFirst();
    QVERIFY(args.size() >= 2);
    const QString outputPath = args.at(0).toString();
    const QString outputLang = args.at(1).toString();
    QCOMPARE(outputLang, QStringLiteral("en"));
    QVERIFY2(QFile::exists(outputPath), "Expected translated output subtitle does not exist");

    const QVariantList parsed = transcriber.parseSrtFile(QUrl::fromLocalFile(outputPath));
    QCOMPARE(parsed.size(), 1);
    QCOMPARE(parsed.at(0).toMap().value(QStringLiteral("text")).toString(), QStringLiteral("Hello test line"));
}

void WhisperTranscriberTest::translateSubtitle_missingTarget_emitsFailure() {
    QTemporaryDir tempDir;
    QVERIFY2(tempDir.isValid(), "Failed to create temporary directory");

    const QString inputPath = tempDir.filePath(QStringLiteral("missing_target.srt"));
    QFile inputFile(inputPath);
    QVERIFY2(inputFile.open(QIODevice::WriteOnly | QIODevice::Text), "Failed to write test subtitle");
    inputFile.write(
        "1\n"
        "00:00:01,000 --> 00:00:02,000\n"
        "Line\n"
        "\n"
    );
    inputFile.close();

    WhisperTranscriber transcriber;
    QSignalSpy failureSpy(&transcriber, &WhisperTranscriber::translationFailed);

    transcriber.translateSubtitle(
        QUrl::fromLocalFile(inputPath),
        QStringLiteral("en"),
        QStringLiteral("auto")
    );

    QTRY_VERIFY_WITH_TIMEOUT(failureSpy.count() > 0, 2000);
    const QString message = failureSpy.takeFirst().at(0).toString();
    QVERIFY(message.contains(QStringLiteral("请选择目标语言")));
}

QTEST_MAIN(WhisperTranscriberTest)
#include "whispertranscriber_test.moc"
