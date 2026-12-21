import Foundation
import Observation

/// What the app knows of one Harness service: its chats, models and limits, kept current over
/// one connection that is made again whenever it drops.
@MainActor
@Observable
public final class Store {
    public enum Link: Equatable {
        case connecting
        case connected
        case failed(String)
    }

    public private(set) var link: Link = .connecting
    public private(set) var sessions: [SessionMeta] = []
    public private(set) var models: [ModelInfo] = []
    public private(set) var usage: Usage?
    public private(set) var home = ""
    /// The chat on screen, nil for the new chat form.
    public var selected: String?
    public var failure: String?

    @ObservationIgnored private var transcripts: [String: Transcript] = [:]
    @ObservationIgnored private var connection: Connection?
    @ObservationIgnored private var runner: Task<Void, Never>?
    private let endpoint: @Sendable () async throws -> Endpoint

    public init(endpoint: @escaping @Sendable () async throws -> Endpoint) {
        self.endpoint = endpoint
    }

    public func start() {
        guard runner == nil else { return }
        link = .connecting
        runner = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.connect()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    public func stop() {
        runner?.cancel()
        runner = nil
        connection?.close()
        connection = nil
    }

    private func connect() async {
        do {
            let connection = Connection(try await endpoint())
            self.connection = connection
            let reason = await connection.run { [weak self] message in self?.handle(message) }
            // After a stop, a new start may already have put the next connection in place.
            guard self.connection === connection else { return }
            link = .failed(reason)
            self.connection = nil
        } catch {
            link = .failed(error.localizedDescription)
        }
    }

    public func session(_ id: String?) -> SessionMeta? {
        sessions.first { $0.id == id }
    }

    /// The chat's transcript, read from the service at the first ask.
    public func transcript(_ id: String) -> Transcript {
        if let transcript = transcripts[id] { return transcript }
        let transcript = Transcript()
        transcripts[id] = transcript
        Task { await load(id) }
        return transcript
    }

    private func load(_ id: String) async {
        guard let transcript = transcripts[id], let connection else { return }
        guard let reply = try? await connection.request(
            "history", ["session": .string(id), "after": .number(Double(transcript.lastSeq))])
        else { return }
        for event in reply["events"].array.compactMap(Event.init) {
            transcript.apply(event)
        }
        for event in transcript.pending {
            transcript.apply(event)
        }
        transcript.pending = []
        transcript.loaded = true
    }

    private func handle(_ message: JSON) {
        if case .object(let hello) = message["hello"] {
            link = .connected
            home = hello["home"]?.string ?? ""
            setSessions(hello["sessions"]?.array ?? [])
            setModels(hello["models"] ?? .null)
            if let usage = hello["usage"].flatMap(Usage.init) { self.usage = usage }
            // After a reconnect, each open chat reads what it missed.
            for (id, transcript) in transcripts {
                transcript.loaded = false
                Task { await load(id) }
            }
            refreshUsage(force: false)
        } else if let event = Event(message["event"]), let id = message["event"]["session"].string {
            guard let transcript = transcripts[id] else { return }
            if transcript.loaded { transcript.apply(event) } else { transcript.pending.append(event) }
        } else if let id = message["delta"]["session"].string {
            if let transcript = transcripts[id], transcript.loaded {
                transcript.delta(message["delta"]["body"])
            }
        } else if let meta = SessionMeta(message["session"]) {
            sessions.removeAll { $0.id == meta.id }
            sessions.append(meta)
            sessions.sort { $0.updated > $1.updated }
        } else if let id = message["deleted"].string {
            sessions.removeAll { $0.id == id }
            transcripts[id] = nil
            if selected == id { selected = nil }
        } else if let usage = Usage(message["usage"]) {
            self.usage = usage
        } else if !message["models"].isNull {
            setModels(message["models"])
        } else if message["lagged"].bool == true {
            for (id, transcript) in transcripts {
                transcript.loaded = false
                Task { await load(id) }
            }
        }
    }

    private func setSessions(_ list: [JSON]) {
        sessions = list.compactMap(SessionMeta.init).sorted { $0.updated > $1.updated }
        if let selected, session(selected) == nil { self.selected = nil }
    }

    private func setModels(_ list: JSON) {
        let models = list.array.compactMap(ModelInfo.init).filter { $0.id != "default" }
        if !models.isEmpty { self.models = models }
    }

    @discardableResult
    private func request(_ op: String, _ fields: [String: JSON] = [:]) async -> JSON? {
        guard let connection else {
            failure = "Harness is not connected to its service."
            return nil
        }
        do {
            return try await connection.request(op, fields)
        } catch {
            failure = error.localizedDescription
            return nil
        }
    }

    public func refreshUsage(force: Bool = true) {
        Task {
            if let usage = await request("usage", ["force": .bool(force)]).flatMap({ Usage($0["usage"]) }) {
                self.usage = usage
            }
        }
    }

    public func send(_ text: String, to id: String) async {
        await request("send", ["session": .string(id), "text": .string(text)])
    }

    /// Starts a chat with its first message, puts it on screen and returns its id.
    @discardableResult
    public func create(
        cwd: String, model: String, effort: String, mode: String, chrome: Bool, text: String
    ) async -> String? {
        let fields: [String: JSON] = [
            "cwd": .string(cwd), "model": .string(model), "effort": .string(effort), "mode": .string(mode),
            "chrome": .bool(chrome),
        ]
        guard let reply = await request("create", fields), let meta = SessionMeta(reply["session"]) else { return nil }
        if session(meta.id) == nil { sessions.insert(meta, at: 0) }
        selected = meta.id
        await send(text, to: meta.id)
        return meta.id
    }

    public func decide(_ ask: PermissionAsk, in id: String, allow: Bool, always: Bool = false) {
        Task {
            await request("permission", [
                "session": .string(id), "request_id": .string(ask.requestID),
                "behavior": .string(allow ? "allow" : "deny"), "always": .bool(always),
            ])
        }
    }

    public func answer(_ ask: QuestionAsk, in id: String, with text: String) {
        Task {
            await request("answer", ["session": .string(id), "ask_id": .string(ask.askID), "answer": .string(text)])
        }
    }

    public func interrupt(_ id: String) {
        Task { await request("interrupt", ["session": .string(id)]) }
    }

    public func stopClaude(_ id: String) {
        Task { await request("stop", ["session": .string(id)]) }
    }

    public func delete(_ id: String) {
        Task { await request("delete", ["session": .string(id)]) }
    }

    public func update(_ id: String, _ fields: [String: JSON]) {
        var fields = fields
        fields["session"] = .string(id)
        Task { await request("update", fields) }
    }
}
