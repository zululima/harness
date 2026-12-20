#pragma once

#include <QHash>
#include <QJsonObject>
#include <QObject>
#include <QWebSocket>

#include <functional>

#include "harness/models/daemon.h"

namespace harness::models {

// One WebSocket to the service. It ends with closed, once, and is not opened again.
class Connection : public QObject {
    Q_OBJECT

public:
    // The service's reply, or why there is none.
    using Reply = std::function<void(const QJsonObject& reply, const QString& error)>;

    explicit Connection(QObject* parent = nullptr);

    void open(const Endpoint& endpoint);
    void request(const QString& op, QJsonObject fields, Reply reply = {});
    void close();

signals:
    // Everything the service sends that answers no request.
    void message(const QJsonObject& message);
    void closed(const QString& reason);

private:
    void finish(const QString& reason);

    QWebSocket socket_;
    QHash<int, Reply> waiting_;
    QHash<int, QString> ops_;
    int next_ = 1;
    bool finished_ = false;
};

}  // namespace harness::models
