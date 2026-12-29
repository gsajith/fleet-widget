import FleetCore
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let reading: Reading
    var age = Age.fresh
}

struct Provider: AppIntentTimelineProvider {
    var load: @Sendable () -> Snapshot? = savedSnapshot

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
        let changes = [Age.oldAfter, Age.lostAfter].map(takenAt.addingTimeInterval).filter { $0 > now }
        return ([now] + changes).map { Entry(date: $0, reading: reading, age: Age(of: takenAt, at: $0)) }
    }

    private var demo: Entry { Entry(date: .now, reading: Reading(of: nil, in: .demo())) }
}
