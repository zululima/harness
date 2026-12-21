import HarnessKit
import SwiftUI

/// One chat: its rows as they arrive, the approvals and questions to answer, and the message field.
struct ChatScreen: View {
    var computers: Computers
    var chat: ChatRef
    @State private var draft = ""
    @State private var deleting = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let store = computers.store(chat.computer), let session = store.session(chat.session) {
            VStack(spacing: 0) {
                LinkBanner(link: store.link)
                TranscriptView(store: store, session: session)
                    .scrollDismissesKeyboard(.interactively)
                Composer(text: $draft, running: session.state != "idle", focusAtStart: false) {
                    let text = draft
                    draft = ""
                    Task { await store.send(text, to: session.id) }
                } stop: {
                    store.interrupt(session.id)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .navigationTitle(session.title.isEmpty ? "New chat" : session.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ChatOptions(
                            models: store.models, model: setting(store, session.model, "model"),
                            effort: setting(store, session.effort, "effort"), mode: setting(store, session.mode, "mode"))
                        Toggle("Claude in Chrome", isOn: Binding(
                            get: { session.chrome }, set: { store.update(session.id, ["chrome": .bool($0)]) }))
                        Divider()
                        Button("Stop Claude Code", systemImage: "stop.circle") { store.stopClaude(session.id) }
                        Button("Delete Chat", systemImage: "trash", role: .destructive) { deleting = true }
                    } label: {
                        Label("Chat Options", systemImage: "ellipsis.circle")
                    }
                }
            }
            .confirmationDialog("Delete this chat?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    store.delete(session.id)
                    dismiss()
                }
            } message: {
                Text("It is removed from Harness. Claude Code keeps its own copy of the conversation.")
            }
        } else {
            ContentUnavailableView(
                "This chat is gone", systemImage: "bubble.left",
                description: Text("It was deleted, or its computer does not answer."))
        }
    }

    private func setting(_ store: Store, _ value: String, _ key: String) -> Binding<String> {
        Binding(get: { value }, set: { store.update(chat.session, [key: .string($0)]) })
    }
}

/// The model, the effort and the permission mode, as rows of a menu or of a form.
struct ChatOptions: View {
    var models: [ModelInfo]
    @Binding var model: String
    @Binding var effort: String
    @Binding var mode: String

    var body: some View {
        let efforts = Choices.efforts(for: model, in: models)
        Picker("Model", selection: $model) {
            Text("Default model").tag("")
            ForEach(models) { Text($0.name).tag($0.id) }
            if !model.isEmpty, !models.contains(where: { $0.id == model }) { Text(model).tag(model) }
        }
        Picker("Effort", selection: $effort) {
            Text("Default effort").tag("")
            ForEach(efforts, id: \.self) { Text($0).tag($0) }
            if !effort.isEmpty, !efforts.contains(effort) { Text(effort).tag(effort) }
        }
        Picker("Permission mode", selection: $mode) {
            ForEach(Choices.modes, id: \.value) { Text($0.name).tag($0.value) }
        }
    }
}
