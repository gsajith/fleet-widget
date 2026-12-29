import AppIntents
import FleetCore
import WidgetKit

/// What Edit Widget asks: the machine this widget shows. Left empty, it is this Mac.
struct ChooseMachine: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Machine"
    static let description = IntentDescription("The machine this widget shows.")

    @Parameter(title: "Machine") var machine: MachineChoice?
}

/// A machine in the picker. It holds the display name and nothing else about the machine.
struct MachineChoice: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Machine"
    static let defaultQuery = MachineQuery()

    let id: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(id)") }
}

struct MachineQuery: EntityQuery {
    var load: @Sendable () -> Snapshot? = savedSnapshot

    func suggestedEntities() async throws -> [MachineChoice] {
        load()?.machines.map { MachineChoice(id: $0.name) } ?? []
    }

    /// Also answers for a machine that is gone, so the widget can say so and does not fall back to
    /// this Mac.
    func entities(for names: [String]) async throws -> [MachineChoice] {
        names.map(MachineChoice.init)
    }
}

struct Entry: TimelineEntry {
    let date: Date
    let reading: Reading
    /// A small picture of this Mac's wallpaper. Nil on another machine's card.
    var wallpaper: Data?
}

struct Provider: AppIntentTimelineProvider {
    var load: @Sendable () -> Snapshot? = savedSnapshot
    var loadWallpaper: @Sendable () -> Data? = savedWallpaper

    /// The system draws this one without its text, so the made-up numbers never show.
    func placeholder(in context: Context) -> Entry { demo }

    func snapshot(for choice: ChooseMachine, in context: Context) async -> Entry {
        // The gallery shows a made-up machine. A placed widget never does.
        context.isPreview ? demo : entry(for: choice)
    }

    func timeline(for choice: ChooseMachine, in context: Context) async -> Timeline<Entry> {
        // The app asks for each reload.
        Timeline(entries: [entry(for: choice)], policy: .never)
    }

    func entry(for choice: ChooseMachine) -> Entry {
        let snapshot = load()
        let reading = Reading(of: choice.machine?.id, in: snapshot)
        let isThisMac = reading != .none && reading == Reading(of: nil, in: snapshot)
        return Entry(date: .now, reading: reading, wallpaper: isThisMac ? loadWallpaper() : nil)
    }

    private var demo: Entry { Entry(date: .now, reading: Reading(of: nil, in: .demo())) }
}

@Sendable private func savedSnapshot() -> Snapshot? { Snapshot(contentsOf: SnapshotFile.url) }
@Sendable private func savedWallpaper() -> Data? { try? Data(contentsOf: WallpaperFile.url) }
