import HarnessKit
import SwiftUI

@main
struct PhoneApp: App {
    @State private var computers = Computers()

    var body: some Scene {
        WindowGroup {
            Root(computers: computers)
        }
    }
}

private struct Root: View {
    var computers: Computers
    @Environment(\.scenePhase) private var phase

    var body: some View {
        HomeView(computers: computers)
            .onOpenURL { computers.open($0) }
            .onChange(of: QuickSearchRequest.shared.pending, initial: true) { _, pending in
                guard pending else { return }
                QuickSearchRequest.shared.pending = false
                computers.ask()
            }
            .onChange(of: phase, initial: true) { _, phase in
                switch phase {
                case .active: computers.resume()
                case .background: computers.pause()
                default: break
                }
            }
    }
}
