#include "harness/models/daemon.h"

#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>

namespace harness::models {

QString dataFolder() {
    const QString given = qEnvironmentVariable("HARNESS_DATA_DIR");
    if (!given.isEmpty()) return given;
    const QString data = qEnvironmentVariable("XDG_DATA_HOME");
    if (!data.isEmpty()) return QDir(data).filePath("harness");
    return QDir::home().filePath(".local/share/harness");
}

Found findService(const QString& folder) {
    QFile file(QDir(folder).filePath("daemon.json"));
    if (!file.open(QIODevice::ReadOnly))
        return {{}, "The service has not started on this computer."};
    const QJsonObject json = QJsonDocument::fromJson(file.readAll()).object();
    const int port = json["port"].toInt();
    const QString token = json["token"].toString();
    if (port <= 0 || token.isEmpty()) return {{}, "The service's daemon.json names no port."};
    return {Endpoint{QUrl(QString("ws://127.0.0.1:%1/ws").arg(port)), token}, {}};
}

}  // namespace harness::models
