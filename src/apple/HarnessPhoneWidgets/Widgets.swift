import AppIntents
import SwiftUI
import WidgetKit

@main
struct HarnessWidgets: WidgetBundle {
    var body: some Widget {
        QuickSearchControl()
        QuickSearchWidget()
    }
}

/// The button for a corner of the Lock Screen and for the Control Centre.
struct QuickSearchControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "io.github.zululima.harness.ios.search") {
            ControlWidgetButton(action: OpenQuickSearch()) {
                Label("Quick Search", systemImage: "magnifyingglass")
            }
        }
        .displayName("Quick Search")
        .description("Opens Harness at an empty text field.")
    }
}

/// The round widget under the Lock Screen's clock.
struct QuickSearchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "io.github.zululima.harness.ios.search.widget", provider: Still()) { _ in
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "magnifyingglass").font(.title2)
            }
            .widgetURL(URL(string: "harness://search"))
            .containerBackground(.clear, for: .widget)
            .accessibilityLabel("Quick Search")
        }
        .configurationDisplayName("Quick Search")
        .description("Opens Harness at an empty text field.")
        .supportedFamilies([.accessoryCircular])
    }
}

private struct Still: TimelineProvider {
    struct Entry: TimelineEntry {
        var date = Date()
    }

    func placeholder(in context: Context) -> Entry { Entry() }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (Entry) -> Void) {
        completion(Entry())
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry()], policy: .never))
    }
}
