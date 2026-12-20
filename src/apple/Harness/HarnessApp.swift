import AppKit
import HarnessKit
import SwiftUI

@main
struct HarnessApp: App {
    @State private var store = Store(endpoint: Daemon.endpoint)

    var body: some Scene {
        Window("Harness", id: "main") {
            RootView(store: store, chooseFolder: chooseFolder)
                .frame(minWidth: 760, minHeight: 480)
                .task { store.start() }
        }
        .defaultSize(width: 1100, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Chat") { store.selected = nil }.keyboardShortcut("n")
            }
        }
    }

    private func chooseFolder() async -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "The folder Claude Code works in"
        return await panel.begin() == .OK ? panel.url?.path : nil
    }
}
