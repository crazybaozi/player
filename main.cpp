#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QTimer>
#include <QUrl>
#include <QWindow>

#include "whispertranscriber.h"

#ifdef Q_OS_MACOS
#include "macoswindow.h"
#endif

int main(int argc, char *argv[]) {
    QGuiApplication app(argc, argv);

    QQmlApplicationEngine engine;
    WhisperTranscriber whisperTranscriber;
    engine.rootContext()->setContextProperty(QStringLiteral("whisperTranscriber"), &whisperTranscriber);
    const QUrl url(QStringLiteral("qrc:/AsterPlayer/qml/Main.qml"));

    QObject::connect(
        &engine,
        &QQmlApplicationEngine::objectCreationFailed,
        &app,
        []() { QCoreApplication::exit(-1); },
        Qt::QueuedConnection
    );

    engine.load(url);

#ifdef Q_OS_MACOS
    if (!engine.rootObjects().isEmpty()) {
        if (auto *window = qobject_cast<QWindow *>(engine.rootObjects().constFirst())) {
            QTimer::singleShot(0, window, [window]() {
                configureMacWindowForTransparentTitleBar(window);
            });
        }
    }
#endif

    return app.exec();
}
