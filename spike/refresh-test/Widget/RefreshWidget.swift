import SwiftUI
import WidgetKit

// Two kinds with the same content. A provider cannot tell where its widget is placed,
// so the desktop and Notification Center each get their own kind and their own log.
@main
struct RefreshWidgets: WidgetBundle {
    var body: some Widget {
        DesktopWidget()
        CenterWidget()
    }
}

struct DesktopWidget: Widget {
    var body: some WidgetConfiguration { configuration("desktop", name: "Refresh Test Desktop") }
}

struct CenterWidget: Widget {
    var body: some WidgetConfiguration { configuration("center", name: "Refresh Test Center") }
}

@MainActor
func configuration(_ placement: String, name: String) -> some WidgetConfiguration {
    StaticConfiguration(kind: placement, provider: Provider(placement: placement)) { entry in
        VStack {
            Text(verbatim: placement).font(.caption)
            Text(verbatim: "#\(entry.sample.counter)").font(.system(size: 44, weight: .bold))
            Text(entry.sample.written, format: .dateTime.hour().minute().second()).font(.title3)
        }
        .monospacedDigit()
        .containerBackground(.background, for: .widget)
    }
    .configurationDisplayName(name)
    .description("Shows the last counter the test app wrote.")
    .supportedFamilies([.systemMedium])
}

struct Entry: TimelineEntry {
    let date = Date.now
    let sample: Sample
}

struct Provider: TimelineProvider {
    let placement: String

    func placeholder(in context: Context) -> Entry {
        Entry(sample: Sample(counter: 0, written: .now))
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(current)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let entry = current
        Store.log([String(entry.sample.counter)], to: "timeline-\(placement).log")
        // Never reload on our own, so every timeline call comes from the app's request.
        completion(Timeline(entries: [entry], policy: .never))
    }

    private var current: Entry {
        Entry(sample: Store.read() ?? Sample(counter: 0, written: .now))
    }
}
