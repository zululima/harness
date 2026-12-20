#pragma once

#include <QAbstractListModel>
#include <QHash>
#include <QJsonObject>
#include <QStringList>
#include <QTimer>
#include <QtQml/qqmlregistration.h>

#include <optional>
#include <vector>

#include "harness/models/markdown.h"

namespace harness::models {

struct ToolCall {
    QString name = {};
    QString detail = {};
    std::optional<QString> result = {};
    bool failed = false;

    bool operator==(const ToolCall&) const = default;
};

struct PermissionAsk {
    QString requestId = {};
    QString tool = {};
    QString detail = {};
    QString note = {};
    bool canAlways = false;
    // allow, always, deny or cancelled once it is answered.
    std::optional<QString> answer = {};

    bool operator==(const PermissionAsk&) const = default;
};

struct QuestionAsk {
    QString askId = {};
    QString question = {};
    QStringList options = {};
    std::optional<QString> answer = {};
    bool cancelled = false;

    bool operator==(const QuestionAsk&) const = default;
};

// Each member has a default so that a row is written with only the ones its kind uses.
struct Row {
    enum class Kind { User, Assistant, Tool, Permission, Question, Notice };

    QString id = {};
    Kind kind = Kind::Notice;
    // What the user wrote, or the notice.
    QString text = {};
    QList<Block> blocks = {};
    ToolCall tool = {};
    PermissionAsk permission = {};
    QuestionAsk question = {};

    bool operator==(const Row&) const = default;
};

struct Event {
    qint64 seq = 0;
    QString kind;
    QJsonObject body;

    static std::optional<Event> from(const QJsonObject& json);
};

// One chat as the app shows it, built from the service's stored events and its live deltas.
// As a list it holds the rows from the last 300 on, and showEarlier adds the ones before.
class Transcript : public QAbstractListModel {
    Q_OBJECT
    QML_ELEMENT
    QML_UNCREATABLE("The store makes each chat's transcript")
    Q_PROPERTY(int count READ count NOTIFY countChanged)
    Q_PROPERTY(bool hasEarlier READ hasEarlier NOTIFY countChanged)
    // The text of the reply being written, until its finished message arrives.
    Q_PROPERTY(QString live READ live NOTIFY liveChanged)
    Q_PROPERTY(QVariantList liveBlocks READ liveBlocks NOTIFY liveChanged)
    Q_PROPERTY(bool thinking READ thinking NOTIFY thinkingChanged)
    Q_PROPERTY(bool loaded READ loaded NOTIFY loadedChanged)

public:
    enum Role { Entry = Qt::UserRole + 1 };
    static constexpr int page = 300;

    explicit Transcript(QObject* parent = nullptr);

    int rowCount(const QModelIndex& parent = {}) const override;
    QVariant data(const QModelIndex& index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    int count() const { return rowCount(); }
    bool hasEarlier() const { return first_ > 0; }
    QString live() const { return live_; }
    QVariantList liveBlocks() const;
    bool thinking() const { return thinking_; }
    bool loaded() const { return loaded_; }
    qint64 lastSeq() const { return lastSeq_; }
    const std::vector<Row>& rows() const { return rows_; }

    void apply(const Event& event);
    void delta(const QJsonObject& body);
    // An event that came while the history was still being read.
    void hold(const Event& event) { pending_.append(event); }
    // The history the service gave, then every event held meanwhile.
    void load(const QList<Event>& history);
    void unload();

    Q_INVOKABLE void showEarlier();

    static ToolCall describe(const QString& tool, const QJsonObject& input);

signals:
    void countChanged();
    void liveChanged();
    void thinkingChanged();
    void loadedChanged();

private:
    void claude(const QJsonObject& body, qint64 seq);
    void add(Row row);
    template <typename Edit>
    void change(const QString& id, Edit edit);
    void clearLive();
    void setThinking(bool thinking);

    std::vector<Row> rows_;
    QHash<QString, int> index_;
    int first_ = 0;
    bool quiet_ = false;
    bool everLoaded_ = false;
    bool loaded_ = false;
    qint64 lastSeq_ = 0;
    QList<Event> pending_;

    // Laying out a long text at every delta leaves the window behind a long reply, so deltas
    // gather in written_ and live_ takes them a few times a second.
    QString live_;
    QString written_;
    qsizetype writtenBytes_ = 0;
    QTimer redraw_;
    bool thinking_ = false;
};

}  // namespace harness::models
