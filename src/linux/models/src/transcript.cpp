#include "harness/models/transcript.h"

#include <QJsonArray>
#include <QJsonDocument>

namespace harness::models {

namespace {

QString kindName(Row::Kind kind) {
    switch (kind) {
    case Row::Kind::User: return "user";
    case Row::Kind::Assistant: return "assistant";
    case Row::Kind::Tool: return "tool";
    case Row::Kind::Permission: return "permission";
    case Row::Kind::Question: return "question";
    case Row::Kind::Notice: return "notice";
    }
    return {};
}

QString outcome(const QString& answer) {
    if (answer == "allow") return "Allowed";
    if (answer == "always") return "Always allowed";
    if (answer == "deny") return "Denied";
    return "No longer needed";
}

QVariantList blockMaps(const QList<Block>& blocks) {
    QVariantList maps;
    for (const Block& block : blocks) {
        switch (block.kind) {
        case Block::Kind::Text:
            maps.append(QVariantMap{{"kind", "text"}, {"text", inlineHtml(block.text)}});
            break;
        case Block::Kind::Heading:
            maps.append(QVariantMap{{"kind", "heading"}, {"text", inlineHtml(block.text)}});
            break;
        case Block::Kind::Code:
            maps.append(QVariantMap{{"kind", "code"}, {"text", block.text}});
            break;
        }
    }
    return maps;
}

QVariantMap entry(const Row& row) {
    QVariantMap map{{"id", row.id}, {"kind", kindName(row.kind)}};
    switch (row.kind) {
    case Row::Kind::User:
    case Row::Kind::Notice:
        map["text"] = row.text;
        break;
    case Row::Kind::Assistant:
        map["blocks"] = blockMaps(row.blocks);
        break;
    case Row::Kind::Tool:
        map["name"] = row.tool.name;
        map["detail"] = row.tool.detail;
        map["summary"] = row.tool.detail.section('\n', 0, 0);
        map["result"] = row.tool.result.value_or(QString());
        map["finished"] = row.tool.result.has_value();
        map["failed"] = row.tool.failed;
        break;
    case Row::Kind::Permission: {
        const PermissionAsk& ask = row.permission;
        map["requestId"] = ask.requestId;
        map["tool"] = ask.tool;
        map["detail"] = ask.detail;
        // The detail of most calls opens with what the note says, such as the file's path.
        map["note"] = ask.detail.startsWith(ask.note) ? QString() : ask.note;
        map["canAlways"] = ask.canAlways;
        map["answered"] = ask.answer.has_value();
        map["outcome"] = ask.answer ? outcome(*ask.answer) : QString();
        break;
    }
    case Row::Kind::Question: {
        const QuestionAsk& ask = row.question;
        map["askId"] = ask.askId;
        map["question"] = ask.question;
        map["options"] = ask.options;
        map["answered"] = ask.answer.has_value() || ask.cancelled;
        map["outcome"] = ask.answer ? "You answered: " + *ask.answer
                                    : ask.cancelled ? QString("No longer needed") : QString();
        break;
    }
    }
    return map;
}

bool fromSubagent(const QJsonObject& body) {
    return !body["parent_tool_use_id"].isNull() && !body["parent_tool_use_id"].isUndefined();
}

}  // namespace

std::optional<Event> Event::from(const QJsonObject& json) {
    if (!json["seq"].isDouble() || !json["kind"].isString()) return std::nullopt;
    return Event{json["seq"].toInteger(), json["kind"].toString(), json["body"].toObject()};
}

Transcript::Transcript(QObject* parent) : QAbstractListModel(parent) {
    redraw_.setSingleShot(true);
    connect(&redraw_, &QTimer::timeout, this, [this] {
        live_ = written_;
        emit liveChanged();
    });
}

QVariantList Transcript::liveBlocks() const {
    return blockMaps(parseMarkdown(live_));
}

int Transcript::rowCount(const QModelIndex& parent) const {
    return parent.isValid() ? 0 : static_cast<int>(rows_.size()) - first_;
}

QVariant Transcript::data(const QModelIndex& index, int role) const {
    if (role != Entry || !checkIndex(index, CheckIndexOption::IndexIsValid)) return {};
    return entry(rows_[first_ + index.row()]);
}

QHash<int, QByteArray> Transcript::roleNames() const {
    return {{Entry, "entry"}};
}

void Transcript::apply(const Event& event) {
    if (event.seq <= lastSeq_) return;
    lastSeq_ = event.seq;
    const QJsonObject& body = event.body;
    const QString seq = QString::number(event.seq);
    if (event.kind == "user") {
        add({.id = "e" + seq, .kind = Row::Kind::User, .text = body["text"].toString()});
    } else if (event.kind == "claude") {
        claude(body, event.seq);
    } else if (event.kind == "permission") {
        const QString id = body["request_id"].toString();
        const QString tool = body["tool_name"].toString();
        PermissionAsk ask{
            .requestId = id,
            .tool = body["display_name"].toString(tool.isEmpty() ? "A tool" : tool),
            .detail = describe(tool, body["input"].toObject()).detail,
            .note = body["description"].toString(),
            .canAlways = body["can_always"].toBool()};
        add({.id = "p" + id, .kind = Row::Kind::Permission, .permission = ask});
    } else if (event.kind == "permission_answer") {
        change("p" + body["request_id"].toString(), [&](Row& row) {
            row.permission.answer = body["behavior"].toString("cancelled");
        });
    } else if (event.kind == "question") {
        const QString id = body["ask_id"].toString();
        QuestionAsk ask{.askId = id, .question = body["question"].toString()};
        for (const auto& option : body["options"].toArray())
            if (option.isString()) ask.options.append(option.toString());
        add({.id = "q" + id, .kind = Row::Kind::Question, .question = ask});
    } else if (event.kind == "question_answer") {
        change("q" + body["ask_id"].toString(), [&](Row& row) {
            if (body["answer"].isString()) row.question.answer = body["answer"].toString();
            row.question.cancelled = body["cancelled"].toBool();
        });
    } else if (event.kind == "notice") {
        add({.id = "e" + seq, .kind = Row::Kind::Notice, .text = body["text"].toString()});
    } else if (event.kind == "state") {
        if (body["state"].toString() == "idle") {
            clearLive();
            setThinking(false);
        }
    }
}

void Transcript::delta(const QJsonObject& body) {
    if (body["type"].toString() != "stream_event" || fromSubagent(body)) return;
    const QJsonObject event = body["event"].toObject();
    const QString type = event["type"].toString();
    if (type == "content_block_start") {
        clearLive();
        setThinking(event["content_block"]["type"].toString() == "thinking");
    } else if (type == "content_block_delta") {
        const QJsonObject delta = event["delta"].toObject();
        if (delta["type"].toString() != "text_delta" || !delta["text"].isString()) return;
        const QString text = delta["text"].toString();
        setThinking(false);
        written_ += text;
        writtenBytes_ += text.toUtf8().size();
        if (live_.isEmpty()) {
            live_ = written_;
            emit liveChanged();
        } else if (!redraw_.isActive()) {
            redraw_.start(60 + static_cast<int>(writtenBytes_ / 80));
        }
    }
}

void Transcript::load(const QList<Event>& history) {
    // The first read can hold thousands of rows, so the views hear of them once.
    const bool first = !everLoaded_;
    if (first) {
        beginResetModel();
        quiet_ = true;
    }
    for (const Event& event : history) apply(event);
    for (const Event& event : std::as_const(pending_)) apply(event);
    pending_.clear();
    if (first) {
        first_ = qMax(0, static_cast<int>(rows_.size()) - page);
        quiet_ = false;
        everLoaded_ = true;
        endResetModel();
        emit countChanged();
    }
    if (!loaded_) {
        loaded_ = true;
        emit loadedChanged();
    }
}

void Transcript::unload() {
    if (!loaded_) return;
    loaded_ = false;
    emit loadedChanged();
}

void Transcript::showEarlier() {
    if (first_ == 0) return;
    const int added = qMin(first_, page);
    beginInsertRows({}, 0, added - 1);
    first_ -= added;
    endInsertRows();
    emit countChanged();
}

void Transcript::claude(const QJsonObject& body, qint64 seq) {
    // What a subagent says stays out: its result comes back as the Agent tool's result.
    if (fromSubagent(body)) return;
    const QString type = body["type"].toString();
    const QString id = "e" + QString::number(seq);
    const QJsonValue content = body["message"]["content"];
    if (type == "assistant") {
        clearLive();
        int n = 0;
        for (const auto& value : content.toArray()) {
            const QJsonObject block = value.toObject();
            const QString part = QString("%1.%2").arg(seq).arg(n++);
            if (block["type"].toString() == "text") {
                const QString text = block["text"].toString();
                if (!text.trimmed().isEmpty())
                    add({.id = "e" + part, .kind = Row::Kind::Assistant,
                         .blocks = parseMarkdown(text)});
            } else if (block["type"].toString() == "tool_use") {
                const QString name = block["name"].toString();
                // The question card stands for the call of the app's own question tool.
                if (name.startsWith("mcp__harness__")) continue;
                add({.id = "t" + block["id"].toString(part), .kind = Row::Kind::Tool,
                     .tool = describe(name, block["input"].toObject())});
            }
        }
    } else if (type == "user") {
        if (content.isString()) {
            add({.id = id, .kind = Row::Kind::Notice, .text = content.toString()});
            return;
        }
        int n = 0;
        for (const auto& value : content.toArray()) {
            const QJsonObject block = value.toObject();
            const QString part = QString("%1.%2").arg(seq).arg(n++);
            if (block["type"].toString() == "tool_result") {
                QString text = block["content"].toString();
                if (!block["content"].isString()) {
                    QStringList texts;
                    for (const auto& piece : block["content"].toArray())
                        if (piece.toObject()["text"].isString())
                            texts.append(piece.toObject()["text"].toString());
                    text = texts.join('\n');
                }
                change("t" + block["tool_use_id"].toString(), [&](Row& row) {
                    row.tool.result = text.left(6000);
                    row.tool.failed = block["is_error"].toBool();
                });
            } else if (block["type"].toString() == "text") {
                // The result that follows an interrupt already adds "Stopped."
                const QString text = block["text"].toString();
                if (!text.startsWith("[Request interrupted"))
                    add({.id = "e" + part, .kind = Row::Kind::Notice, .text = text});
            }
        }
    } else if (type == "result") {
        clearLive();
        setThinking(false);
        if (body["is_error"].toBool()) {
            const bool stopped = body["terminal_reason"].toString().startsWith("aborted");
            const QString reason =
                body["result"].toString(body["subtype"].toString("an error"));
            add({.id = id, .kind = Row::Kind::Notice,
                 .text = stopped ? QString("Stopped.")
                                 : QString("Claude Code ended the turn with %1.").arg(reason)});
        }
    }
}

void Transcript::add(Row row) {
    if (index_.contains(row.id)) return;
    const int at = static_cast<int>(rows_.size());
    index_[row.id] = at;
    if (quiet_) {
        rows_.push_back(std::move(row));
        return;
    }
    beginInsertRows({}, at - first_, at - first_);
    rows_.push_back(std::move(row));
    endInsertRows();
    emit countChanged();
}

template <typename Edit>
void Transcript::change(const QString& id, Edit edit) {
    const auto found = index_.constFind(id);
    if (found == index_.constEnd()) return;
    edit(rows_[*found]);
    if (!quiet_ && *found >= first_)
        emit dataChanged(index(*found - first_), index(*found - first_), {Entry});
}

void Transcript::clearLive() {
    redraw_.stop();
    written_.clear();
    writtenBytes_ = 0;
    if (live_.isEmpty()) return;
    live_.clear();
    emit liveChanged();
}

void Transcript::setThinking(bool thinking) {
    if (thinking_ == thinking) return;
    thinking_ = thinking;
    emit thinkingChanged();
}

ToolCall Transcript::describe(const QString& tool, const QJsonObject& input) {
    QString title = tool;
    if (tool.startsWith("mcp__")) {
        const QStringList parts = tool.mid(5).split("__");
        if (parts.size() > 1) title = parts.first() + ": " + parts.mid(1).join(' ');
    }
    QString detail;
    bool named = false;
    for (const char* key : {"command", "file_path", "pattern", "url", "query", "description",
                            "prompt", "skill", "path"}) {
        if (!input[QLatin1StringView(key)].isString()) continue;
        detail = input[QLatin1StringView(key)].toString();
        named = true;
        break;
    }
    if (!named && !input.isEmpty())
        detail = QString::fromUtf8(QJsonDocument(input).toJson(QJsonDocument::Compact));
    if (input["content"].isString()) detail += "\n\n" + input["content"].toString();
    if (input["old_string"].isString() && input["new_string"].isString())
        detail += QString("\n\nReplace:\n%1\n\nWith:\n%2")
                      .arg(input["old_string"].toString(), input["new_string"].toString());
    return {.name = title, .detail = detail.left(2000)};
}

}  // namespace harness::models
