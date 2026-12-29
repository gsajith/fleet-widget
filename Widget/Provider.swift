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
    var age = Age.fresh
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
        context.isPreview ? demo : entries(for: choice)[0]
    }

    func timeline(for choice: ChooseMachine, in context: Context) async -> Timeline<Entry> {
        // The app asks for each reload.
        Timeline(entries: entries(for: choice), policy: .never)
    }

    /// The numbers as they are, then the same ones when they become old and when their machine counts
    /// as lost. Each reload replaces them all, so the later two only show when the app has stopped.
    func entries(for choice: ChooseMachine, from now: Date = .now) -> [Entry] {
        let snapshot = load()
        let reading = Reading(of: choice.machine?.id, in: snapshot)
        guard let takenAt = snapshot?.takenAt else { return [Entry(date: now, reading: reading)] }
        let isThisMac = reading != .none && reading == Reading(of: nil, in: snapshot)
        let wallpaper = isThisMac ? loadWallpaper() : nil
        let changes = [Age.oldAfter, Age.lostAfter].map(takenAt.addingTimeInterval).filter { $0 > now }
        return ([now] + changes).map {
            Entry(date: $0, reading: reading, age: Age(of: takenAt, at: $0), wallpaper: wallpaper)
        }
    }

    private var demo: Entry { Entry(date: .now, reading: Reading(of: nil, in: .demo())) }
}

@Sendable private func savedSnapshot() -> Snapshot? { Snapshot(contentsOf: SnapshotFile.url) }
@Sendable private func savedWallpaper() -> Data? { try? Data(contentsOf: WallpaperFile.url) }
