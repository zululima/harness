import Foundation

/// A computer whose Harness service an app reaches over a network: where the service answers and
/// its token. The token stays out of what is encoded, since the app keeps it in the keychain.
public struct Computer: Identifiable, Sendable, Equatable, Codable {
    public static let defaultPort = 47615

    public var id: UUID
    public var name: String
    public var host: String
    public var port: Int
    /// Over TLS, as behind a proxy that holds a certificate.
    public var secure: Bool
    public var token = ""

    private enum CodingKeys: String, CodingKey {
        case id, name, host, port, secure
    }

    public init(
        id: UUID = UUID(), name: String = "", host: String = "", port: Int = Computer.defaultPort,
        secure: Bool = false, token: String = ""
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.secure = secure
        self.token = token
    }

    /// The link a computer shows for the iPhone to take:
    /// `harness://pair?name=...&host=...&port=...&tls=1&token=...`.
    public init?(link: URL) {
        guard link.scheme?.lowercased() == "harness", link.host()?.lowercased() == "pair",
            let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        func value(_ name: String) -> String { items.first { $0.name == name }?.value ?? "" }
        guard !value("host").isEmpty else { return nil }
        self.init(
            name: value("name"), host: value("host"), port: Int(value("port")) ?? Computer.defaultPort,
            secure: value("tls") == "1", token: value("token"))
    }

    public var link: URL? {
        var parts = URLComponents()
        parts.scheme = "harness"
        parts.host = "pair"
        parts.queryItems = [
            URLQueryItem(name: "name", value: name), URLQueryItem(name: "host", value: host),
            URLQueryItem(name: "port", value: String(port)), URLQueryItem(name: "tls", value: secure ? "1" : "0"),
            URLQueryItem(name: "token", value: token),
        ]
        return parts.url
    }

    /// Takes an address as typed or pasted: a name or an IP address, one with a port after it, or
    /// a whole URL. A part the text does not give stays as it is.
    public mutating func take(address: String) {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("://"), let parts = URLComponents(string: text), let found = parts.host, !found.isEmpty {
            host = found.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            secure = ["wss", "https"].contains(parts.scheme?.lowercased() ?? "")
            port = parts.port ?? (secure ? 443 : Computer.defaultPort)
        } else if text.filter({ $0 == ":" }).count == 1, let colon = text.firstIndex(of: ":"),
            let found = Int(text[text.index(after: colon)...])
        {
            host = String(text[..<colon])
            port = found
        } else {
            host = text.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        }
    }

    /// Nil until the entry has an address, a port and a token.
    public var endpoint: Endpoint? {
        guard !host.isEmpty, (1...65535).contains(port), !token.isEmpty else { return nil }
        let literal = host.contains(":") ? "[\(host)]" : host
        guard let url = URL(string: "\(secure ? "wss" : "ws")://\(literal):\(port)/ws"), url.host() != nil else {
            return nil
        }
        return Endpoint(url: url, token: token)
    }
}
