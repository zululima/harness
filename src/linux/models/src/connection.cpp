#include "harness/models/connection.h"

#include <QJsonDocument>
#include <QNetworkRequest>

namespace harness::models {

Connection::Connection(QObject* parent) : QObject(parent) {
    connect(&socket_, &QWebSocket::textMessageReceived, this, [this](const QString& text) {
        const QJsonObject message = QJsonDocument::fromJson(text.toUtf8()).object();
        if (!message["reply"].isDouble()) {
            if (!message.isEmpty()) emit this->message(message);
            return;
        }
        const int id = message["reply"].toInt();
        const Reply reply = waiting_.take(id);
        const QString op = ops_.take(id);
        if (!reply) return;
        if (message["ok"].toBool())
            reply(message, {});
        else
            reply({}, message["error"].toString(
                          QString("The Harness service refused %1.").arg(op)));
    });
    connect(&socket_, &QWebSocket::errorOccurred, this, [this] {
        const QString reason = socket_.errorString();
        finish(reason.endsWith('.') ? reason : reason + '.');
    });
    connect(&socket_, &QWebSocket::disconnected, this,
            [this] { finish("The connection to the Harness service closed."); });
}

void Connection::open(const Endpoint& endpoint) {
    QNetworkRequest request(endpoint.url);
    request.setRawHeader("Authorization", "Bearer " + endpoint.token.toUtf8());
    socket_.open(request);
}

void Connection::request(const QString& op, QJsonObject fields, Reply reply) {
    if (finished_ || socket_.state() != QAbstractSocket::ConnectedState) {
        if (reply) reply({}, "Harness is not connected to its service.");
        return;
    }
    const int id = next_++;
    fields["id"] = id;
    fields["op"] = op;
    if (reply) {
        waiting_[id] = std::move(reply);
        ops_[id] = op;
    }
    socket_.sendTextMessage(QString::fromUtf8(QJsonDocument(fields).toJson(QJsonDocument::Compact)));
}

void Connection::close() {
    socket_.close(QWebSocketProtocol::CloseCodeGoingAway);
}

void Connection::finish(const QString& reason) {
    if (finished_) return;
    finished_ = true;
    socket_.abort();
    const auto waiting = std::exchange(waiting_, {});
    ops_.clear();
    for (const Reply& reply : waiting) reply({}, reason);
    emit closed(reason);
}

}  // namespace harness::models
