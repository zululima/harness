import HarnessKit
import SwiftUI

/// The empty text field: what is typed here runs as a new chat on the computer picked, so the
/// pages Claude fetches are fetched from that computer's address.
struct AskView: View {
    var computers: Computers
    @AppStorage("ask.computer") private var picked = ""
    @AppStorage("ask.model") private var model = ""
    @AppStorage("ask.effort") private var effort = ""
    @AppStorage("ask.mode") private var mode = ""
    @State private var text = ""
    @State private var folder = ""
    @State private var sending = false
    @State private var problem: String?
    @FocusState private var focused: Bool

    private var computer: Computer? {
        computers.list.first { $0.id.uuidString == picked } ?? computers.list.first
    }

    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        let store = computer.flatMap { computers.store($0.id) }
        let home = store?.home ?? ""
        NavigationStack {
            Form {
                Section {
                    TextField("Search or ask", text: $text, axis: .vertical)
                        .lineLimit(3...10)
                        .focused($focused)
                        .submitLabel(.send)
                        .onSubmit(send)
                } footer: {
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    } else if sending, store?.link != .connected {
                        Text("Connecting to \(computer?.name ?? "the computer")")
                    }
                }
                Section {
                    Picker("Computer", selection: Binding(get: { computer?.id.uuidString ?? "" }, set: { picked = $0; folder = "" })) {
                        ForEach(computers.list) { Text($0.name).tag($0.id.uuidString) }
                    }
                    Picker("Folder", selection: $folder) {
                        Text("Home folder").tag("")
                        ForEach(recent(store), id: \.self) { path in
                            Text(home.isEmpty ? path : path.replacingOccurrences(of: home, with: "~")).tag(path)
                        }
                    }
                    ChatOptions(models: store?.models ?? [], model: $model, effort: $effort, mode: $mode)
                } header: {
                    Text("Runs as a new chat on")
                }
            }
            .navigationTitle("New Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { computers.sheet = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if sending { ProgressView() } else { Button("Send", action: send).disabled(empty) }
                }
            }
            .onAppear { focused = true }
        }
    }

    private func recent(_ store: Store?) -> [String] {
        var seen: Set<String> = [store?.home ?? ""]
        return (store?.sessions ?? []).map(\.cwd).filter { seen.insert($0).inserted }.prefix(8).map { $0 }
    }

    private func send() {
        guard !empty, !sending, let computer, let store = computers.store(computer.id) else { return }
        sending = true
        problem = nil
        Task {
            // Opened from the Lock Screen, the app may still be on its way to the computer.
            let patience = ContinuousClock.now + .seconds(20)
            while store.link != .connected, ContinuousClock.now < patience {
                try? await Task.sleep(for: .milliseconds(100))
            }
            defer { sending = false }
            guard store.link == .connected else {
                problem = "\(computer.name) does not answer."
                return
            }
            let id = await store.create(
                cwd: folder.isEmpty ? store.home : folder, model: model, effort: effort, mode: mode, chrome: false,
                text: text.trimmingCharacters(in: .whitespacesAndNewlines))
            guard let id else { return }
            computers.sheet = nil
            computers.path = [ChatRef(computer: computer.id, session: id)]
        }
    }
}
