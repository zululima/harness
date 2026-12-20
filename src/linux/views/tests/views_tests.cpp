#include <gtest/gtest.h>

#include <QJsonArray>

#include "fake_service.h"
#include "window.h"

namespace {

using namespace harness::models;
using harness::test::eventually;
using harness::test::FakeService;
using harness::test::Window;

const qint64 minute = 60000;

// The window over the fake service, with three chats: one idle, one that waits for the user
// and one that is running.
struct ViewsTests : testing::Test {
    FakeService service;
    Store store{[this] { return service.found(); }};

    ViewsTests() {
        const qint64 now = QDateTime::currentMSecsSinceEpoch();
        service.addSession("notes", "Tidy the notes", "/home/sam/notes", now - 190 * minute);
        service.addSession("kettle", "Fix the kettle timer", "/home/sam/Projects/kettle",
                           now - 4 * minute, "waiting");
        service.addSession("tests", "", "/home/sam/Projects/kettle", now, "running");
        store.setRetryInterval(20);

        service.event("kettle", "user", {{"text", "The timer rings a minute late. Find out why and fix it."}});
        service.event("kettle", "claude",
                      FakeService::assistant(
                          "## What I found\nThe timer counts from when the **heater** stops, see "
                          "[the manual](https://example.com/kettle).\n\n- `start` is set too late\n"
                          "- the bell waits for it\n\n```cpp\nbell.ringAt(start + boil);\n```"));
        service.event("kettle", "claude",
                      FakeService::toolUse("t1", "Read", {{"file_path", "/home/sam/Projects/kettle/timer.cpp"}}));
        service.event("kettle", "claude", FakeService::toolResult("t1", "int start = now();\nint boil = 180;"));
        service.event("kettle", "claude",
                      FakeService::toolUse("t2", "Edit",
                                           {{"file_path", "/home/sam/Projects/kettle/timer.cpp"},
                                            {"old_string", "start = heaterOff;"},
                                            {"new_string", "start = heaterOn;"}}));
        service.event("kettle", "permission",
                      {{"request_id", "r1"}, {"tool_name", "Edit"}, {"display_name", "Edit"},
                       {"description", "/home/sam/Projects/kettle/timer.cpp"},
                       {"input", QJsonObject{{"file_path", "/home/sam/Projects/kettle/timer.cpp"},
                                             {"old_string", "start = heaterOff;"},
                                             {"new_string", "start = heaterOn;"}}},
                       {"can_always", true}});
        service.event("kettle", "question",
                      {{"ask_id", "a1"}, {"question", "Tea or coffee while it builds?"},
                       {"options", QJsonArray{"Tea", "Coffee"}}});
    }

    void connect() {
        store.start();
        ASSERT_TRUE(eventually([&] { return store.connected(); }));
    }
};

TEST_F(ViewsTests, TheWindowOpensOnTheChatsTheLimitsAndANewChat) {
    connect();
    Window window(&store);
    ASSERT_TRUE(window.window()) << window.warnings.join('\n').toStdString();
    for (const char* words : {"Chats", "Tidy the notes", "Fix the kettle timer", "New chat",
                              "kettle, just now", "kettle, 4 min ago", "notes, 3 h ago",
                              "All models", "56%", "Fable", "44%", "Weekly limits, reset ",
                              "Default model", "Default effort", "Default mode", "Chrome"})
        EXPECT_TRUE(window.shows(words)) << words;
    EXPECT_EQ(window.named("folder")->property("text").toString(), "~");
    EXPECT_EQ(window.named("message")->property("placeholderText").toString(), "Message Claude");
    EXPECT_FALSE(window.named("send")->property("enabled").toBool());
    EXPECT_TRUE(window.gone("link"));
    for (const char* name : {"newChat", "chat-kettle", "limits", "folder", "message", "send",
                             "model", "effort", "mode", "chrome"})
        EXPECT_TRUE(window.reachable(window.named(name))) << name;
    window.shot("new-chat");
    EXPECT_TRUE(window.warnings.isEmpty()) << window.warnings.join('\n').toStdString();
}

TEST_F(ViewsTests, ANewChatGoesOutWithItsChoices) {
    connect();
    Window window(&store);
    ASSERT_TRUE(window.window()) << window.warnings.join('\n').toStdString();
    window.click(window.named("message"));
    window.type("hello there");
    EXPECT_TRUE(window.named("send")->property("enabled").toBool());
    window.click(window.named("chrome"));
    window.click(window.named("mode"));
    window.click(window.withText("Plan"));
    window.click(window.named("folder"));
    window.shot("folder-menu");
    window.click(window.withText("~/notes"));
    EXPECT_EQ(window.named("folder")->property("text").toString(), "~/notes");
    window.click(window.named("send"));

    ASSERT_TRUE(eventually([&] { return service.requestsOf("send").size() == 1; }));
    const QJsonObject made = service.requestsOf("create")[0];
    EXPECT_EQ(made["cwd"].toString(), "/home/sam/notes");
    EXPECT_EQ(made["mode"].toString(), "plan");
    EXPECT_EQ(made["model"].toString(), "");
    EXPECT_TRUE(made["chrome"].toBool());
    EXPECT_EQ(service.requestsOf("send")[0]["text"].toString(), "hello there");
    // The new chat is on screen, with what was said in it.
    EXPECT_EQ(store.selected(), "made1");
    EXPECT_TRUE(window.shows("hello there"));
    EXPECT_TRUE(window.named("transcript"));
    EXPECT_TRUE(window.warnings.isEmpty()) << window.warnings.join('\n').toStdString();
}

TEST_F(ViewsTests, AChatShowsItsRowsAndTakesAnApprovalAndAnAnswer) {
    connect();
    Window window(&store);
    ASSERT_TRUE(window.window()) << window.warnings.join('\n').toStdString();
    window.click(window.named("chat-kettle"));
    for (const char* words : {"The timer rings a minute late.", "What I found", "bell.ringAt(start + boil);",
                              "Read", "Claude wants to use Edit", "Tea or coffee while it builds?",
                              "Always allow", "Your own answer"})
        EXPECT_TRUE(window.shows(words)) << words;
    // The end of the chat, where the buttons are, is in reach as it opens.
    for (const char* name : {"allow", "alwaysAllow", "deny", "option-Tea", "option-Coffee", "answer"})
        EXPECT_TRUE(window.reachable(window.named(name))) << name;
    // The approval names its file once, in what the change is.
    EXPECT_TRUE(window.named("permissionDetail")->property("text").toString().contains("Replace:"));
    window.shot("chat");

    window.click(window.named("allow"));
    ASSERT_TRUE(eventually([&] { return service.requestsOf("permission").size() == 1; }));
    EXPECT_EQ(service.requestsOf("permission")[0]["behavior"].toString(), "allow");
    EXPECT_FALSE(service.requestsOf("permission")[0]["always"].toBool());
    EXPECT_TRUE(window.shows("Allowed"));
    EXPECT_TRUE(window.gone("allow"));
    EXPECT_TRUE(window.gone("permissionDetail"));

    window.click(window.named("option-Coffee"));
    ASSERT_TRUE(eventually([&] { return service.requestsOf("answer").size() == 1; }));
    EXPECT_EQ(service.requestsOf("answer")[0]["answer"].toString(), "Coffee");
    EXPECT_TRUE(window.shows("You answered: Coffee"));
    EXPECT_TRUE(window.gone("option-Tea"));

    // A tool call opens to what it read.
    EXPECT_TRUE(window.gone("toolResult"));
    window.click(window.named("toolLine-Read"));
    EXPECT_TRUE(window.shows("int boil = 180;"));
    window.shot("chat-answered");
    EXPECT_TRUE(window.warnings.isEmpty()) << window.warnings.join('\n').toStdString();
}

TEST_F(ViewsTests, AnAnswerOfTheUsersOwnAndARefusal) {
    connect();
    Window window(&store);
    ASSERT_TRUE(window.window()) << window.warnings.join('\n').toStdString();
    window.click(window.named("chat-kettle"));
    window.click(window.named("deny"));
    ASSERT_TRUE(eventually([&] { return service.requestsOf("permission").size() == 1; }));
    EXPECT_EQ(service.requestsOf("permission")[0]["behavior"].toString(), "deny");
    EXPECT_TRUE(window.shows("Denied"));

    EXPECT_FALSE(window.named("answer")->property("enabled").toBool());
    window.click(window.named("ownAnswer"));
    window.type("water");
    window.click(window.named("answer"));
    ASSERT_TRUE(eventually([&] { return service.requestsOf("answer").size() == 1; }));
    EXPECT_EQ(service.requestsOf("answer")[0]["answer"].toString(), "water");
    EXPECT_TRUE(window.warnings.isEmpty()) << window.warnings.join('\n').toStdString();
}

TEST_F(ViewsTests, AMessageIsSentWithEnterAndARunningChatCanBeStopped) {
    connect();
    Window window(&store);
    ASSERT_TRUE(window.window()) << window.warnings.join('\n').toStdString();
    window.click(window.named("chat-notes"));
    EXPECT_TRUE(window.gone("stop"));
    window.click(window.named("message"));
    window.type("one");
    window.press(Qt::Key_Return, Qt::ShiftModifier);
    window.type("two");
    window.press(Qt::Key_Return);
    ASSERT_TRUE(eventually([&] { return service.requestsOf("send").size() == 1; }));
    EXPECT_EQ(service.requestsOf("send")[0]["text"].toString(), "one\ntwo");
    EXPECT_EQ(service.requestsOf("send")[0]["session"].toString(), "notes");
    EXPECT_EQ(window.named("message")->property("text").toString(), "");

    service.setState("notes", "running");
    EXPECT_TRUE(window.shows("Working"));
    window.click(window.named("stop"));
    ASSERT_TRUE(eventually([&] { return service.requestsOf("interrupt").size() == 1; }));

    // The reply as it is written, then the finished message in its place.
    service.delta("notes", "Tidying ");
    EXPECT_TRUE(window.shows("Tidying"));
    EXPECT_TRUE(window.gone("working"));
    window.shot("chat-streaming");
    service.event("notes", "claude", FakeService::assistant("Tidying is done."));
    service.setState("notes", "idle");
    EXPECT_TRUE(window.shows("Tidying is done."));
    EXPECT_TRUE(window.gone("stop"));
    EXPECT_TRUE(window.named("send"));
    EXPECT_TRUE(window.warnings.isEmpty()) << window.warnings.join('\n').toStdString();
}

TEST_F(ViewsTests, AChatsOptionsChangeOnTheService) {
    connect();
    Window window(&store);
    ASSERT_TRUE(window.window()) << window.warnings.join('\n').toStdString();
    window.click(window.named("chat-notes"));
    EXPECT_EQ(window.named("chatFolder")->property("text").toString(), "~/notes");
    window.click(window.named("model"));
    window.click(window.withText("Haiku"));
    ASSERT_TRUE(eventually([&] { return service.requestsOf("update").size() == 1; }));
    EXPECT_EQ(service.requestsOf("update")[0]["model"].toString(), "haiku");
    ASSERT_TRUE(eventually([&] { return store.selectedChat()["model"] == "haiku"; }));
    EXPECT_EQ(window.named("model")->property("currentText").toString(), "Haiku");
    // Only the efforts the chosen model takes are offered.
    EXPECT_EQ(window.named("effort")->property("count").toInt(), 2);

    window.click(window.named("chrome"));
    ASSERT_TRUE(eventually([&] { return service.requestsOf("update").size() == 2; }));
    EXPECT_TRUE(service.requestsOf("update")[1]["chrome"].toBool());
    EXPECT_TRUE(eventually([&] { return window.named("chrome")->property("checked").toBool(); }));
    EXPECT_TRUE(window.warnings.isEmpty()) << window.warnings.join('\n').toStdString();
}

TEST_F(ViewsTests, AReopenedLongChatHasItsEndInReach) {
    for (int n = 0; n < 350; ++n) {
        service.event("notes", "user", {{"text", QString("Question %1").arg(n)}});
        service.event("notes", "claude",
                      FakeService::assistant(QString("Answer %1\n\nwith a second paragraph\n\n```\ncode\n```").arg(n)));
    }
    service.event("notes", "permission",
                  {{"request_id", "r9"}, {"tool_name", "Bash"}, {"display_name", "Bash"},
                   {"description", "List the files"}, {"input", QJsonObject{{"command", "ls -la"}}},
                   {"can_always", false}});
    connect();
    Window window(&store);
    ASSERT_TRUE(window.window()) << window.warnings.join('\n').toStdString();
    window.click(window.named("chat-notes"));
    ASSERT_TRUE(eventually([&] { return store.transcript("notes")->loaded(); }));
    EXPECT_EQ(store.transcript("notes")->count(), 300);
    QQuickItem* allow = window.named("allow", 10);
    ASSERT_TRUE(allow);
    EXPECT_TRUE(eventually([&] { return window.reachable(allow); }, 10));
    EXPECT_TRUE(window.shows("List the files"));
    EXPECT_TRUE(window.gone("alwaysAllow"));
    window.shot("chat-long");
    window.click(allow);
    ASSERT_TRUE(eventually([&] { return service.requestsOf("permission").size() == 1; }));

    // The earlier rows come on a click at the top, and the view stays where it was.
    QQuickItem* transcript = window.named("transcript");
    transcript->setProperty("contentY", 0);
    window.settle();
    window.click(window.named("earlier"));
    EXPECT_TRUE(eventually([&] { return store.transcript("notes")->count() == 600; }));
    EXPECT_TRUE(eventually([&] { return transcript->property("contentY").toReal() > 1000; }, 10));
    EXPECT_TRUE(window.warnings.isEmpty()) << window.warnings.join('\n').toStdString();
}

TEST_F(ViewsTests, AChatIsDeletedOnlyAfterAYes) {
    connect();
    Window window(&store);
    ASSERT_TRUE(window.window()) << window.warnings.join('\n').toStdString();
    window.click(window.named("chat-kettle"));
    window.click(window.named("chat-notes"), Qt::RightButton);
    EXPECT_TRUE(window.shows("Stop Claude Code"));
    window.click(window.withText("Delete Chat"));
    EXPECT_TRUE(window.shows("Delete this chat?"));
    EXPECT_TRUE(window.shows("Tidy the notes is removed from Harness. Claude Code keeps its own copy of the conversation."));
    window.shot("delete");
    EXPECT_EQ(service.requestsOf("delete").size(), 0);
    window.click(window.withText("Delete"));
    ASSERT_TRUE(eventually([&] { return service.requestsOf("delete").size() == 1; }));
    EXPECT_EQ(service.requestsOf("delete")[0]["session"].toString(), "notes");
    EXPECT_TRUE(window.gone("chat-notes"));
    // The chat on screen stays.
    EXPECT_EQ(store.selected(), "kettle");

    window.click(window.named("chat-kettle"), Qt::RightButton);
    window.click(window.withText("Delete Chat"));
    window.click(window.withText("Delete"));
    ASSERT_TRUE(eventually([&] { return service.requestsOf("delete").size() == 2; }));
    // With its chat gone, the window is back on the new chat form.
    EXPECT_TRUE(window.named("folder"));
    EXPECT_TRUE(window.gone("transcript"));
    EXPECT_TRUE(window.warnings.isEmpty()) << window.warnings.join('\n').toStdString();
}

TEST_F(ViewsTests, TheWindowSaysWhenTheServiceIsGoneAndWhenARequestFails) {
    Window window(&store);
    ASSERT_TRUE(window.window()) << window.warnings.join('\n').toStdString();
    EXPECT_EQ(window.named("link")->property("text").toString(), "Connecting to the Harness service");
    connect();
    EXPECT_TRUE(window.gone("link"));

    service.refused["usage"] = "The limits could not be read.";
    window.click(window.named("limits"));
    EXPECT_TRUE(window.shows("The limits could not be read."));
    window.shot("failure");
    window.click(window.withText("OK"));
    EXPECT_TRUE(eventually([&] { return store.failure().isEmpty(); }));
    EXPECT_TRUE(service.requestsOf("usage").last()["force"].toBool());

    store.setRetryInterval(60000);
    service.drop();
    ASSERT_TRUE(eventually([&] { return !store.connected(); }));
    EXPECT_EQ(window.named("link")->property("text").toString(),
              "No connection to the Harness service: The connection to the Harness service "
              "closed. Trying again.");
    window.shot("no-connection");
    EXPECT_TRUE(window.warnings.isEmpty()) << window.warnings.join('\n').toStdString();
}

TEST_F(ViewsTests, ANarrowWindowKeepsItsButtonsInReach) {
    connect();
    Window window(&store, {640, 420});
    ASSERT_TRUE(window.window()) << window.warnings.join('\n').toStdString();
    window.click(window.named("chat-kettle"));
    for (const char* name : {"message", "stop", "model", "effort", "mode", "chrome", "newChat", "limits"})
        EXPECT_TRUE(window.reachable(window.named(name))) << name;
    window.shot("chat-narrow");
    EXPECT_TRUE(window.warnings.isEmpty()) << window.warnings.join('\n').toStdString();
}

}  // namespace
