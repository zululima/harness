#include <gtest/gtest.h>

#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QSignalSpy>
#include <QTemporaryDir>

#include "eventually.h"
#include "fake_service.h"
#include "harness/models/store.h"

namespace {

using namespace harness::models;
using harness::test::eventually;
using harness::test::FakeService;

const qint64 noon = 1796126400000;  // 2026-12-01 12:00 UTC

// A store on the fake service, with two chats.
struct StoreTests : testing::Test {
    FakeService service;
    Store store{[this] { return service.found(); }};

    StoreTests() {
        service.addSession("older", "Tidy the notes", "/home/sam/notes", noon - 3600000);
        service.addSession("newer", "", "/home/sam/Projects/kettle", noon, "running");
        store.setRetryInterval(20);
    }

    void connect() {
        store.start();
        ASSERT_TRUE(eventually([&] { return store.connected(); }));
    }

    QString title(int row) { return store.chats()->data(store.chats()->index(row), ChatList::Title).toString(); }
};

TEST_F(StoreTests, TheHelloFillsTheChatsModelsLimitsAndHome) {
    EXPECT_EQ(store.linkText(), "Connecting to the Harness service");
    connect();
    EXPECT_EQ(service.authorizations, QStringList{"Bearer token-of-the-test"});
    EXPECT_EQ(store.linkText(), "");
    EXPECT_EQ(store.home(), "/home/sam");
    ASSERT_EQ(store.chats()->count(), 2);
    // The chat changed last comes first, and one with no title yet is a new chat.
    EXPECT_EQ(title(0), "New chat");
    EXPECT_EQ(title(1), "Tidy the notes");
    EXPECT_EQ(store.chats()->data(store.chats()->index(0), ChatList::Folder).toString(), "kettle");
    EXPECT_EQ(store.chats()->data(store.chats()->index(0), ChatList::State).toString(), "running");
    // The entry named default is the app's own first choice, so it is left out.
    ASSERT_EQ(store.models().size(), 2);
    EXPECT_EQ(store.models()[0].toMap()["name"].toString(), "Opus");
    EXPECT_EQ(store.models()[1].toMap()["efforts"].toStringList(), QStringList{"low"});
    ASSERT_EQ(store.limits().size(), 2);
    EXPECT_EQ(store.limits()[1].toMap()["label"].toString(), "Fable");
    EXPECT_EQ(store.limits()[1].toMap()["percent"].toInt(), 44);
    EXPECT_TRUE(store.limitsCaption().startsWith("Weekly limits, reset "));
    EXPECT_EQ(store.recentFolders(), (QStringList{"/home/sam/Projects/kettle", "/home/sam/notes"}));
    EXPECT_EQ(store.shortFolder("/home/sam/Projects/kettle"), "~/Projects/kettle");
    EXPECT_EQ(store.shortFolder("/home/sam"), "~");
    EXPECT_EQ(store.shortFolder("/home/samuel"), "/home/samuel");
    // The hello is followed by a read of the limits that does not force a new one.
    ASSERT_TRUE(eventually([&] { return service.requestsOf("usage").size() == 1; }));
    EXPECT_FALSE(service.requestsOf("usage")[0]["force"].toBool());
}

TEST_F(StoreTests, AWrongTokenIsNoConnection) {
    Store other([this] {
        Found found = service.found();
        found.endpoint->token = "another";
        return found;
    });
    other.setRetryInterval(20);
    other.start();
    ASSERT_TRUE(eventually([&] { return service.authorizations.size() >= 2; }));
    EXPECT_FALSE(other.connected());
    EXPECT_TRUE(other.linkText().startsWith("No connection to the Harness service: "));
    EXPECT_TRUE(other.linkText().endsWith(" Trying again."));
}

TEST_F(StoreTests, WithNoServiceItSaysSoAndTriesAgain) {
    int asked = 0;
    Store alone([&] {
        ++asked;
        return Found{.endpoint = std::nullopt,
                     .error = "The service has not started on this computer."};
    });
    alone.setRetryInterval(20);
    alone.start();
    EXPECT_EQ(alone.linkText(),
              "No connection to the Harness service: The service has not started on this "
              "computer. Trying again.");
    EXPECT_TRUE(eventually([&] { return asked >= 3; }));
    alone.send("older", "hello");
    EXPECT_EQ(alone.failure(), "Harness is not connected to its service.");
}

TEST_F(StoreTests, AChatReadsItsHistoryAndThenEachEvent) {
    service.event("older", "user", {{"text", "hi"}});
    service.event("older", "claude", FakeService::assistant("Hello."));
    connect();
    Transcript* transcript = store.transcript("older");
    EXPECT_FALSE(transcript->loaded());
    ASSERT_TRUE(eventually([&] { return transcript->loaded(); }));
    EXPECT_EQ(transcript->count(), 2);
    EXPECT_EQ(store.transcript("older"), transcript);

    service.delta("older", "On");
    ASSERT_TRUE(eventually([&] { return transcript->live() == "On"; }));
    EXPECT_EQ(transcript->liveBlocks().size(), 1);
    service.event("older", "claude", FakeService::assistant("On it."));
    ASSERT_TRUE(eventually([&] { return transcript->count() == 3; }));
    EXPECT_EQ(transcript->live(), "");
    // A chat that is not open holds nothing.
    service.event("newer", "user", {{"text", "unseen"}});
    EXPECT_EQ(store.transcript("nobody")->count(), 0);
}

TEST_F(StoreTests, AfterAReconnectAnOpenChatReadsWhatItMissed) {
    service.event("older", "user", {{"text", "hi"}});
    connect();
    Transcript* transcript = store.transcript("older");
    ASSERT_TRUE(eventually([&] { return transcript->count() == 1; }));

    service.drop();
    ASSERT_TRUE(eventually([&] { return !store.connected(); }));
    EXPECT_EQ(store.linkText(),
              "No connection to the Harness service: The connection to the Harness service "
              "closed. Trying again.");
    // Said while the app was away.
    service.event("older", "claude", FakeService::assistant("Still here."));
    service.addSession("third", "Made meanwhile", "/tmp", noon + 5000);
    ASSERT_TRUE(eventually([&] { return store.connected(); }));
    ASSERT_TRUE(eventually([&] { return transcript->count() == 2; }));
    EXPECT_EQ(store.chats()->count(), 3);
    const auto histories = service.requestsOf("history");
    ASSERT_EQ(histories.size(), 2);
    EXPECT_EQ(histories[1]["after"].toInt(), 1);
}

TEST_F(StoreTests, ANewChatIsMadeShownAndGivenItsFirstMessage) {
    connect();
    store.create("/home/sam/notes", "haiku", "low", "manual", true, "Hello there");
    ASSERT_TRUE(eventually([&] { return service.requestsOf("send").size() == 1; }));
    const QJsonObject made = service.requestsOf("create")[0];
    EXPECT_EQ(made["cwd"].toString(), "/home/sam/notes");
    EXPECT_EQ(made["model"].toString(), "haiku");
    EXPECT_EQ(made["effort"].toString(), "low");
    EXPECT_EQ(made["mode"].toString(), "manual");
    EXPECT_TRUE(made["chrome"].toBool());
    EXPECT_EQ(store.selected(), "made1");
    EXPECT_EQ(store.chats()->count(), 3);
    EXPECT_EQ(store.selectedChat()["model"].toString(), "haiku");
    EXPECT_EQ(service.requestsOf("send")[0]["text"].toString(), "Hello there");
    Transcript* transcript = store.transcript("made1");
    ASSERT_TRUE(eventually([&] { return transcript->count() == 1; }));
}

TEST_F(StoreTests, AnApprovalAndAnAnswerGoToTheService) {
    service.event("older", "permission",
                  {{"request_id", "r1"}, {"tool_name", "Bash"}, {"display_name", "Bash"},
                   {"description", "List the files"}, {"input", QJsonObject{{"command", "ls"}}},
                   {"can_always", true}});
    service.event("older", "question",
                  {{"ask_id", "a1"}, {"question", "Tea or coffee?"},
                   {"options", QJsonArray{"Tea", "Coffee"}}});
    connect();
    Transcript* transcript = store.transcript("older");
    ASSERT_TRUE(eventually([&] { return transcript->count() == 2; }));

    store.decide("older", "r1", true, true);
    store.answer("older", "a1", "Coffee");
    ASSERT_TRUE(eventually([&] { return transcript->rows()[1].question.answer.has_value(); }));
    const QJsonObject permission = service.requestsOf("permission")[0];
    EXPECT_EQ(permission["behavior"].toString(), "allow");
    EXPECT_TRUE(permission["always"].toBool());
    EXPECT_EQ(permission["request_id"].toString(), "r1");
    EXPECT_EQ(transcript->rows()[0].permission.answer, QString("always"));
    EXPECT_EQ(transcript->rows()[1].question.answer, QString("Coffee"));

    store.decide("older", "r2", false);
    ASSERT_TRUE(eventually([&] { return service.requestsOf("permission").size() == 2; }));
    EXPECT_EQ(service.requestsOf("permission")[1]["behavior"].toString(), "deny");
}

TEST_F(StoreTests, AChangedChatMovesToTheTopAndADeletedOneGoes) {
    connect();
    store.setSelected("older");
    QSignalSpy selected(&store, &Store::selectedChanged);
    service.setState("older", "waiting");
    ASSERT_TRUE(eventually([&] { return title(0) == "Tidy the notes"; }));
    EXPECT_EQ(store.selectedChat()["state"].toString(), "waiting");
    // The move leaves the chat on screen.
    EXPECT_EQ(selected.count(), 0);
    EXPECT_EQ(store.selected(), "older");

    store.update("older", {{"model", "opus"}, {"chrome", true}});
    ASSERT_TRUE(eventually([&] { return store.selectedChat()["model"].toString() == "opus"; }));
    EXPECT_TRUE(store.selectedChat()["chrome"].toBool());

    store.interrupt("older");
    store.stopClaude("older");
    store.remove("older");
    ASSERT_TRUE(eventually([&] { return store.chats()->count() == 1; }));
    EXPECT_EQ(store.selected(), "");
    EXPECT_EQ(service.requestsOf("interrupt").size(), 1);
    EXPECT_EQ(service.requestsOf("stop").size(), 1);
    EXPECT_EQ(service.requestsOf("delete")[0]["session"].toString(), "older");
}

TEST_F(StoreTests, ARefusedRequestIsShownOnce) {
    service.refused["send"] = "That chat is gone.";
    service.refused["stop"] = "";
    connect();
    store.send("older", "hello");
    ASSERT_TRUE(eventually([&] { return !store.failure().isEmpty(); }));
    EXPECT_EQ(store.failure(), "That chat is gone.");
    store.setFailure("");
    store.stopClaude("older");
    ASSERT_TRUE(eventually([&] { return !store.failure().isEmpty(); }));
    EXPECT_EQ(store.failure(), "The Harness service refused stop.");
}

TEST_F(StoreTests, AClickOnTheLimitsReadsThemAgain) {
    connect();
    ASSERT_TRUE(eventually([&] { return service.requestsOf("usage").size() == 1; }));
    QJsonArray limits = service.usage["limits"].toArray();
    QJsonObject all = limits[0].toObject();
    all["percent"] = 61;
    limits[0] = all;
    service.usage["limits"] = limits;
    store.refreshUsage();
    ASSERT_TRUE(eventually([&] { return store.limits()[0].toMap()["percent"].toInt() == 61; }));
    EXPECT_TRUE(service.requestsOf("usage")[1]["force"].toBool());
    // The service also sends new limits by itself.
    all["percent"] = 62;
    limits[0] = all;
    service.usage["limits"] = limits;
    service.push({{"usage", service.usage}});
    EXPECT_TRUE(eventually([&] { return store.limits()[0].toMap()["percent"].toInt() == 62; }));
}

TEST(StoreChoices, TheChoicesOfANewChatAreKept) {
    QTemporaryDir folder;
    const QString file = QDir(folder.path()).filePath("app.conf");
    {
        Store store([] { return Found{}; }, std::make_unique<QSettings>(file, QSettings::IniFormat));
        EXPECT_EQ(store.choice("model").toString(), "");
        store.setChoice("model", "haiku");
        store.setChoice("chrome", true);
    }
    Store store([] { return Found{}; }, std::make_unique<QSettings>(file, QSettings::IniFormat));
    EXPECT_EQ(store.choice("model").toString(), "haiku");
    EXPECT_EQ(store.choice("chrome").toString(), "true");
}

TEST(StoreTexts, HowLongAgoAChatChanged) {
    const QDateTime now(QDate(2026, 12, 20), QTime(12, 0));
    EXPECT_EQ(Store::ago(now.addSecs(-20), now), "just now");
    EXPECT_EQ(Store::ago(now.addSecs(-5 * 60), now), "5 min ago");
    EXPECT_EQ(Store::ago(now.addSecs(-3 * 3600), now), "3 h ago");
    EXPECT_EQ(Store::ago(now.addSecs(-30 * 3600), now), "yesterday");
    EXPECT_EQ(Store::ago(now.addDays(-4), now), "4 days ago");
    EXPECT_EQ(Store::ago(now.addDays(-40), now), QLocale().toString(QDate(2026, 11, 10), QLocale::ShortFormat));
}

TEST(DaemonTests, TheServiceIsFoundThroughItsDaemonFile) {
    QTemporaryDir folder;
    EXPECT_EQ(findService(folder.path()).error, "The service has not started on this computer.");
    QFile file(QDir(folder.path()).filePath("daemon.json"));
    ASSERT_TRUE(file.open(QIODevice::WriteOnly));
    file.write(R"({"port":47615,"token":"abc","pid":1,"version":"0.1.0"})");
    file.close();
    const Found found = findService(folder.path());
    ASSERT_TRUE(found.endpoint.has_value());
    EXPECT_EQ(found.endpoint->url, QUrl("ws://127.0.0.1:47615/ws"));
    EXPECT_EQ(found.endpoint->token, "abc");

    qputenv("HARNESS_DATA_DIR", "/tmp/harness-test");
    EXPECT_EQ(dataFolder(), "/tmp/harness-test");
    qunsetenv("HARNESS_DATA_DIR");
    qputenv("XDG_DATA_HOME", "/tmp/data");
    EXPECT_EQ(dataFolder(), "/tmp/data/harness");
    qunsetenv("XDG_DATA_HOME");
    EXPECT_EQ(dataFolder(), QDir::homePath() + "/.local/share/harness");
}

}  // namespace
