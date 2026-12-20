#pragma once

#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QObject>
#include <QWebSocket>
#include <QWebSocketServer>

#include "harness/models/daemon.h"

namespace harness::test {

// A Harness service that answers from memory, on a free port of 127.0.0.1. It speaks the
// messages of docs/design.md and starts no Claude Code.
class FakeService : public QObject {
    Q_OBJECT

public:
    explicit FakeService(QObject* parent = nullptr);
    ~FakeService() override;

    // What daemon.json would say of it.
    models::Found found() const;

    // What the next hello carries.
    QString token = "token-of-the-test";
    QString home = "/home/sam";
    QJsonArray sessions;
    QJsonArray models;
    QJsonObject usage;
    // An op listed here is refused with its text.
    QHash<QString, QString> refused;

    // Every request the app made, and the Authorization header of every connection.
    QList<QJsonObject> requests;
    QStringList authorizations;
    QList<QJsonObject> requestsOf(const QString& op) const;
    int clients() const { return static_cast<int>(clients_.size()); }

    QJsonObject addSession(const QString& id, const QString& title, const QString& cwd,
                           qint64 updated, const QString& state = "idle");
    // Changes a chat and tells the apps.
    void setState(const QString& id, const QString& state);
    // Stores an event of a chat and sends it to the apps.
    void event(const QString& session, const QString& kind, const QJsonObject& body);
    void delta(const QString& session, const QString& text);
    void push(const QJsonObject& message);
    // Closes every connection, as a restart of the service does.
    void drop();

    static QJsonObject sampleUsage();
    static QJsonArray sampleModels();
    static QJsonObject assistant(const QString& text);
    static QJsonObject toolUse(const QString& id, const QString& name, const QJsonObject& input);
    static QJsonObject toolResult(const QString& id, const QString& content, bool failed = false);

private:
    void accept();
    void handle(QWebSocket* client, const QJsonObject& request);
    void change(const QString& id, const QJsonObject& fields);

    QWebSocketServer server_;
    QList<QWebSocket*> clients_;
    QHash<QString, QJsonArray> events_;
    QHash<QString, qint64> seq_;
    int created_ = 0;
};

}  // namespace harness::test
