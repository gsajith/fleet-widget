import AppIntents
import FleetCore
import WidgetKit

/// What Edit Widget asks: the machine this widget shows. Left empty, it is this Mac.
struct ChooseMachine: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Machine"
    static let description = IntentDescription("The machine this widget shows.")

    @Parameter(title: "Machine") var machine: MachineChoice?
}

/// A machine in the picker. It holds the display name, and the system of one that Tailscale found.
struct MachineChoice: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Machine"
    static let defaultQuery = MachineQuery()

    let id: String
    var system: String?
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(id)", subtitle: system.map { "\($0)" })
    }
}

struct MachineQuery: EntityQuery {
    var load: @Sendable () -> Snapshot? = savedSnapshot

    func suggestedEntities() async throws -> [MachineChoice] {
        guard let snapshot = load() else { return [] }
        let detected = snapshot.detected ?? []
        // A detected machine that a widget shows is in both lists.
        return snapshot.machines.filter { machine in !detected.contains { $0.name == machine.name } }.map { MachineChoice(id: $0.name) }
            + detected.map { MachineChoice(id: $0.name, system: $0.system) }
    }

    /// Also answers for a machine that is gone, so the widget can say so and does not fall back to
    /// this Mac.
    func entities(for names: [String]) async throws -> [MachineChoice] {
        names.map { MachineChoice(id: $0) }
    }
}

@Sendable func savedSnapshot() -> Snapshot? { Snapshot(contentsOf: SnapshotFile.url) }
