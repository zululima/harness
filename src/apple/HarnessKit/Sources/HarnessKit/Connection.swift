import Foundation

/// One WebSocket to a Harness service: requests get their reply by id, every other message goes
/// to the handler given to `run`.
@MainActor
final class Connection {
    private let task: URLSessionWebSocketTask
    private var next = 1
    private var waiting: [Int: CheckedContinuation<JSON, Error>] = [:]

    init(_ endpoint: Endpoint) {
        var request = URLRequest(url: endpoint.url)
        request.setValue("Bearer \(endpoint.token)", forHTTPHeaderField: "Authorization")
        task = URLSession.shared.webSocketTask(with: request)
        // A chat's history comes as one message, far over the 1 MB default.
        task.maximumMessageSize = 256 << 20
    }

    /// Returns why the connection ended.
    func run(_ handler: (JSON) -> Void) async -> String {
        task.resume()
        var reason = "The connection to the Harness service closed."
        while true {
            do {
                guard case .string(let text) = try await task.receive() else { continue }
                guard let message = await Task.detached(operation: { JSON.parse(text) }).value else { continue }
                if let id = message["reply"].int {
                    waiting.removeValue(forKey: id)?.resume(returning: message)
                } else {
                    handler(message)
                }
            } catch {
                reason = error.localizedDescription
                break
            }
        }
        for continuation in waiting.values {
            continuation.resume(throwing: HarnessError(reason))
        }
        waiting = [:]
        return reason
    }

    func request(_ op: String, _ fields: [String: JSON] = [:]) async throws -> JSON {
        let id = next
        next += 1
        var body = fields
        body["id"] = .number(Double(id))
        body["op"] = .string(op)
        let text = JSON.object(body).text()
        let reply = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<JSON, Error>) in
            waiting[id] = continuation
            task.send(.string(text)) { error in
                guard let error else { return }
                Task { @MainActor in
                    self.waiting.removeValue(forKey: id)?.resume(throwing: error)
                }
            }
        }
        if reply["ok"].bool != true {
            throw HarnessError(reply["error"].string ?? "The Harness service refused \(op).")
        }
        return reply
    }

    func close() {
        task.cancel(with: .goingAway, reason: nil)
    }
}
