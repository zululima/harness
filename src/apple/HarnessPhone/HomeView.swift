import HarnessKit
import SwiftUI

/// Every computer's chats in one list, with the way to the text field under it.
struct HomeView: View {
    @Bindable var computers: Computers
    @State private var deleting: ChatRef?

    var body: some View {
        NavigationStack(path: $computers.path) {
            Group {
                if computers.list.isEmpty {
                    ContentUnavailableView {
                        Label("No computers yet", systemImage: "desktopcomputer")
                    } description: {
                        Text("Add a computer that runs the Harness service: an address the iPhone reaches it at, its port and its token.")
                    } actions: {
                        Button("Add a Computer") { computers.sheet = .edit(Computer()) }.buttonStyle(.borderedProminent)
                    }
                } else {
                    chats
                }
            }
            .navigationTitle("Harness")
            .navigationDestination(for: ChatRef.self) { ChatScreen(computers: computers, chat: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(computers.list) { computer in
                            Button("Edit \(computer.name)") { computers.sheet = .edit(computer) }
                        }
                        Button("Add a Computer", systemImage: "plus") { computers.sheet = .edit(Computer()) }
                    } label: {
                        Label("Computers", systemImage: "desktopcomputer")
                    }
                }
            }
        }
        .sheet(item: $computers.sheet) { sheet in
            switch sheet {
            case .ask: AskView(computers: computers)
            case .edit(let computer): ComputerForm(computers: computers, computer: computer)
            }
        }
        .alert("Harness", isPresented: Binding(get: { computers.failure != nil }, set: { if !$0 { computers.failure = nil } })) {
            Button("OK") {}
        } message: {
            Text(computers.failure ?? "")
        }
    }

    private var chats: some View {
        List {
            ForEach(computers.list) { computer in
                let store = computers.store(computer.id)
                Section {
                    if case .failed(let reason) = store?.link {
                        Text(reason).font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(store?.sessions ?? []) { session in
                        let chat = ChatRef(computer: computer.id, session: session.id)
                        NavigationLink(value: chat) { SessionRow(session: session) }
                            .swipeActions {
                                Button("Delete", role: .destructive) { deleting = chat }
                                Button("Stop") { store?.stopClaude(session.id) }
                            }
                    }
                    if store?.link == .connected, store?.sessions.isEmpty == true {
                        Text("No chats").foregroundStyle(.secondary)
                    }
                } header: {
                    HStack {
                        Text(computer.name)
                        Spacer()
                        switch store?.link {
                        case .connecting: Text("connecting")
                        case .failed: Text("no connection")
                        default: EmptyView()
                        }
                    }
                }
            }
            if let usage = computers.list.lazy.compactMap({ computers.store($0.id)?.usage }).first, !usage.limits.isEmpty {
                Section {
                    ForEach(usage.limits) { limit in
                        LabeledContent(limit.label, value: "\(limit.percent)%")
                    }
                } header: {
                    Text("Weekly limits")
                } footer: {
                    if let resets = usage.limits.compactMap(\.resets).min() {
                        Text("Reset \(resets.formatted(.dateTime.weekday(.wide).hour().minute()))")
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button { computers.ask() } label: {
                Label("Search or ask", systemImage: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(.regularMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .confirmationDialog(
            "Delete this chat?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting
        ) { chat in
            Button("Delete", role: .destructive) { computers.store(chat.computer)?.delete(chat.session) }
        } message: { _ in
            Text("It is removed from Harness. Claude Code keeps its own copy of the conversation.")
        }
    }
}
