import FleetCore
import SwiftUI
import WidgetKit

@main
struct FleetWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "fleet", provider: Provider()) { entry in
            FleetView(snapshot: entry.snapshot)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Fleet Widget")
        .description("RAM and running agents on your machines.")
        .supportedFamilies([.systemMedium])
    }
}

struct Entry: TimelineEntry {
    let date: Date
    let snapshot: Snapshot?
}

struct Provider: TimelineProvider {
    /// The system draws this one without its text, so the made-up numbers never show.
    func placeholder(in context: Context) -> Entry {
        Entry(date: .now, snapshot: .demo())
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        // The gallery shows made-up machines. A placed widget never does.
        completion(context.isPreview ? Entry(date: .now, snapshot: .demo()) : current)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        // The app asks for each reload.
        completion(Timeline(entries: [current], policy: .never))
    }

    private var current: Entry {
        Entry(date: .now, snapshot: Snapshot(contentsOf: SnapshotFile.url))
    }
}
