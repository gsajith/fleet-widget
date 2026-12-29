import FleetCore
import SwiftUI
import WidgetGlass
import WidgetKit

@main
enum Launch {
    @MainActor static func main() {
        // The call behind GlassWidget is undocumented. A macOS without it gets the plain background.
        let glass = "$s7SwiftUI19WidgetConfigurationP0C3KitE24preferredBackgroundStyleyQrAD0cgH0OF"
        if dlsym(dlopen(nil, RTLD_NOW), glass) != nil { startGlass() } else { FlatWidget.main() }
    }

    /// Never inlined: the compiler could set up the glass type before the check above, which crashes
    /// where the call is missing.
    @inline(never) @MainActor private static func startGlass() { GlassWidget.main() }
}

struct GlassWidget: Widget {
    var body: some WidgetConfiguration { configuration(background: .clear).preferredBackgroundStyle(.blur) }
}

struct FlatWidget: Widget {
    var body: some WidgetConfiguration { configuration(background: .background) }
}

@MainActor private func configuration(background: some ShapeStyle) -> some WidgetConfiguration {
    StaticConfiguration(kind: "fleet", provider: Provider()) { entry in
        FleetView(snapshot: entry.snapshot)
            .containerBackground(background, for: .widget)
    }
    .configurationDisplayName("Fleet Widget")
    .description("RAM and running agents on your machines.")
    .supportedFamilies([.systemMedium])
    .contentMarginsDisabled()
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
