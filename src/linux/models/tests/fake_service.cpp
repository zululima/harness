#include "fake_service.h"

#include <QDateTime>
#include <QJsonDocument>
#include <QNetworkRequest>

namespace harness::test {

namespace {

QString text(const QJsonObject& json) {
    return QString::fromUtf8(QJsonDocument(json).toJson(QJsonDocument::Compact));
}

}  // namespace

FakeService::FakeService(QObject* parent)
    : QObject(parent), server_("fake harnessd", QWebSocketServer::NonSecureMode) {
    models = sampleModels();
    usage = sampleUsage();
    connect(&server_, &QWebSocketServer::newConnection, this, &FakeService::accept);
    server_.listen(QHostAddress::LocalHost, 0);
}

FakeService::~FakeService() {
    // The server closes its sockets as it goes, after the list of them is gone.
    for (QWebSocket* client : std::as_const(clients_)) client->disconnect(this);
}

models::Found FakeService::found() const {
    return {.endpoint = models::Endpoint{QUrl(QString("ws://127.0.0.1:%1/ws").arg(server_.serverPort())),
                                        token},
            .error = {}};
}

QList<QJsonObject> FakeService::requestsOf(const QString& op) const {
    QList<QJsonObject> found;
    for (const QJsonObject& request : requests)
        if (request["op"].toString() == op) found.append(request);
    return found;
}

QJsonObject FakeService::addSession(const QString& id, const QString& title, const QString& cwd,
                                    qint64 updated, const QString& state) {
    const QJsonObject meta{{"id", id},         {"title", title},   {"cwd", cwd},
                           {"model", ""},      {"effort", ""},     {"mode", ""},
                           {"chrome", false},  {"claude_session", QJsonValue()},
                           {"created", updated}, {"updated", updated}, {"state", state}};
    sessions.append(meta);
    return meta;
}

void FakeService::change(const QString& id, const QJsonObject& fields) {
    for (qsizetype at = 0; at < sessions.size(); ++at) {
        QJsonObject meta = sessions[at].toObject();
        if (meta["id"].toString() != id) continue;
        for (auto field = fields.begin(); field != fields.end(); ++field)
            meta[field.key()] = field.value();
        sessions[at] = meta;
        push({{"session", meta}});
        return;
    }
}

void FakeService::setState(const QString& id, const QString& state) {
    change(id, {{"state", state}, {"updated", QDateTime::currentMSecsSinceEpoch()}});
}

void FakeService::event(const QString& session, const QString& kind, const QJsonObject& body) {
    const QJsonObject event{{"seq", ++seq_[session]},
                            {"ts", QDateTime::currentMSecsSinceEpoch()},
                            {"session", session},
                            {"kind", kind},
                            {"body", body}};
    events_[session].append(event);
    push({{"event", event}});
}

void FakeService::delta(const QString& session, const QString& text) {
    push({{"delta",
           QJsonObject{
               {"session", session},
               {"body",
                QJsonObject{{"type", "stream_event"},
                            {"parent_tool_use_id", QJsonValue()},
                            {"event",
                             QJsonObject{{"type", "content_block_delta"},
                                         {"delta", QJsonObject{{"type", "text_delta"},
                                                               {"text", text}}}}}}}}}});
}

void FakeService::push(const QJsonObject& message) {
    for (QWebSocket* client : clients_) client->sendTextMessage(text(message));
}

void FakeService::drop() {
    const QList<QWebSocket*> clients = clients_;
    for (QWebSocket* client : clients) client->close();
}

void FakeService::accept() {
    while (QWebSocket* client = server_.nextPendingConnection()) {
        const QString authorization =
            QString::fromUtf8(client->request().rawHeader("Authorization"));
        authorizations.append(authorization);
        if (authorization != "Bearer " + token) {
            client->close(QWebSocketProtocol::CloseCodePolicyViolated);
            client->deleteLater();
            continue;
        }
        clients_.append(client);
        connect(client, &QWebSocket::textMessageReceived, this, [this, client](const QString& message) {
            handle(client, QJsonDocument::fromJson(message.toUtf8()).object());
        });
        connect(client, &QWebSocket::disconnected, this, [this, client] {
            clients_.removeAll(client);
            client->deleteLater();
        });
        client->sendTextMessage(text({{"hello", QJsonObject{{"version", "0.1.0"},
                                                            {"home", home},
                                                            {"sessions", sessions},
                                                            {"models", models},
                                                            {"usage", usage}}}}));
    }
}

void FakeService::handle(QWebSocket* client, const QJsonObject& request) {
    requests.append(request);
    const QString op = request["op"].toString();
    const QString id = request["session"].toString();
    QJsonObject reply{{"reply", request["id"]}, {"ok", true}};
    if (refused.contains(op)) {
        reply["ok"] = false;
        if (!refused[op].isEmpty()) reply["error"] = refused[op];
        client->sendTextMessage(text(reply));
        return;
    }
    if (op == "list") {
        reply["sessions"] = sessions;
    } else if (op == "history") {
        QJsonArray after;
        for (const auto& value : events_[id])
            if (value.toObject()["seq"].toInteger() > request["after"].toInteger())
                after.append(value);
        reply["events"] = after;
    } else if (op == "usage") {
        reply["usage"] = usage;
    } else if (op == "create") {
        const QString made = QString("made%1").arg(++created_);
        QJsonObject meta =
            addSession(made, "", request["cwd"].toString(), QDateTime::currentMSecsSinceEpoch());
        for (const char* key : {"model", "effort", "mode", "chrome"}) meta[key] = request[key];
        sessions[sessions.size() - 1] = meta;
        reply["session"] = meta;
        client->sendTextMessage(text(reply));
        push({{"session", meta}});
        return;
    } else if (op == "update") {
        QJsonObject fields;
        for (const char* key : {"title", "model", "effort", "mode", "chrome"})
            if (request.contains(key)) fields[key] = request[key];
        client->sendTextMessage(text(reply));
        change(id, fields);
        return;
    } else if (op == "delete") {
        QJsonArray kept;
        for (const auto& value : sessions)
            if (value.toObject()["id"].toString() != id) kept.append(value);
        sessions = kept;
        client->sendTextMessage(text(reply));
        push({{"deleted", id}});
        return;
    }
    client->sendTextMessage(text(reply));
    if (op == "send") {
        event(id, "user", {{"text", request["text"]}});
    } else if (op == "permission") {
        const bool always = request["always"].toBool() && request["behavior"] == "allow";
        event(id, "permission_answer",
              {{"request_id", request["request_id"]},
               {"behavior", always ? QJsonValue("always") : request["behavior"]}});
    } else if (op == "answer") {
        event(id, "question_answer", {{"ask_id", request["ask_id"]}, {"answer", request["answer"]}});
    }
}

QJsonObject FakeService::sampleUsage() {
    return {{"at", qint64(1797754708224)},
            {"limits",
             QJsonArray{QJsonObject{{"kind", "weekly_all"},
                                    {"percent", 56},
                                    {"resets_at", "2026-12-25T05:00:00+00:00"},
                                    {"scope", QJsonValue()}},
                        QJsonObject{{"kind", "weekly_scoped"},
                                    {"percent", 44},
                                    {"resets_at", "2026-12-25T05:00:00+00:00"},
                                    {"scope", QJsonObject{{"model", QJsonObject{{"display_name",
                                                                                 "Fable"}}}}}}}}};
}

QJsonArray FakeService::sampleModels() {
    const QJsonArray efforts{"low", "medium", "high"};
    return {QJsonObject{{"value", "default"}, {"displayName", "Default"}},
            QJsonObject{{"value", "opus"}, {"displayName", "Opus"}, {"supportedEffortLevels", efforts}},
            QJsonObject{{"value", "haiku"},
                        {"displayName", "Haiku"},
                        {"supportedEffortLevels", QJsonArray{"low"}}}};
}

QJsonObject FakeService::assistant(const QString& text) {
    return {{"type", "assistant"},
            {"parent_tool_use_id", QJsonValue()},
            {"message",
             QJsonObject{{"content", QJsonArray{QJsonObject{{"type", "text"}, {"text", text}}}}}}};
}

QJsonObject FakeService::toolUse(const QString& id, const QString& name, const QJsonObject& input) {
    return {{"type", "assistant"},
            {"parent_tool_use_id", QJsonValue()},
            {"message", QJsonObject{{"content", QJsonArray{QJsonObject{{"type", "tool_use"},
                                                                       {"id", id},
                                                                       {"name", name},
                                                                       {"input", input}}}}}}};
}

QJsonObject FakeService::toolResult(const QString& id, const QString& content, bool failed) {
    return {{"type", "user"},
            {"parent_tool_use_id", QJsonValue()},
            {"message", QJsonObject{{"content", QJsonArray{QJsonObject{{"type", "tool_result"},
                                                                       {"tool_use_id", id},
                                                                       {"content", content},
                                                                       {"is_error", failed}}}}}}};
}

}  // namespace harness::test
