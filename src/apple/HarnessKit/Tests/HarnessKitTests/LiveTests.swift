import Foundation
import SwiftUI
import Testing
@testable import HarnessKit

/// Runs a real chat through a Harness service, on the plan of the Claude Code it starts. It runs
/// only when HARNESS_TEST_DATA names the data folder of a running service.
@MainActor
struct LiveTests {
    nonisolated static let data = ProcessInfo.processInfo.environment["HARNESS_TEST_DATA"]

    private func until(_ what: String, seconds: Double = 120, _ done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > end { throw HarnessError("timed out waiting for \(what)") }
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    @Test(.enabled(if: data != nil)) func aChatWithAnApprovalAndAQuestion() async throws {
        let folder = URL(fileURLWithPath: Self.data!)
        let file = JSON.parse(try String(contentsOf: folder.appending(path: "daemon.json"), encoding: .utf8))!
        let endpoint = Endpoint(url: URL(string: "ws://127.0.0.1:\(file["port"].int!)/ws")!, token: file["token"].string!)
        let work = folder.appending(path: "work-swift")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        let store = Store { endpoint }
        store.start()
        try await until("the connection", seconds: 10) { store.link == .connected }
        try await until("the model list", seconds: 60) { !store.models.isEmpty }
        try await until("the limits", seconds: 60) { store.usage != nil }

        await store.create(
            cwd: work.path, model: "haiku", effort: "low", mode: "manual", chrome: false,
            text: "Use the Write tool to create swift.txt containing ok. Then ask me with the mcp__harness__ask tool: Tea or coffee? with the options Tea and Coffee. Then reply with one short sentence that has a `code` word in it.")
        let id = try #require(store.selected)
        let transcript = store.transcript(id)

        var ask: PermissionAsk?
        try await until("the approval") {
            for row in transcript.rows { if case .permission(let found) = row.kind, found.answer == nil { ask = found } }
            return ask != nil
        }
        #expect(store.session(id)?.state == "waiting")
        store.decide(ask!, in: id, allow: true)

        var question: QuestionAsk?
        try await until("the question") {
            for row in transcript.rows { if case .question(let found) = row.kind, found.answer == nil { question = found } }
            return question != nil
        }
        store.answer(question!, in: id, with: "Coffee")
        try await until("the end of the turn") { store.session(id)?.state == "idle" && transcript.rows.count > 4 }

        #expect(FileManager.default.fileExists(atPath: work.appending(path: "swift.txt").path))
        #expect(transcript.rows.contains { if case .assistant = $0.kind { true } else { false } })
        #expect(transcript.rows.contains { if case .tool(let call) = $0.kind { call.result != nil } else { false } })

        // A second client, as the app is after it was quit and opened again, reads the same chat.
        let second = Store { endpoint }
        second.start()
        try await until("the second connection", seconds: 10) { second.link == .connected }
        let again = second.transcript(id)
        try await until("the history", seconds: 10) { again.loaded }
        #expect(again.rows == transcript.rows)

        if let shot = ProcessInfo.processInfo.environment["HARNESS_TEST_SHOT"] {
            let view = VStack(alignment: .leading, spacing: 14) {
                ForEach(transcript.rows) { RowView(row: $0, store: store, session: id) }
            }
            .padding(18)
            .frame(width: 760)
            .background(Color.white)
            .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            if let image = renderer.cgImage {
                let rep = NSBitmapImageRep(cgImage: image)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: shot))
            }
        }
        store.delete(id)
        try await until("the delete", seconds: 10) { store.session(id) == nil }
        store.stop()
        second.stop()
    }
}
