#include <gtest/gtest.h>

#include <QDir>
#include <QFile>
#include <QScopeGuard>
#include <QSet>

#include "eventually.h"
#include "harness/models/store.h"

namespace {

using namespace harness::models;
using harness::test::eventually;

const Row* open(const Transcript& transcript, Row::Kind kind) {
    for (const Row& row : transcript.rows()) {
        if (row.kind != kind) continue;
        if (kind == Row::Kind::Permission && !row.permission.answer) return &row;
        if (kind == Row::Kind::Question && !row.question.answer && !row.question.cancelled)
            return &row;
    }
    return nullptr;
}

// Runs a real chat through a Harness service, on the plan of the Claude Code it starts. It runs
// only when HARNESS_TEST_DATA names the data folder of a running service.
TEST(LiveTests, AChatWithAnApprovalAndAQuestion) {
    const QString data = qEnvironmentVariable("HARNESS_TEST_DATA");
    if (data.isEmpty()) GTEST_SKIP() << "HARNESS_TEST_DATA names no running service";
    const QString work = QDir(data).filePath("work-linux");
    ASSERT_TRUE(QDir().mkpath(work));
    QFile::remove(QDir(work).filePath("linux.txt"));

    Store store([data] { return findService(data); });
    store.start();
    ASSERT_TRUE(eventually([&] { return store.connected(); }, 10));
    ASSERT_TRUE(eventually([&] { return !store.models().isEmpty(); }, 60));
    ASSERT_TRUE(eventually([&] { return store.hasUsage(); }, 60));

    store.create(work, "haiku", "low", "manual", false,
                 "Use the Write tool to create linux.txt containing ok. Then ask me with the "
                 "mcp__harness__ask tool: Tea or coffee? with the options Tea and Coffee. Then "
                 "reply with one short sentence that has a `code` word in it.");
    ASSERT_TRUE(eventually([&] { return !store.selected().isEmpty(); }, 10));
    const QString id = store.selected();
    Transcript* transcript = store.transcript(id);
    const auto tidy = qScopeGuard([&] {
        store.remove(id);
        EXPECT_TRUE(eventually([&] { return store.chats()->find(id) == nullptr; }, 10));
    });

    ASSERT_TRUE(eventually([&] { return open(*transcript, Row::Kind::Permission); }, 120));
    EXPECT_TRUE(eventually([&] { return store.selectedChat()["state"] == "waiting"; }, 10));
    store.decide(id, open(*transcript, Row::Kind::Permission)->permission.requestId, true);

    ASSERT_TRUE(eventually([&] { return open(*transcript, Row::Kind::Question); }, 120));
    EXPECT_EQ(open(*transcript, Row::Kind::Question)->question.options,
              (QStringList{"Tea", "Coffee"}));
    store.answer(id, open(*transcript, Row::Kind::Question)->question.askId, "Coffee");

    // The rules of the Claude Code under test can add a question of their own, such as
    // whether to archive. Each gets its last option, so that the turn ends.
    QSet<QString> answered;
    ASSERT_TRUE(eventually(
        [&] {
            const Row* more = open(*transcript, Row::Kind::Question);
            if (more && !answered.contains(more->question.askId)) {
                answered.insert(more->question.askId);
                store.answer(id, more->question.askId, more->question.options.value(
                                 more->question.options.size() - 1, "No"));
            }
            return store.selectedChat()["state"] == "idle" && transcript->rows().size() > 4;
        },
        420));

    EXPECT_TRUE(QFile::exists(QDir(work).filePath("linux.txt")));
    const auto has = [&](auto&& test) {
        return std::ranges::any_of(transcript->rows(), test);
    };
    EXPECT_TRUE(has([](const Row& row) { return row.kind == Row::Kind::Assistant; }));
    EXPECT_TRUE(has([](const Row& row) {
        return row.kind == Row::Kind::Tool && row.tool.result.has_value();
    }));

    // A second client, as the app is after it was quit and opened again, reads the same chat.
    Store second([data] { return findService(data); });
    second.start();
    ASSERT_TRUE(eventually([&] { return second.connected(); }, 10));
    Transcript* again = second.transcript(id);
    ASSERT_TRUE(eventually([&] { return again->loaded(); }, 10));
    EXPECT_EQ(again->rows(), transcript->rows());
}

}  // namespace
