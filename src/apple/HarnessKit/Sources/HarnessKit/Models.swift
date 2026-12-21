import Foundation

public struct SessionMeta: Identifiable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var cwd: String
    public var model: String
    public var effort: String
    public var mode: String
    public var chrome: Bool
    public var created: Date
    public var updated: Date
    public var state: String

    init?(_ json: JSON) {
        guard let id = json["id"].string else { return nil }
        self.id = id
        title = json["title"].string ?? ""
        cwd = json["cwd"].string ?? ""
        model = json["model"].string ?? ""
        effort = json["effort"].string ?? ""
        mode = json["mode"].string ?? ""
        chrome = json["chrome"].bool ?? false
        created = Date(timeIntervalSince1970: (json["created"].double ?? 0) / 1000)
        updated = Date(timeIntervalSince1970: (json["updated"].double ?? 0) / 1000)
        state = json["state"].string ?? "idle"
    }

    public var folderName: String { cwd.split(separator: "/").last.map(String.init) ?? cwd }
}

public struct Event: Sendable {
    public var seq: Int
    public var kind: String
    public var body: JSON

    init?(_ json: JSON) {
        guard let seq = json["seq"].int, let kind = json["kind"].string else { return nil }
        self.seq = seq
        self.kind = kind
        body = json["body"]
    }
}

public struct ModelInfo: Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var efforts: [String]

    init?(_ json: JSON) {
        guard let value = json["value"].string else { return nil }
        id = value
        name = json["displayName"].string ?? value
        efforts = json["supportedEffortLevels"].array.compactMap(\.string)
    }
}

public struct UsageLimit: Identifiable, Sendable, Equatable {
    public var id: String
    public var label: String
    public var percent: Int
    public var resets: Date?
}

public struct Usage: Sendable, Equatable {
    public var read: Date
    public var limits: [UsageLimit]

    init?(_ json: JSON) {
        guard let at = json["at"].double else { return nil }
        read = Date(timeIntervalSince1970: at / 1000)
        let dates = ISO8601DateFormatter()
        limits = json["limits"].array.compactMap { limit in
            guard let kind = limit["kind"].string, let percent = limit["percent"].int else { return nil }
            let scope = limit["scope"]["model"]["display_name"].string
            let label = scope ?? (kind == "weekly_all" ? "All models" : kind.replacingOccurrences(of: "_", with: " "))
            return UsageLimit(
                id: kind + (scope ?? ""), label: label, percent: percent,
                resets: limit["resets_at"].string.flatMap(dates.date(from:)))
        }
    }
}

public struct Endpoint: Sendable, Equatable {
    public var url: URL
    public var token: String

    public init(url: URL, token: String) {
        self.url = url
        self.token = token
    }
}

public struct HarnessError: LocalizedError, Sendable {
    public var message: String
    public var errorDescription: String? { message }

    public init(_ message: String) { self.message = message }
}

/// The permission modes Claude Code takes, with the names the app shows for them.
public enum Choices {
    public static let modes: [(value: String, name: String)] = [
        ("", "Default mode"), ("manual", "Ask every time"), ("acceptEdits", "Accept edits"),
        ("auto", "Auto"), ("plan", "Plan"), ("bypassPermissions", "Bypass permissions"),
    ]

    public static func efforts(for model: String, in models: [ModelInfo]) -> [String] {
        if model.isEmpty { return ["low", "medium", "high", "xhigh", "max"] }
        return models.first { $0.id == model }?.efforts ?? []
    }
}
