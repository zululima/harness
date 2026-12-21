import AppIntents
import Observation

/// Set when the Lock Screen button asks for the text field. The app shows the field and clears it.
@MainActor
@Observable
final class QuickSearchRequest {
    static let shared = QuickSearchRequest()
    var pending = false
}

/// What the Lock Screen button does. The file is compiled into the app and into the widget
/// extension, and the system runs the action in the app, which it opens first.
struct OpenQuickSearch: AppIntent {
    static let title: LocalizedStringResource = "Quick Search"
    static let description = IntentDescription("Opens Harness at an empty text field.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickSearchRequest.shared.pending = true
        return .result()
    }
}
