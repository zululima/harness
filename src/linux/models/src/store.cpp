#include "harness/models/store.h"

#include <QJsonArray>
#include <QQmlEngine>

namespace harness::models {

QList<UsageLimit> usageLimits(const QJsonObject& usage) {
    QList<UsageLimit> limits;
    for (const auto& value : usage["limits"].toArray()) {
        const QJsonObject limit = value.toObject();
        if (!limit["kind"].isString() || !limit["percent"].isDouble()) continue;
        const QString kind = limit["kind"].toString();
        const QJsonValue scope = limit["scope"]["model"]["display_name"];
        limits.append(
            {.label = scope.isString() ? scope.toString()
                      : kind == "weekly_all" ? QString("All models")
                                             : QString(kind).replace('_', ' '),
             .percent = limit["percent"].toInt(),
             .resets = QDateTime::fromString(limit["resets_at"].toString(), Qt::ISODate)});
    }
    return limits;
}

Store::Store(Finder finder, std::unique_ptr<QSettings> settings, QObject* parent)
    : QObject(parent), finder_(std::move(finder)), settings_(std::move(settings)) {
    retry_.setSingleShot(true);
    connect(&retry_, &QTimer::timeout, this, &Store::connectNow);
    for (auto change : {&ChatList::rowsInserted, &ChatList::rowsRemoved})
        connect(&chats_, change, this, &Store::chatsChanged);
    connect(&chats_, &ChatList::modelReset, this, &Store::chatsChanged);
    connect(&chats_, &ChatList::dataChanged, this, &Store::chatsChanged);
}

Store::~Store() = default;

void Store::start() {
    if (running_) return;
    running_ = true;
    connectNow();
}

void Store::stop() {
    running_ = false;
    retry_.stop();
    if (connection_) connection_->close();
}

void Store::connectNow() {
    if (!running_ || connection_) return;
    const Found found = finder_();
    if (!found.endpoint) {
        setLink(false, found.error);
        retry_.start(retryMs_);
        return;
    }
    connection_ = new Connection(this);
    connect(connection_, &Connection::message, this, &Store::handle);
    connect(connection_, &Connection::closed, this, [this](const QString& reason) {
        connection_->deleteLater();
        connection_ = nullptr;
        setLink(false, reason);
        if (running_) retry_.start(retryMs_);
    });
    connection_->open(*found.endpoint);
}

QString Store::linkText() const {
    if (connected_) return {};
    if (linkReason_.isEmpty()) return "Connecting to the Harness service";
    return QString("No connection to the Harness service: %1 Trying again.").arg(linkReason_);
}

void Store::setLink(bool connected, const QString& reason) {
    if (connected_ == connected && linkReason_ == reason) return;
    connected_ = connected;
    linkReason_ = reason;
    emit linkChanged();
}

void Store::setSelected(const QString& id) {
    if (selected_ == id) return;
    selected_ = id;
    emit selectedChanged();
    emit selectedChatChanged();
}

QVariantMap Store::selectedChat() const {
    const SessionMeta* chat = chats_.find(selected_);
    return chat ? chat->map() : QVariantMap{};
}

void Store::chatsChanged() {
    emit selectedChatChanged();
    emit recentFoldersChanged();
}

QVariantList Store::modes() const {
    // The permission modes Claude Code takes, with the names the app shows for them.
    static const QList<std::pair<const char*, const char*>> modes{
        {"", "Default mode"},  {"manual", "Ask every time"}, {"acceptEdits", "Accept edits"},
        {"auto", "Auto"},      {"plan", "Plan"},             {"bypassPermissions", "Bypass permissions"}};
    QVariantList list;
    for (const auto& [value, name] : modes)
        list.append(QVariantMap{{"value", value}, {"name", name}});
    return list;
}

QVariantList Store::limits() const {
    QVariantList list;
    for (const UsageLimit& limit : usage_)
        list.append(QVariantMap{{"label", limit.label}, {"percent", limit.percent}});
    return list;
}

QString Store::limitsCaption() const {
    if (!hasUsage_) return "Reading the plan's limits";
    return limitsCaption(usage_, QLocale());
}

QString Store::limitsCaption(const QList<UsageLimit>& limits, const QLocale& locale) {
    for (const UsageLimit& limit : limits) {
        if (!limit.resets.isValid()) continue;
        const QDateTime local = limit.resets.toLocalTime();
        return QString("Weekly limits, reset %1 %2")
            .arg(locale.dayName(local.date().dayOfWeek()),
                 locale.toString(local.time(), QLocale::ShortFormat));
    }
    return "Weekly limits";
}

QStringList Store::recentFolders() const {
    QStringList folders;
    for (const SessionMeta& chat : chats_.chats()) {
        if (!chat.cwd.isEmpty() && !folders.contains(chat.cwd)) folders.append(chat.cwd);
        if (folders.size() == 8) break;
    }
    return folders;
}

void Store::setFailure(const QString& failure) {
    if (failure_ == failure) return;
    failure_ = failure;
    emit failureChanged();
}

Transcript* Store::transcript(const QString& id) {
    if (Transcript* known = transcripts_.value(id)) return known;
    if (!chats_.find(id)) {
        QQmlEngine::setObjectOwnership(&nobody_, QQmlEngine::CppOwnership);
        return &nobody_;
    }
    auto* transcript = new Transcript(this);
    QQmlEngine::setObjectOwnership(transcript, QQmlEngine::CppOwnership);
    transcripts_[id] = transcript;
    load(id);
    return transcript;
}

void Store::load(const QString& id) {
    Transcript* transcript = transcripts_.value(id);
    if (!transcript || !connection_) return;
    connection_->request(
        "history", {{"session", id}, {"after", transcript->lastSeq()}},
        [this, id](const QJsonObject& reply, const QString& error) {
            Transcript* transcript = transcripts_.value(id);
            if (!transcript || !error.isEmpty()) return;
            QList<Event> events;
            for (const auto& value : reply["events"].toArray())
                if (const auto event = Event::from(value.toObject())) events.append(*event);
            transcript->load(events);
        });
}

void Store::reloadAll() {
    for (auto it = transcripts_.cbegin(); it != transcripts_.cend(); ++it) {
        it.value()->unload();
        load(it.key());
    }
}

void Store::handle(const QJsonObject& message) {
    if (message["hello"].isObject()) {
        const QJsonObject hello = message["hello"].toObject();
        setLink(true, {});
        if (home_ != hello["home"].toString()) {
            home_ = hello["home"].toString();
            emit homeChanged();
        }
        std::vector<SessionMeta> chats;
        for (const auto& value : hello["sessions"].toArray())
            if (const auto chat = SessionMeta::from(value.toObject())) chats.push_back(*chat);
        chats_.replace(std::move(chats));
        if (!selected_.isEmpty() && !chats_.find(selected_)) setSelected({});
        setModels(hello["models"]);
        setUsage(hello["usage"]);
        // After a reconnect, each open chat reads what it missed.
        reloadAll();
        refreshUsage(false);
    } else if (message["event"].isObject()) {
        const QJsonObject json = message["event"].toObject();
        const auto event = Event::from(json);
        Transcript* transcript = transcripts_.value(json["session"].toString());
        if (!event || !transcript) return;
        if (transcript->loaded())
            transcript->apply(*event);
        else
            transcript->hold(*event);
    } else if (message["delta"].isObject()) {
        const QJsonObject delta = message["delta"].toObject();
        Transcript* transcript = transcripts_.value(delta["session"].toString());
        if (transcript && transcript->loaded()) transcript->delta(delta["body"].toObject());
    } else if (message["session"].isObject()) {
        if (const auto chat = SessionMeta::from(message["session"].toObject())) chats_.put(*chat);
    } else if (message["deleted"].isString()) {
        const QString id = message["deleted"].toString();
        // The view lets go of the transcript before it goes.
        if (selected_ == id) setSelected({});
        chats_.remove(id);
        if (Transcript* transcript = transcripts_.take(id)) transcript->deleteLater();
    } else if (message["usage"].isObject()) {
        setUsage(message["usage"]);
    } else if (message.contains("models") && !message["models"].isNull()) {
        setModels(message["models"]);
    } else if (message["lagged"].toBool()) {
        reloadAll();
    }
}

void Store::setModels(const QJsonValue& list) {
    QVariantList models;
    for (const auto& value : list.toArray()) {
        const QJsonObject model = value.toObject();
        const QString id = model["value"].toString();
        if (id.isEmpty() || id == "default") continue;
        QStringList efforts;
        for (const auto& effort : model["supportedEffortLevels"].toArray())
            if (effort.isString()) efforts.append(effort.toString());
        models.append(QVariantMap{
            {"value", id}, {"name", model["displayName"].toString(id)}, {"efforts", efforts}});
    }
    if (models.isEmpty() || models == models_) return;
    models_ = models;
    emit modelsChanged();
}

void Store::setUsage(const QJsonValue& usage) {
    if (!usage["at"].isDouble()) return;
    usage_ = usageLimits(usage.toObject());
    hasUsage_ = true;
    emit usageChanged();
}

void Store::request(const QString& op, QJsonObject fields, Connection::Reply reply) {
    if (!connection_) {
        setFailure("Harness is not connected to its service.");
        return;
    }
    connection_->request(op, std::move(fields),
                         [this, reply](const QJsonObject& answer, const QString& error) {
                             if (!error.isEmpty())
                                 setFailure(error);
                             else if (reply)
                                 reply(answer, error);
                         });
}

void Store::refreshUsage(bool force) {
    request("usage", {{"force", force}},
            [this](const QJsonObject& reply, const QString&) { setUsage(reply["usage"]); });
}

void Store::send(const QString& id, const QString& text) {
    request("send", {{"session", id}, {"text", text}});
}

void Store::create(const QString& cwd, const QString& model, const QString& effort,
                   const QString& mode, bool chrome, const QString& text) {
    request("create",
            {{"cwd", cwd}, {"model", model}, {"effort", effort}, {"mode", mode}, {"chrome", chrome}},
            [this, text](const QJsonObject& reply, const QString&) {
                const auto chat = SessionMeta::from(reply["session"].toObject());
                if (!chat) return;
                if (!chats_.find(chat->id)) chats_.put(*chat);
                setSelected(chat->id);
                send(chat->id, text);
            });
}

void Store::decide(const QString& id, const QString& requestId, bool allow, bool always) {
    request("permission", {{"session", id},
                           {"request_id", requestId},
                           {"behavior", allow ? "allow" : "deny"},
                           {"always", always}});
}

void Store::answer(const QString& id, const QString& askId, const QString& text) {
    request("answer", {{"session", id}, {"ask_id", askId}, {"answer", text}});
}

void Store::interrupt(const QString& id) {
    request("interrupt", {{"session", id}});
}

void Store::stopClaude(const QString& id) {
    request("stop", {{"session", id}});
}

void Store::remove(const QString& id) {
    request("delete", {{"session", id}});
}

void Store::update(const QString& id, const QVariantMap& fields) {
    QJsonObject json = QJsonObject::fromVariantMap(fields);
    json["session"] = id;
    request("update", json);
}

QVariant Store::choice(const QString& key) const {
    return settings_ ? settings_->value("new-chat/" + key) : QVariant();
}

void Store::setChoice(const QString& key, const QVariant& value) {
    if (settings_) settings_->setValue("new-chat/" + key, value);
}

QString Store::shortFolder(const QString& folder) const {
    if (home_.isEmpty()) return folder;
    if (folder == home_) return "~";
    if (folder.startsWith(home_ + "/")) return "~" + folder.mid(home_.size());
    return folder;
}

QUrl Store::folderAddress(const QString& folder) {
    return QUrl::fromLocalFile(folder);
}

QString Store::localPath(const QUrl& address) {
    return address.toLocalFile();
}

QString Store::ago(const QDateTime& then, const QDateTime& now) {
    const qint64 seconds = then.secsTo(now);
    if (seconds < 60) return "just now";
    if (seconds < 3600) return QString("%1 min ago").arg(seconds / 60);
    if (seconds < 86400) return QString("%1 h ago").arg(seconds / 3600);
    const qint64 days = then.daysTo(now);
    if (days <= 1) return "yesterday";
    if (days < 7) return QString("%1 days ago").arg(days);
    return QLocale().toString(then.date(), QLocale::ShortFormat);
}

}  // namespace harness::models
