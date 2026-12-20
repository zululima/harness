#include <gtest/gtest.h>

#include <QFile>
#include <QScopeGuard>
#include <QSet>
#include <QSettings>

#include "window.h"

namespace {

using namespace harness::models;
using harness::test::eventually;
using harness::test::Window;

// Runs a real chat through the window, by typing and clicking, on the plan of the Claude Code
// the service starts. It runs only when HARNESS_TEST_DATA names the data folder of a running
// service.
TEST(LiveWindowTests, AChatTypedAndClickedThrough) {
    const QString data = qEnvironmentVariable("HARNESS_TEST_DATA");
    if (data.isEmpty()) GTEST_SKIP() << "HARNESS_TEST_DATA names no running service";
    const QString work = QDir(data).filePath("work-window");
    ASSERT_TRUE(QDir().mkpath(work));
    QFile::remove(QDir(work).filePath("window.txt"));

    // The choices a person would make in the form, as the app keeps them.
    auto settings = std::make_unique<QSettings>(QDir(data).filePath("window-test.conf"),
                                                QSettings::IniFormat);
    settings->setValue("new-chat/cwd", work);
    settings->setValue("new-chat/model", "haiku");
    settings->setValue("new-chat/effort", "low");
    settings->setValue("new-chat/mode", "manual");
    settings->setValue("new-chat/chrome", false);
    Store store([data] { return findService(data); }, std::move(settings));
    store.start();
    ASSERT_TRUE(eventually([&] { return store.connected(); }, 10));
    ASSERT_TRUE(eventually([&] { return !store.models().isEmpty(); }, 60));

    Window window(&store);
    ASSERT_TRUE(window.window()) << window.warnings.join('\n').toStdString();
    EXPECT_TRUE(window.named("model")->property("currentText").toString().startsWith("Haiku"));
    EXPECT_EQ(window.named("effort")->property("currentText").toString(), "low");
    EXPECT_EQ(window.named("mode")->property("currentText").toString(), "Ask every time");
    EXPECT_TRUE(window.shows("Weekly limits, reset ", 60));
    window.shot("live-new-chat");

    window.click(window.named("message"));
    window.type("Use the Write tool to create window.txt containing ok. Then ask me with the "
                "mcp__harness__ask tool: Tea or coffee? with the options Tea and Coffee. Then "
                "reply with one short sentence that has a `code` word in it.");
    window.press(Qt::Key_Return);
    ASSERT_TRUE(eventually([&] { return !store.selected().isEmpty(); }, 10));
    const QString id = store.selected();
    const auto tidy = qScopeGuard([&] {
        store.remove(id);
        EXPECT_TRUE(eventually([&] { return store.chats()->find(id) == nullptr; }, 10));
    });

    QQuickItem* allow = window.named("allow", 120);
    ASSERT_TRUE(allow);
    EXPECT_TRUE(window.shows("Claude wants to use Write"));
    EXPECT_TRUE(eventually([&] { return store.selectedChat()["state"] == "waiting"; }, 10));
    window.shot("live-approval");
    window.click(allow);

    QQuickItem* coffee = window.named("option-Coffee", 120);
    ASSERT_TRUE(coffee);
    window.shot("live-question");
    window.click(coffee);
    EXPECT_TRUE(window.shows("You answered: Coffee", 30));

    // The rules of the Claude Code under test can add a question of their own, such as
    // whether to archive. Each gets a click on its last option, so that the turn ends.
    QSet<QString> answered;
    ASSERT_TRUE(eventually(
        [&] {
            for (const Row& row : store.transcript(id)->rows()) {
                const QuestionAsk& ask = row.question;
                if (row.kind != Row::Kind::Question || ask.answer || ask.cancelled ||
                    ask.options.isEmpty() || answered.contains(ask.askId))
                    continue;
                if (QQuickItem* option = window.named("option-" + ask.options.last(), 5)) {
                    answered.insert(ask.askId);
                    window.shot("live-second-question");
                    window.click(option);
                }
                break;
            }
            return store.selectedChat()["state"] == "idle" && store.transcript(id)->count() > 4;
        },
        420));
    EXPECT_TRUE(QFile::exists(QDir(work).filePath("window.txt")));
    EXPECT_TRUE(window.named("row-assistant"));
    EXPECT_TRUE(window.shows("Allowed"));
    EXPECT_TRUE(window.reachable(window.named("message")));
    window.shot("live-chat");
    EXPECT_TRUE(window.warnings.isEmpty()) << window.warnings.join('\n').toStdString();

    window.click(window.named("chat-" + id), Qt::RightButton);
    window.click(window.withText("Delete Chat"));
    window.click(window.withText("Delete"));
    EXPECT_TRUE(eventually([&] { return store.chats()->find(id) == nullptr; }, 10));
    EXPECT_TRUE(window.named("folder"));
}

}  // namespace
