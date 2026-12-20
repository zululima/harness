import Foundation
import Observation

public struct ToolCall: Sendable, Equatable {
    public var name: String
    public var detail: String
    public var result: String?
    public var failed = false
}

public struct PermissionAsk: Sendable, Equatable {
    public var requestID: String
    public var tool: String
    public var detail: String
    public var note: String
    public var canAlways: Bool
    /// allow, always, deny or cancelled once it is answered.
    public var answer: String?
}

public struct QuestionAsk: Sendable, Equatable {
    public var askID: String
    public var question: String
    public var options: [String]
    public var answer: String?
    public var cancelled = false
}

public struct Row: Identifiable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case user(String)
        case assistant([Block])
        case tool(ToolCall)
        case permission(PermissionAsk)
        case question(QuestionAsk)
        case notice(String)
    }

    public var id: String
    public var kind: Kind
}

/// One chat as the app shows it, built from the service's stored events and its live deltas.
@MainActor
@Observable
public final class Transcript {
    public private(set) var rows: [Row] = []
    /// The text of the reply being written, until its finished message arrives.
    public private(set) var live = ""
    public private(set) var thinking = false
    public internal(set) var loaded = false

    // Laying out a long text at every delta left the window about a minute behind a
    // 400-line reply, so deltas gather here and `live` takes them a few times a second.
    @ObservationIgnored private var written = ""
    @ObservationIgnored private var redraw: Task<Void, Never>?

    var lastSeq = 0
    var pending: [Event] = []
    private var index: [String: Int] = [:]

    public init() {}

    func apply(_ event: Event) {
        guard event.seq > lastSeq else { return }
        lastSeq = event.seq
        let body = event.body
        switch event.kind {
        case "user":
            add("e\(event.seq)", .user(body["text"].string ?? ""))
        case "claude":
            claude(body, seq: event.seq)
        case "permission":
            let id = body["request_id"].string ?? ""
            let name = body["display_name"].string ?? body["tool_name"].string ?? "A tool"
            let call = Transcript.describe(tool: body["tool_name"].string ?? "", input: body["input"])
            add("p" + id, .permission(PermissionAsk(
                requestID: id, tool: name, detail: call.detail, note: body["description"].string ?? "",
                canAlways: body["can_always"].bool ?? false)))
        case "permission_answer":
            change("p" + (body["request_id"].string ?? "")) { kind in
                if case .permission(var ask) = kind {
                    ask.answer = body["behavior"].string ?? "cancelled"
                    kind = .permission(ask)
                }
            }
        case "question":
            let id = body["ask_id"].string ?? ""
            add("q" + id, .question(QuestionAsk(
                askID: id, question: body["question"].string ?? "",
                options: body["options"].array.compactMap(\.string))))
        case "question_answer":
            change("q" + (body["ask_id"].string ?? "")) { kind in
                if case .question(var ask) = kind {
                    ask.answer = body["answer"].string
                    ask.cancelled = body["cancelled"].bool ?? false
                    kind = .question(ask)
                }
            }
        case "notice":
            add("e\(event.seq)", .notice(body["text"].string ?? ""))
        case "state":
            if body["state"].string == "idle" {
                clearLive()
                thinking = false
            }
        default:
            break
        }
    }

    func delta(_ body: JSON) {
        guard body["type"].string == "stream_event", body["parent_tool_use_id"].isNull else { return }
        let event = body["event"]
        switch event["type"].string {
        case "content_block_start":
            clearLive()
            thinking = event["content_block"]["type"].string == "thinking"
        case "content_block_delta":
            if let text = event["delta"]["text"].string, event["delta"]["type"].string == "text_delta" {
                if thinking { thinking = false }
                written += text
                if live.isEmpty {
                    live = written
                } else if redraw == nil {
                    let wait = 60 + written.utf8.count / 80
                    redraw = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(wait))
                        guard let self, !Task.isCancelled else { return }
                        self.redraw = nil
                        self.live = self.written
                    }
                }
            }
        default:
            break
        }
    }

    private func clearLive() {
        redraw?.cancel()
        redraw = nil
        written = ""
        if !live.isEmpty { live = "" }
    }

    private func claude(_ body: JSON, seq: Int) {
        // What a subagent says stays out: its result comes back as the Agent tool's result.
        guard body["parent_tool_use_id"].isNull else { return }
        switch body["type"].string {
        case "assistant":
            clearLive()
            for (n, block) in body["message"]["content"].array.enumerated() {
                switch block["type"].string {
                case "text":
                    let text = block["text"].string ?? ""
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        add("e\(seq).\(n)", .assistant(Markdown.parse(text)))
                    }
                case "tool_use":
                    let name = block["name"].string ?? ""
                    // The question card stands for the call of the app's own question tool.
                    if name.hasPrefix("mcp__harness__") { continue }
                    add("t" + (block["id"].string ?? "\(seq).\(n)"), .tool(Transcript.describe(tool: name, input: block["input"])))
                default:
                    break
                }
            }
        case "user":
            if let text = body["message"]["content"].string {
                add("e\(seq)", .notice(text))
                return
            }
            for (n, block) in body["message"]["content"].array.enumerated() {
                switch block["type"].string {
                case "tool_result":
                    let text = block["content"].string
                        ?? block["content"].array.compactMap { $0["text"].string }.joined(separator: "\n")
                    change("t" + (block["tool_use_id"].string ?? "")) { kind in
                        if case .tool(var call) = kind {
                            call.result = String(text.prefix(6000))
                            call.failed = block["is_error"].bool ?? false
                            kind = .tool(call)
                        }
                    }
                case "text":
                    // The result that follows an interrupt already adds "Stopped."
                    let text = block["text"].string ?? ""
                    if !text.hasPrefix("[Request interrupted") { add("e\(seq).\(n)", .notice(text)) }
                default:
                    break
                }
            }
        case "result":
            clearLive()
            thinking = false
            if body["is_error"].bool == true {
                let stopped = body["terminal_reason"].string?.hasPrefix("aborted") ?? false
                let reason = body["result"].string ?? body["subtype"].string ?? "an error"
                add("e\(seq)", .notice(stopped ? "Stopped." : "Claude Code ended the turn with \(reason)."))
            }
        default:
            break
        }
    }

    private func add(_ id: String, _ kind: Row.Kind) {
        guard index[id] == nil else { return }
        index[id] = rows.count
        rows.append(Row(id: id, kind: kind))
    }

    private func change(_ id: String, _ edit: (inout Row.Kind) -> Void) {
        guard let at = index[id] else { return }
        edit(&rows[at].kind)
    }

    static func describe(tool name: String, input: JSON) -> ToolCall {
        let keys = ["command", "file_path", "pattern", "url", "query", "description", "prompt", "skill", "path"]
        var title = name
        if name.hasPrefix("mcp__") {
            let parts = name.dropFirst(5).components(separatedBy: "__")
            title = parts.count > 1 ? "\(parts[0]): \(parts.dropFirst().joined(separator: " "))" : name
        }
        var detail = keys.lazy.compactMap { input[$0].string }.first
            ?? (input.object.isEmpty ? "" : input.text())
        if let content = input["content"].string { detail += "\n\n" + content }
        if let old = input["old_string"].string, let new = input["new_string"].string {
            detail += "\n\nReplace:\n\(old)\n\nWith:\n\(new)"
        }
        return ToolCall(name: title, detail: String(detail.prefix(2000)))
    }
}
