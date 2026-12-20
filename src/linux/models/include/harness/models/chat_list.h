#pragma once

#include <QAbstractListModel>
#include <QDateTime>
#include <QJsonObject>
#include <QtQml/qqmlregistration.h>

#include <optional>
#include <vector>

namespace harness::models {

struct SessionMeta {
    QString id;
    QString title;
    QString cwd;
    QString model;
    QString effort;
    QString mode;
    bool chrome = false;
    QDateTime created;
    QDateTime updated;
    QString state = "idle";

    static std::optional<SessionMeta> from(const QJsonObject& json);
    QString folderName() const;
    QVariantMap map() const;

    bool operator==(const SessionMeta&) const = default;
};

// The chats of the service, the one changed last first.
class ChatList : public QAbstractListModel {
    Q_OBJECT
    QML_ELEMENT
    QML_UNCREATABLE("The store holds the chats")
    Q_PROPERTY(int count READ count NOTIFY countChanged)

public:
    enum Role { ChatId = Qt::UserRole + 1, Title, Folder, Updated, State };

    using QAbstractListModel::QAbstractListModel;

    int rowCount(const QModelIndex& parent = {}) const override;
    QVariant data(const QModelIndex& index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    int count() const { return rowCount(); }
    const std::vector<SessionMeta>& chats() const { return chats_; }
    const SessionMeta* find(const QString& id) const;

    void replace(std::vector<SessionMeta> chats);
    void put(const SessionMeta& chat);
    void remove(const QString& id);

signals:
    void countChanged();

private:
    std::vector<SessionMeta> chats_;
};

}  // namespace harness::models
