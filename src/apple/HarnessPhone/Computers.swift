import Foundation
import HarnessKit
import Observation

/// A chat on one of the computers.
struct ChatRef: Hashable {
    var computer: UUID
    var session: String
}

enum Sheet: Identifiable {
    case ask
    case edit(Computer)

    var id: String {
        switch self {
        case .ask: "ask"
        case .edit(let computer): computer.id.uuidString
        }
    }
}

/// The computers the app knows, each with the store that follows its service, and what is on
/// screen.
@MainActor
@Observable
final class Computers {
    private(set) var list: [Computer] = []
    var path: [ChatRef] = []
    var sheet: Sheet?
    private var problem: String?
    private var stores: [UUID: Store] = [:]
    @ObservationIgnored private var running = false

    init() {
        let defaults = UserDefaults.standard
        // The window tests start from an app with nothing saved.
        if CommandLine.arguments.contains("--reset") {
            Keychain.remove(nil)
            for key in defaults.dictionaryRepresentation().keys where key == "computers" || key.hasPrefix("ask.") {
                defaults.removeObject(forKey: key)
            }
        }
        if let saved = defaults.data(forKey: "computers"),
            let list = try? JSONDecoder().decode([Computer].self, from: saved)
        {
            self.list = list
            for at in self.list.indices {
                self.list[at].token = Keychain.token(for: self.list[at].id)
                follow(self.list[at])
            }
        }
    }

    func store(_ id: UUID) -> Store? { stores[id] }

    func computer(_ id: UUID) -> Computer? { list.first { $0.id == id } }

    /// What went wrong last, here or at one of the services.
    var failure: String? {
        get { problem ?? stores.values.lazy.compactMap(\.failure).first }
        set {
            problem = newValue
            for store in stores.values where store.failure != nil { store.failure = nil }
        }
    }

    private func follow(_ computer: Computer) {
        stores[computer.id]?.stop()
        let endpoint = computer.endpoint
        let store = Store {
            guard let endpoint else { throw HarnessError("Its address, port or token is missing.") }
            return endpoint
        }
        stores[computer.id] = store
        if running { store.start() }
    }

    func save(_ computer: Computer) {
        if !Keychain.set(computer.token, for: computer.id) {
            problem = "The iPhone's keychain did not take the token of \(computer.name)."
        }
        if let at = list.firstIndex(where: { $0.id == computer.id }) {
            list[at] = computer
        } else {
            list.append(computer)
        }
        follow(computer)
        persist()
    }

    func remove(_ id: UUID) {
        stores.removeValue(forKey: id)?.stop()
        Keychain.remove(id)
        list.removeAll { $0.id == id }
        path.removeAll { $0.computer == id }
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: "computers")
    }

    /// The services are followed only while the app is on screen.
    func resume() {
        guard !running else { return }
        running = true
        for store in stores.values { store.start() }
    }

    func pause() {
        running = false
        for store in stores.values { store.stop() }
    }

    func ask() {
        sheet = list.isEmpty ? .edit(Computer()) : .ask
    }

    /// `harness://search` shows the text field, and a pairing link the entry it carries, to
    /// check and save.
    func open(_ link: URL) {
        guard link.scheme?.lowercased() == "harness" else { return }
        if link.host()?.lowercased() == "search" {
            ask()
        } else if var computer = Computer(link: link) {
            if let known = list.first(where: { $0.host == computer.host && $0.port == computer.port }) {
                computer.id = known.id
                if computer.name.isEmpty { computer.name = known.name }
            }
            sheet = .edit(computer)
        }
    }
}
