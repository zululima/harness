#include <gtest/gtest.h>

#include <QJsonDocument>
#include <QSignalSpy>

#include "eventually.h"
#include "harness/models/store.h"
#include "harness/models/transcript.h"

namespace {

using namespace harness::models;
using harness::test::eventually;

QJsonObject json(const char* text) {
    return QJsonDocument::fromJson(text).object();
}

Event event(qint64 seq, const QString& kind, const char* body) {
    return {seq, kind, json(body)};
}

QJsonObject textDelta(const QString& text) {
    return {{"type", "stream_event"},
            {"parent_tool_use_id", QJsonValue()},
            {"event", QJsonObject{{"type", "content_block_delta"},
                                  {"delta", QJsonObject{{"type", "text_delta"}, {"text", text}}}}}};
}

QVariantMap entry(const Transcript& transcript, int row) {
    return transcript.data(transcript.index(row), Transcript::Entry).toMap();
}

TEST(TranscriptTests, AToolCallGetsItsResultAndItsApproval) {
    Transcript transcript;
    transcript.apply(event(1, "user", R"({"text":"make a file"})"));
    transcript.apply(event(2, "claude", R"({"type":"assistant","parent_tool_use_id":null,"message":{"content":[{"type":"tool_use","id":"t1","name":"Write","input":{"file_path":"/tmp/a.txt","content":"a"}}]}})"));
    transcript.apply(event(3, "permission", R"({"request_id":"r1","tool_name":"Write","display_name":"Write","description":"","input":{"file_path":"/tmp/a.txt","content":"a"},"can_always":true})"));
    transcript.apply(event(4, "permission_answer", R"({"request_id":"r1","behavior":"allow"})"));
    transcript.apply(event(5, "claude", R"({"type":"user","parent_tool_use_id":null,"message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"File created","is_error":false}]}})"));
    transcript.apply(event(6, "claude", R"({"type":"assistant","parent_tool_use_id":null,"message":{"content":[{"type":"text","text":"Done."}]}})"));

    const auto& rows = transcript.rows();
    ASSERT_EQ(rows.size(), 4u);
    EXPECT_EQ(rows[0].kind, Row::Kind::User);
    EXPECT_EQ(rows[0].text, "make a file");
    EXPECT_EQ(rows[1].tool, (ToolCall{"Write", "/tmp/a.txt\n\na", QString("File created"), false}));
    ASSERT_EQ(rows[2].kind, Row::Kind::Permission);
    EXPECT_EQ(rows[2].permission.answer, QString("allow"));
    EXPECT_EQ(rows[2].permission.detail, "/tmp/a.txt\n\na");
    EXPECT_EQ(rows[3].blocks, (QList<Block>{{Block::Kind::Text, "Done."}}));

    // What the views read of them.
    EXPECT_EQ(transcript.count(), 4);
    EXPECT_EQ(entry(transcript, 1)["summary"].toString(), "/tmp/a.txt");
    EXPECT_TRUE(entry(transcript, 1)["finished"].toBool());
    EXPECT_EQ(entry(transcript, 2)["outcome"].toString(), "Allowed");
    EXPECT_EQ(entry(transcript, 2)["note"].toString(), "");
}

TEST(TranscriptTests, AnEventSeenTwiceIsShownOnce) {
    Transcript transcript;
    transcript.apply(event(1, "user", R"({"text":"hi"})"));
    transcript.apply(event(1, "user", R"({"text":"hi"})"));
    EXPECT_EQ(transcript.rows().size(), 1u);
}

TEST(TranscriptTests, LiveTextEndsWhenTheMessageArrives) {
    Transcript transcript;
    transcript.delta(json(R"({"type":"stream_event","parent_tool_use_id":null,"event":{"type":"content_block_start","content_block":{"type":"text"}}})"));
    transcript.delta(textDelta("Hel"));
    EXPECT_EQ(transcript.live(), "Hel");
    transcript.apply(event(1, "claude", R"({"type":"assistant","parent_tool_use_id":null,"message":{"content":[{"type":"text","text":"Hello"}]}})"));
    EXPECT_TRUE(transcript.live().isEmpty());
    EXPECT_EQ(transcript.rows().size(), 1u);
}

TEST(TranscriptTests, AStoppedTurnShowsOneNotice) {
    Transcript transcript;
    transcript.apply(event(1, "claude", R"({"type":"user","parent_tool_use_id":null,"message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}})"));
    transcript.apply(event(2, "claude", R"({"type":"result","subtype":"error_during_execution","is_error":true,"terminal_reason":"aborted_streaming"})"));
    ASSERT_EQ(transcript.rows().size(), 1u);
    EXPECT_EQ(transcript.rows()[0].kind, Row::Kind::Notice);
    EXPECT_EQ(transcript.rows()[0].text, "Stopped.");
}

TEST(TranscriptTests, LaterDeltasAreDrawnTogetherAndNotAfterTheMessage) {
    Transcript transcript;
    QSignalSpy drawn(&transcript, &Transcript::liveChanged);
    transcript.delta(textDelta("a"));
    transcript.delta(textDelta("b"));
    transcript.delta(textDelta("c"));
    EXPECT_EQ(transcript.live(), "a");
    EXPECT_TRUE(eventually([&] { return transcript.live() == "abc"; }));
    EXPECT_EQ(drawn.count(), 2);
    transcript.delta(textDelta("d"));
    transcript.apply(event(1, "claude", R"({"type":"assistant","parent_tool_use_id":null,"message":{"content":[{"type":"text","text":"abcd"}]}})"));
    EXPECT_FALSE(eventually([&] { return !transcript.live().isEmpty(); }, 1));
}

TEST(TranscriptTests, TheQuestionToolShowsOnlyItsCard) {
    Transcript transcript;
    transcript.apply(event(1, "claude", R"({"type":"assistant","parent_tool_use_id":null,"message":{"content":[{"type":"tool_use","id":"t9","name":"mcp__harness__ask","input":{"question":"Tea?"}}]}})"));
    transcript.apply(event(2, "question", R"({"ask_id":"a1","question":"Tea?","options":["Yes","No"]})"));
    transcript.apply(event(3, "question_answer", R"({"ask_id":"a1","answer":"Yes"})"));
    ASSERT_EQ(transcript.rows().size(), 1u);
    EXPECT_EQ(transcript.rows()[0].question,
              (QuestionAsk{"a1", "Tea?", {"Yes", "No"}, QString("Yes"), false}));
    EXPECT_EQ(entry(transcript, 0)["outcome"].toString(), "You answered: Yes");
}

TEST(TranscriptTests, MarkdownSplitsCodeHeadingsAndTables) {
    const QList<Block> blocks = parseMarkdown(
        "# Title\nSome **bold** text\n- one\n\n```sh\nls -la\n```\n| a | b |\n| 1 | 2 |");
    ASSERT_EQ(blocks.size(), 4);
    EXPECT_EQ(blocks[0], (Block{Block::Kind::Heading, "Title"}));
    EXPECT_EQ(blocks[2], (Block{Block::Kind::Code, "ls -la"}));
    EXPECT_EQ(blocks[3], (Block{Block::Kind::Code, "| a | b |\n| 1 | 2 |"}));
}

TEST(TranscriptTests, LimitsAreNamedByTheirModel) {
    const QList<UsageLimit> limits = usageLimits(json(R"({"at":1797754708224,"limits":[{"kind":"weekly_all","percent":56,"resets_at":"2026-12-25T05:00:00+00:00","scope":null},{"kind":"weekly_scoped","percent":44,"resets_at":"2026-12-25T05:00:00+00:00","scope":{"model":{"display_name":"Fable"}}}]})"));
    ASSERT_EQ(limits.size(), 2);
    EXPECT_EQ(limits[0].label, "All models");
    EXPECT_EQ(limits[1].label, "Fable");
    EXPECT_EQ(limits[1].percent, 44);
    EXPECT_TRUE(limits[0].resets.isValid());
    EXPECT_EQ(Store::limitsCaption(limits, QLocale(QLocale::English, QLocale::UnitedKingdom)),
              "Weekly limits, reset " +
                  QLocale(QLocale::English, QLocale::UnitedKingdom)
                      .toString(limits[0].resets.toLocalTime(), "dddd HH:mm"));
}

TEST(TranscriptTests, InlineTextKeepsMarkupOutAndLinksOnlyWebPages) {
    EXPECT_EQ(inlineHtml("a **b** `c<d>` <i>"),
              "a <b>b</b> <code>c&lt;d&gt;</code> &lt;i&gt;");
    EXPECT_EQ(inlineHtml("see [the page](https://example.com/a?b=1&c=2)."),
              "see <a href=\"https://example.com/a?b=1&amp;c=2\">the page</a>.");
    EXPECT_FALSE(inlineHtml("[x](javascript:alert(1)) [y](file:///etc/passwd)").contains("<a "));
    EXPECT_EQ(inlineHtml("one\n  two"), "one<br>&nbsp;&nbsp;two");
}

TEST(TranscriptTests, AnApprovalNoteThatRepeatsThePathIsLeftOut) {
    Transcript transcript;
    transcript.apply(event(1, "permission", R"({"request_id":"r1","tool_name":"Write","display_name":"Write","description":"/tmp/a.txt","input":{"file_path":"/tmp/a.txt","content":"a"},"can_always":false})"));
    transcript.apply(event(2, "permission", R"({"request_id":"r2","tool_name":"Bash","display_name":"Bash","description":"List the files","input":{"command":"ls"},"can_always":true})"));
    EXPECT_EQ(entry(transcript, 0)["note"].toString(), "");
    EXPECT_EQ(entry(transcript, 1)["note"].toString(), "List the files");
    EXPECT_FALSE(entry(transcript, 0)["answered"].toBool());
}

TEST(TranscriptTests, WhatASubagentSaysStaysOut) {
    Transcript transcript;
    transcript.apply(event(1, "claude", R"({"type":"assistant","parent_tool_use_id":"t1","message":{"content":[{"type":"text","text":"inside"}]}})"));
    EXPECT_TRUE(transcript.rows().empty());
}

TEST(TranscriptTests, AReopenedLongChatShowsItsEndAndEarlierRowsOnAsk) {
    QList<Event> history;
    for (int seq = 1; seq <= 700; ++seq)
        history.append({seq, "user", {{"text", QString("message %1").arg(seq)}}});
    Transcript transcript;
    QSignalSpy inserted(&transcript, &Transcript::rowsInserted);
    transcript.load(history);
    EXPECT_TRUE(transcript.loaded());
    EXPECT_EQ(inserted.count(), 0);
    EXPECT_EQ(transcript.count(), 300);
    EXPECT_TRUE(transcript.hasEarlier());
    EXPECT_EQ(entry(transcript, 299)["text"].toString(), "message 700");
    transcript.showEarlier();
    EXPECT_EQ(transcript.count(), 600);
    transcript.showEarlier();
    EXPECT_EQ(transcript.count(), 700);
    EXPECT_FALSE(transcript.hasEarlier());
    EXPECT_EQ(entry(transcript, 0)["text"].toString(), "message 1");

    // An event that arrives later is one more row at the end.
    transcript.apply({701, "user", {{"text", "the newest"}}});
    EXPECT_EQ(inserted.count(), 3);
    EXPECT_EQ(entry(transcript, 700)["text"].toString(), "the newest");
}

TEST(TranscriptTests, AToolIsDescribedByWhatItWorksOn) {
    EXPECT_EQ(Transcript::describe("mcp__claude-in-chrome__read_page", {{"url", "https://example.com"}}),
              (ToolCall{"claude-in-chrome: read_page", "https://example.com", std::nullopt, false}));
    EXPECT_EQ(Transcript::describe("Edit", {{"file_path", "/a"}, {"old_string", "x"}, {"new_string", "y"}}).detail,
              "/a\n\nReplace:\nx\n\nWith:\ny");
    EXPECT_EQ(Transcript::describe("Odd", {{"n", 1}}).detail, R"({"n":1})");
}

}  // namespace
