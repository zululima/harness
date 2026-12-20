import Foundation
import HarnessKit

/// Finds the Harness service on this Mac and, from the copy of the app in /Applications, sets it
/// up to start at login or restarts one older than the copy this app holds.
enum Daemon {
    private static let testData = ProcessInfo.processInfo.environment["HARNESS_DATA_DIR"]

    private static var data: URL {
        if let testData { return URL(fileURLWithPath: testData) }
        return FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/harness")
    }

    private static var bundled: URL? { Bundle.main.url(forAuxiliaryExecutable: "harnessd") }

    private struct Running {
        var endpoint: Endpoint
        var exe: String
        var started: Double
        var busy: Int
    }

    @Sendable static func endpoint() async throws -> Endpoint {
        let found = await running()
        let installed = Bundle.main.bundlePath.hasPrefix("/Applications/")
        guard testData == nil, installed || found == nil, let bundled else {
            if let found { return found.endpoint }
            throw HarnessError("No Harness service is running for \(data.path).")
        }
        let changed = (try? bundled.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        if let found, found.exe == bundled.path, found.started >= changed.timeIntervalSince1970 * 1000 {
            return found.endpoint
        }
        // A restart ends every running chat's turn, so an older service stays until they are done.
        if let found, found.busy > 0 { return found.endpoint }

        let before = Date().timeIntervalSince1970 * 1000
        let install = Process()
        install.executableURL = bundled
        install.arguments = ["install-service"]
        try install.run()
        install.waitUntilExit()
        var latest = found
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(250))
            latest = await running()
            if let latest, latest.started >= before { return latest.endpoint }
        }
        if let latest { return latest.endpoint }
        throw HarnessError("The Harness service did not start. Its log is \(data.path)/harnessd.log.")
    }

    private static func running() async -> Running? {
        guard let text = try? String(contentsOf: data.appending(path: "daemon.json"), encoding: .utf8),
            let file = JSON.parse(text), let port = file["port"].int, let token = file["token"].string,
            let health = URL(string: "http://127.0.0.1:\(port)/health"),
            let socket = URL(string: "ws://127.0.0.1:\(port)/ws")
        else { return nil }
        var request = URLRequest(url: health)
        request.timeoutInterval = 2
        guard let (body, _) = try? await URLSession.shared.data(for: request),
            let answer = JSON.parse(String(decoding: body, as: UTF8.self)), answer["name"].string == "harnessd"
        else { return nil }
        return Running(
            endpoint: Endpoint(url: socket, token: token), exe: answer["exe"].string ?? "",
            started: answer["started"].double ?? 0, busy: answer["busy"].int ?? 0)
    }
}
