#include <memory>

#include <QApplication>
#include <QDir>
#include <QIcon>
#include <QQmlApplicationEngine>
#include <QQmlExtensionPlugin>
#include <QSettings>

#include "harness/models/daemon.h"
#include "harness/models/store.h"

Q_IMPORT_QML_PLUGIN(Harness_ModelsPlugin)
Q_IMPORT_QML_PLUGIN(Harness_ViewsPlugin)

using namespace harness::models;

int main(int argc, char* argv[]) {
    // Plasma's platform theme gives a QApplication the org.kde.desktop style, which draws its
    // controls with QStyle; a QGuiApplication would get org.kde.breeze instead.
    QApplication app(argc, argv);
    QApplication::setApplicationName("harness");
    QApplication::setApplicationDisplayName("Harness");
    QApplication::setDesktopFileName("io.github.zululima.harness");
    QApplication::setWindowIcon(QIcon::fromTheme("io.github.zululima.harness"));

    // With HARNESS_DATA_DIR the app reads a test copy of the service, and keeps the choices of
    // its new chats in that folder too.
    const QString folder = dataFolder();
    auto settings = qEnvironmentVariableIsSet("HARNESS_DATA_DIR")
                        ? std::make_unique<QSettings>(QDir(folder).filePath("app.conf"),
                                                      QSettings::IniFormat)
                        : std::make_unique<QSettings>("harness", "harness");
    Store store([folder] { return findService(folder); }, std::move(settings));
    store.start();

    QQmlApplicationEngine engine;
    QObject::connect(
        &engine, &QQmlApplicationEngine::objectCreationFailed, &app,
        [] { QCoreApplication::exit(1); }, Qt::QueuedConnection);
    engine.setInitialProperties({{"store", QVariant::fromValue(&store)}});
    engine.loadFromModule("Harness.Views", "Main");
    return QApplication::exec();
}
