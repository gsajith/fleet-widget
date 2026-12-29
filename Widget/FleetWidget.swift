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
    AppIntentConfiguration(kind: "machine", intent: ChooseMachine.self, provider: Provider()) { entry in
        FleetView(
            reading: entry.reading,
            wallpaper: entry.wallpaper.flatMap(NSImage.init(data:)).map(Image.init(nsImage:)))
            .widgetURL(PanelLink(from: entry.reading).url)
            .containerBackground(background, for: .widget)
    }
    .configurationDisplayName("Fleet Widget")
    .description("RAM and running agents on one machine. Choose which in Edit Widget.")
    .supportedFamilies([.systemSmall])
    .contentMarginsDisabled()
}
