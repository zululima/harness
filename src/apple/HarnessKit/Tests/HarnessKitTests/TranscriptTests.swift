import Foundation
import Testing
@testable import HarnessKit

@MainActor
struct TranscriptTests {
    private func event(_ seq: Int, _ kind: String, _ body: String) -> Event {
        Event(JSON.parse("{\"seq\":\(seq),\"kind\":\"\(kind)\",\"body\":\(body)}")!)!
    }

    @Test func aToolCallGetsItsResultAndItsApproval() {
        let transcript = Transcript()
        transcript.apply(event(1, "user", #"{"text":"make a file"}"#))
        transcript.apply(event(2, "claude", #"{"type":"assistant","parent_tool_use_id":null,"message":{"content":[{"type":"tool_use","id":"t1","name":"Write","input":{"file_path":"/tmp/a.txt","content":"a"}}]}}"#))
        transcript.apply(event(3, "permission", #"{"request_id":"r1","tool_name":"Write","display_name":"Write","description":"","input":{"file_path":"/tmp/a.txt","content":"a"},"can_always":true}"#))
        transcript.apply(event(4, "permission_answer", #"{"request_id":"r1","behavior":"allow"}"#))
        transcript.apply(event(5, "claude", #"{"type":"user","parent_tool_use_id":null,"message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"File created","is_error":false}]}}"#))
        transcript.apply(event(6, "claude", #"{"type":"assistant","parent_tool_use_id":null,"message":{"content":[{"type":"text","text":"Done."}]}}"#))

        #expect(transcript.rows.count == 4)
        #expect(transcript.rows[0].kind == .user("make a file"))
        #expect(transcript.rows[1].kind == .tool(ToolCall(name: "Write", detail: "/tmp/a.txt\n\na", result: "File created", failed: false)))
        guard case .permission(let ask) = transcript.rows[2].kind else {
            Issue.record("row 2 is no approval")
            return
        }
        #expect(ask.answer == "allow")
        #expect(ask.detail == "/tmp/a.txt\n\na")
    }

    @Test func anEventSeenTwiceIsShownOnce() {
        let transcript = Transcript()
        transcript.apply(event(1, "user", #"{"text":"hi"}"#))
        transcript.apply(event(1, "user", #"{"text":"hi"}"#))
        #expect(transcript.rows.count == 1)
    }

    @Test func liveTextEndsWhenTheMessageArrives() {
        let transcript = Transcript()
        transcript.delta(JSON.parse(#"{"type":"stream_event","parent_tool_use_id":null,"event":{"type":"content_block_start","content_block":{"type":"text"}}}"#)!)
        transcript.delta(JSON.parse(#"{"type":"stream_event","parent_tool_use_id":null,"event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hel"}}}"#)!)
        #expect(transcript.live == "Hel")
        transcript.apply(event(1, "claude", #"{"type":"assistant","parent_tool_use_id":null,"message":{"content":[{"type":"text","text":"Hello"}]}}"#))
        #expect(transcript.live.isEmpty)
        #expect(transcript.rows.count == 1)
    }

    @Test func aStoppedTurnShowsOneNotice() {
        let transcript = Transcript()
        transcript.apply(event(1, "claude", #"{"type":"user","parent_tool_use_id":null,"message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#))
        transcript.apply(event(2, "claude", #"{"type":"result","subtype":"error_during_execution","is_error":true,"terminal_reason":"aborted_streaming"}"#))
        #expect(transcript.rows.map(\.kind) == [.notice("Stopped.")])
    }

    @Test func laterDeltasAreDrawnTogetherAndNotAfterTheMessage() async throws {
        let delta = { (text: String) in
            JSON.parse(#"{"type":"stream_event","parent_tool_use_id":null,"event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"\#(text)"}}}"#)!
        }
        let transcript = Transcript()
        transcript.delta(delta("a"))
        transcript.delta(delta("b"))
        transcript.delta(delta("c"))
        #expect(transcript.live == "a")
        try await Task.sleep(for: .milliseconds(300))
        #expect(transcript.live == "abc")
        transcript.delta(delta("d"))
        transcript.apply(event(1, "claude", #"{"type":"assistant","parent_tool_use_id":null,"message":{"content":[{"type":"text","text":"abcd"}]}}"#))
        try await Task.sleep(for: .milliseconds(300))
        #expect(transcript.live.isEmpty)
    }

    @Test func theQuestionToolShowsOnlyItsCard() {
        let transcript = Transcript()
        transcript.apply(event(1, "claude", #"{"type":"assistant","parent_tool_use_id":null,"message":{"content":[{"type":"tool_use","id":"t9","name":"mcp__harness__ask","input":{"question":"Tea?"}}]}}"#))
        transcript.apply(event(2, "question", #"{"ask_id":"a1","question":"Tea?","options":["Yes","No"]}"#))
        transcript.apply(event(3, "question_answer", #"{"ask_id":"a1","answer":"Yes"}"#))
        #expect(transcript.rows.count == 1)
        #expect(transcript.rows[0].kind == .question(QuestionAsk(askID: "a1", question: "Tea?", options: ["Yes", "No"], answer: "Yes")))
    }

    @Test func markdownSplitsCodeHeadingsAndTables() {
        let blocks = Markdown.parse("# Title\nSome **bold** text\n- one\n\n```sh\nls -la\n```\n| a | b |\n| 1 | 2 |")
        #expect(blocks.count == 4)
        #expect(blocks[2] == .code("ls -la"))
        #expect(blocks[3] == .code("| a | b |\n| 1 | 2 |"))
    }

    @Test func limitsAreNamedByTheirModel() {
        let usage = Usage(JSON.parse(#"{"at":1797754708224,"limits":[{"kind":"weekly_all","percent":56,"resets_at":"2026-12-25T05:00:00+00:00","scope":null},{"kind":"weekly_scoped","percent":44,"resets_at":"2026-12-25T05:00:00+00:00","scope":{"model":{"display_name":"Fable"}}}]}"#)!)
        #expect(usage?.limits.map(\.label) == ["All models", "Fable"])
        #expect(usage?.limits.first?.resets != nil)
    }
}
