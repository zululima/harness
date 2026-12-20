#include "harness/models/chat_list.h"

#include <algorithm>

namespace harness::models {

std::optional<SessionMeta> SessionMeta::from(const QJsonObject& json) {
    if (!json["id"].isString()) return std::nullopt;
    return SessionMeta{
        .id = json["id"].toString(),
        .title = json["title"].toString(),
        .cwd = json["cwd"].toString(),
        .model = json["model"].toString(),
        .effort = json["effort"].toString(),
        .mode = json["mode"].toString(),
        .chrome = json["chrome"].toBool(),
        .created = QDateTime::fromMSecsSinceEpoch(json["created"].toInteger()),
        .updated = QDateTime::fromMSecsSinceEpoch(json["updated"].toInteger()),
        .state = json["state"].toString("idle")};
}

QString SessionMeta::folderName() const {
    const QString name = cwd.section('/', -1, -1, QString::SectionSkipEmpty);
    return name.isEmpty() ? cwd : name;
}

QVariantMap SessionMeta::map() const {
    return {{"id", id},         {"title", title.isEmpty() ? QString("New chat") : title},
            {"cwd", cwd},       {"folder", folderName()},
            {"model", model},   {"effort", effort},
            {"mode", mode},     {"chrome", chrome},
            {"state", state},   {"updated", updated}};
}

int ChatList::rowCount(const QModelIndex& parent) const {
    return parent.isValid() ? 0 : static_cast<int>(chats_.size());
}

QVariant ChatList::data(const QModelIndex& index, int role) const {
    if (!checkIndex(index, CheckIndexOption::IndexIsValid)) return {};
    const SessionMeta& chat = chats_[index.row()];
    switch (role) {
    case ChatId: return chat.id;
    case Title: return chat.title.isEmpty() ? QString("New chat") : chat.title;
    case Folder: return chat.folderName();
    case Updated: return chat.updated;
    case State: return chat.state;
    }
    return {};
}

QHash<int, QByteArray> ChatList::roleNames() const {
    return {{ChatId, "chatId"}, {Title, "title"}, {Folder, "folder"}, {Updated, "updated"},
            {State, "chatState"}};
}

const SessionMeta* ChatList::find(const QString& id) const {
    const auto found = std::ranges::find(chats_, id, &SessionMeta::id);
    return found == chats_.end() ? nullptr : &*found;
}

void ChatList::replace(std::vector<SessionMeta> chats) {
    std::ranges::stable_sort(chats, std::ranges::greater{}, &SessionMeta::updated);
    beginResetModel();
    chats_ = std::move(chats);
    endResetModel();
    emit countChanged();
}

void ChatList::put(const SessionMeta& chat) {
    const auto found = std::ranges::find(chats_, chat.id, &SessionMeta::id);
    const int from = static_cast<int>(found - chats_.begin());
    if (found != chats_.end()) {
        // A row that keeps its place only changes, so the view keeps its selection and scroll.
        const bool stays = (from == 0 || chats_[from - 1].updated >= chat.updated) &&
                           (from + 1 == rowCount() || chats_[from + 1].updated <= chat.updated);
        if (stays) {
            *found = chat;
            emit dataChanged(index(from), index(from));
            return;
        }
        beginRemoveRows({}, from, from);
        chats_.erase(found);
        endRemoveRows();
    }
    const auto before = std::ranges::find_if(
        chats_, [&](const SessionMeta& other) { return other.updated <= chat.updated; });
    const int to = static_cast<int>(before - chats_.begin());
    beginInsertRows({}, to, to);
    chats_.insert(before, chat);
    endInsertRows();
    emit countChanged();
}

void ChatList::remove(const QString& id) {
    const auto found = std::ranges::find(chats_, id, &SessionMeta::id);
    if (found == chats_.end()) return;
    const int at = static_cast<int>(found - chats_.begin());
    beginRemoveRows({}, at, at);
    chats_.erase(found);
    endRemoveRows();
    emit countChanged();
}

}  // namespace harness::models
