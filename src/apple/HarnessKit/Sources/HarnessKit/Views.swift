import SwiftUI

public struct RootView: View {
    @Bindable var store: Store
    var chooseFolder: (@MainActor () async -> String?)?

    public init(store: Store, chooseFolder: (@MainActor () async -> String?)? = nil) {
        self.store = store
        self.chooseFolder = chooseFolder
    }

    public var body: some View {
        NavigationSplitView {
            Sidebar(store: store)
        } detail: {
            VStack(spacing: 0) {
                LinkBanner(link: store.link)
                if let session = store.session(store.selected) {
                    ChatView(store: store, session: session).id(session.id)
                } else {
                    NewChatView(store: store, chooseFolder: chooseFolder)
                }
            }
        }
        .alert("Harness", isPresented: Binding(get: { store.failure != nil }, set: { if !$0 { store.failure = nil } })) {
            Button("OK") {}
        } message: {
            Text(store.failure ?? "")
        }
    }
}

public struct LinkBanner: View {
    var link: Store.Link

    public init(link: Store.Link) { self.link = link }

    public var body: some View {
        if link != .connected {
            HStack(spacing: 8) {
                if link == .connecting { ProgressView().controlSize(.small) } else { Image(systemName: "bolt.horizontal.circle") }
                if case .failed(let reason) = link {
                    Text("No connection to the Harness service: \(reason) Trying again.")
                } else {
                    Text("Connecting to the Harness service")
                }
                Spacer()
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.yellow.opacity(0.18))
        }
    }
}

struct Sidebar: View {
    @Bindable var store: Store
    @State private var deleting: SessionMeta?

    var body: some View {
        List(selection: $store.selected) {
            ForEach(store.sessions) { session in
                SessionRow(session: session)
                    .tag(session.id)
                    .contextMenu {
                        Button("Stop Claude Code") { store.stopClaude(session.id) }
                        Button("Delete Chat", role: .destructive) { deleting = session }
                    }
            }
        }
        .navigationTitle("Harness")
        .toolbar {
            ToolbarItem {
                Button { store.selected = nil } label: { Label("New Chat", systemImage: "square.and.pencil") }
                    .help("New chat")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { UsageFooter(store: store) }
        .confirmationDialog(
            "Delete this chat?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { session in
            Button("Delete", role: .destructive) { store.delete(session.id) }
        } message: { session in
            Text("\"\(session.title)\" is removed from Harness. Claude Code keeps its own copy of the conversation.")
        }
        #if os(macOS)
        .navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 420)
        #endif
    }
}

public struct SessionRow: View {
    var session: SessionMeta

    public init(session: SessionMeta) { self.session = session }

    public var body: some View {
        HStack(spacing: 8) {
            Group {
                switch session.state {
                case "running": ProgressView().controlSize(.small)
                case "waiting": Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
                default: Image(systemName: "bubble.left").foregroundStyle(.secondary)
                }
            }
            .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title.isEmpty ? "New chat" : session.title).lineLimit(1)
                Text("\(session.folderName), \(session.updated.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(session.title), \(session.state == "waiting" ? "waits for you" : session.state)")
    }
}

struct UsageFooter: View {
    var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let usage = store.usage, !usage.limits.isEmpty {
                ForEach(usage.limits) { limit in
                    HStack {
                        Text(limit.label)
                        Spacer()
                        Text("\(limit.percent)%").monospacedDigit()
                    }
                    ProgressView(value: Double(min(limit.percent, 100)), total: 100)
                        .tint(limit.percent >= 90 ? .red : limit.percent >= 70 ? .orange : .accentColor)
                }
                if let resets = usage.limits.compactMap(\.resets).min() {
                    Text("Weekly limits, reset \(resets.formatted(.dateTime.weekday(.wide).hour().minute()))")
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Reading the plan's limits").foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .contentShape(Rectangle())
        .onTapGesture { store.refreshUsage() }
        .help("Click to read the limits again")
    }
}

/// A chat's rows, the reply being written and, while Claude works, a line that says so.
public struct TranscriptView: View {
    var store: Store
    var session: SessionMeta
    @State private var shown = 300

    public init(store: Store, session: SessionMeta) {
        self.store = store
        self.session = session
    }

    public var body: some View {
        let transcript = store.transcript(session.id)
        ScrollView {
            // Not lazy: a lazy stack guesses the height of rows it has not drawn, and the
            // guess left the end of a reopened chat, its approval buttons, out of reach.
            VStack(alignment: .leading, spacing: 14) {
                if transcript.rows.count > shown {
                    #if os(macOS)
                    Button("Show earlier messages") { shown += 300 }.buttonStyle(.link)
                    #else
                    Button("Show earlier messages") { shown += 300 }
                    #endif
                }
                ForEach(transcript.rows.suffix(shown)) { row in
                    RowView(row: row, store: store, session: session.id)
                }
                if !transcript.live.isEmpty {
                    BlocksView(blocks: Markdown.parse(transcript.live), selectable: false)
                } else if session.state == "running" {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(transcript.thinking ? "Thinking" : "Working").foregroundStyle(.secondary)
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.bottom)
    }
}

struct ChatView: View {
    var store: Store
    var session: SessionMeta
    @State private var draft = ""

    var body: some View {
        VStack(spacing: 0) {
            TranscriptView(store: store, session: session)
            VStack(spacing: 8) {
                Composer(text: $draft, running: session.state != "idle") {
                    let text = draft
                    draft = ""
                    Task { await store.send(text, to: session.id) }
                } stop: {
                    store.interrupt(session.id)
                }
                OptionsBar(
                    models: store.models,
                    model: setting(session.model, "model"), effort: setting(session.effort, "effort"),
                    mode: setting(session.mode, "mode"),
                    chrome: Binding(get: { session.chrome }, set: { store.update(session.id, ["chrome": .bool($0)]) }),
                    folder: session.cwd.replacingOccurrences(of: store.home, with: "~"))
            }
            .padding(14)
            .frame(maxWidth: 860)
        }
        .navigationTitle(session.title.isEmpty ? "New chat" : session.title)
    }

    private func setting(_ value: String, _ key: String) -> Binding<String> {
        Binding(get: { value }, set: { store.update(session.id, [key: .string($0)]) })
    }
}

struct NewChatView: View {
    var store: Store
    var chooseFolder: (@MainActor () async -> String?)?
    @AppStorage("new.cwd") private var cwd = ""
    @AppStorage("new.model") private var model = ""
    @AppStorage("new.effort") private var effort = ""
    @AppStorage("new.mode") private var mode = ""
    @AppStorage("new.chrome") private var chrome = false
    @State private var draft = ""

    private var folder: String { cwd.isEmpty ? store.home : cwd }

    private var recent: [String] {
        var seen = Set<String>()
        return store.sessions.map(\.cwd).filter { seen.insert($0).inserted }.prefix(8).map { $0 }
    }

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Text("New chat").font(.largeTitle).fontWeight(.semibold)
            Menu {
                ForEach(recent, id: \.self) { path in
                    Button(path.replacingOccurrences(of: store.home, with: "~")) { cwd = path }
                }
                Divider()
                Button("Home folder") { cwd = store.home }
                if let chooseFolder {
                    Button("Choose a folder...") {
                        Task { if let path = await chooseFolder() { cwd = path } }
                    }
                }
            } label: {
                Label(folder.replacingOccurrences(of: store.home, with: "~"), systemImage: "folder")
            }
            .fixedSize()
            .help("The folder Claude Code works in")
            Composer(text: $draft, running: false) {
                let text = draft
                draft = ""
                Task { await store.create(cwd: folder, model: model, effort: effort, mode: mode, chrome: chrome, text: text) }
            } stop: {}
            OptionsBar(models: store.models, model: $model, effort: $effort, mode: $mode, chrome: $chrome, folder: nil)
            Spacer()
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("New chat")
    }
}

public struct Composer: View {
    @Binding var text: String
    var running: Bool
    var prompt: String
    var focusAtStart: Bool
    var send: () -> Void
    var stop: () -> Void
    @FocusState private var focused: Bool

    public init(
        text: Binding<String>, running: Bool, prompt: String = "Message Claude", focusAtStart: Bool = true,
        send: @escaping () -> Void, stop: @escaping () -> Void
    ) {
        _text = text
        self.running = running
        self.prompt = prompt
        self.focusAtStart = focusAtStart
        self.send = send
        self.stop = stop
    }

    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(prompt, text: $text, axis: .vertical)
                .lineLimit(1...10)
                .textFieldStyle(.plain)
                .font(.body)
                .focused($focused)
                .onSubmit { if !empty { send() } }
            if running && empty {
                Button(action: stop) { Image(systemName: "stop.circle.fill").font(.title2) }
                    .buttonStyle(.plain)
                    .help("Stop Claude")
                    .accessibilityLabel("Stop Claude")
            } else {
                Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                    .buttonStyle(.plain)
                    .disabled(empty)
                    .help("Send")
                    .accessibilityLabel("Send")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
        .onAppear { if focusAtStart { focused = true } }
    }
}

struct OptionsBar: View {
    var models: [ModelInfo]
    @Binding var model: String
    @Binding var effort: String
    @Binding var mode: String
    @Binding var chrome: Bool
    var folder: String?

    private var efforts: [String] { Choices.efforts(for: model, in: models) }

    var body: some View {
        HStack(spacing: 6) {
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
            Toggle("Chrome", isOn: $chrome)
                .toggleStyle(.button)
                .help("Let Claude use Claude in Chrome on this computer")
            Spacer()
            if let folder {
                Label(folder, systemImage: "folder").foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.small)
        .font(.callout)
    }
}
