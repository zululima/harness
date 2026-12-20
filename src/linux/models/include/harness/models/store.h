#pragma once

#include <QHash>
#include <QLocale>
#include <QObject>
#include <QSettings>
#include <QUrl>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

#include <functional>
#include <memory>

#include "harness/models/chat_list.h"
#include "harness/models/connection.h"
#include "harness/models/daemon.h"
#include "harness/models/transcript.h"

namespace harness::models {

struct UsageLimit {
    QString label;
    int percent = 0;
    QDateTime resets;

    bool operator==(const UsageLimit&) const = default;
};

// The plan's limits as the service's usage message gives them.
QList<UsageLimit> usageLimits(const QJsonObject& usage);

// What the app knows of one Harness service: its chats, models and limits, kept current over
// one connection that is made again whenever it drops. It keeps no chat of its own.
class Store : public QObject {
    Q_OBJECT
    QML_ELEMENT
    QML_UNCREATABLE("The app makes the store")
    Q_PROPERTY(bool connected READ connected NOTIFY linkChanged)
    // Empty while connected, else what the window says about the connection.
    Q_PROPERTY(QString linkText READ linkText NOTIFY linkChanged)
    Q_PROPERTY(harness::models::ChatList* chats READ chats CONSTANT)
    // The chat on screen, empty for the new chat form.
    Q_PROPERTY(QString selected READ selected WRITE setSelected NOTIFY selectedChanged)
    Q_PROPERTY(QVariantMap selectedChat READ selectedChat NOTIFY selectedChatChanged)
    Q_PROPERTY(QVariantList models READ models NOTIFY modelsChanged)
    Q_PROPERTY(QVariantList modes READ modes CONSTANT)
    Q_PROPERTY(QVariantList limits READ limits NOTIFY usageChanged)
    Q_PROPERTY(QString limitsCaption READ limitsCaption NOTIFY usageChanged)
    Q_PROPERTY(QString home READ home NOTIFY homeChanged)
    Q_PROPERTY(QStringList recentFolders READ recentFolders NOTIFY recentFoldersChanged)
    Q_PROPERTY(QString failure READ failure WRITE setFailure NOTIFY failureChanged)

public:
    using Finder = std::function<Found()>;

    // The settings keep what the last new chat chose. Without them nothing is kept.
    explicit Store(Finder finder, std::unique_ptr<QSettings> settings = nullptr,
                   QObject* parent = nullptr);
    ~Store() override;

    void start();
    void stop();
    void setRetryInterval(int ms) { retryMs_ = ms; }

    bool connected() const { return connected_; }
    QString linkText() const;
    ChatList* chats() { return &chats_; }
    QString selected() const { return selected_; }
    void setSelected(const QString& id);
    QVariantMap selectedChat() const;
    QVariantList models() const { return models_; }
    QVariantList modes() const;
    QVariantList limits() const;
    QString limitsCaption() const;
    const QList<UsageLimit>& usage() const { return usage_; }
    bool hasUsage() const { return hasUsage_; }
    QString home() const { return home_; }
    QStringList recentFolders() const;
    QString failure() const { return failure_; }
    void setFailure(const QString& failure);

    // The chat's transcript, read from the service at the first ask.
    Q_INVOKABLE harness::models::Transcript* transcript(const QString& id);

    // Starts a chat with its first message and puts it on screen.
    Q_INVOKABLE void create(const QString& cwd, const QString& model, const QString& effort,
                            const QString& mode, bool chrome, const QString& text);
    Q_INVOKABLE void send(const QString& id, const QString& text);
    Q_INVOKABLE void decide(const QString& id, const QString& requestId, bool allow,
                            bool always = false);
    Q_INVOKABLE void answer(const QString& id, const QString& askId, const QString& text);
    Q_INVOKABLE void interrupt(const QString& id);
    Q_INVOKABLE void stopClaude(const QString& id);
    Q_INVOKABLE void remove(const QString& id);
    Q_INVOKABLE void update(const QString& id, const QVariantMap& fields);
    Q_INVOKABLE void refreshUsage(bool force = true);

    // What the last new chat chose for cwd, model, effort, mode and chrome.
    Q_INVOKABLE QVariant choice(const QString& key) const;
    Q_INVOKABLE void setChoice(const QString& key, const QVariant& value);

    // A folder with the home folder written as ~.
    Q_INVOKABLE QString shortFolder(const QString& folder) const;
    Q_INVOKABLE static QUrl folderAddress(const QString& folder);
    Q_INVOKABLE static QString localPath(const QUrl& address);

    // How long ago a chat changed, as the list says it.
    Q_INVOKABLE static QString ago(const QDateTime& then, const QDateTime& now);
    static QString limitsCaption(const QList<UsageLimit>& limits, const QLocale& locale);

signals:
    void linkChanged();
    void selectedChanged();
    void selectedChatChanged();
    void modelsChanged();
    void usageChanged();
    void homeChanged();
    void recentFoldersChanged();
    void failureChanged();

private:
    void connectNow();
    void handle(const QJsonObject& message);
    void load(const QString& id);
    void reloadAll();
    void request(const QString& op, QJsonObject fields, Connection::Reply reply = {});
    void setModels(const QJsonValue& list);
    void setUsage(const QJsonValue& usage);
    void setLink(bool connected, const QString& reason);
    void chatsChanged();

    Finder finder_;
    std::unique_ptr<QSettings> settings_;
    Connection* connection_ = nullptr;
    QTimer retry_;
    int retryMs_ = 2000;
    bool running_ = false;
    bool connected_ = false;
    QString linkReason_;

    ChatList chats_;
    QHash<QString, Transcript*> transcripts_;
    // What a view of no chat reads, such as one that is closing.
    Transcript nobody_;
    QString selected_;
    QVariantList models_;
    QList<UsageLimit> usage_;
    bool hasUsage_ = false;
    QString home_;
    QString failure_;
};

}  // namespace harness::models
