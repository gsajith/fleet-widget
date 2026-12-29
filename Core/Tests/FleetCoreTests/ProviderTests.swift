import FleetCore
import Foundation
import Testing

// The provider and the picker are part of the widget extension, which no test can load. FromTheApp
// links to their source files, so these tests run the same code.

private let fleet = Snapshot.demo()
/// The same machines after the PC was removed.
private let smaller = Snapshot(takenAt: fleet.takenAt, machines: [fleet.machines[0]])

private func reading(_ name: String?, in snapshot: Snapshot? = fleet) -> Reading {
    let intent = ChooseMachine()
    intent.machine = name.map(MachineChoice.init)
    return Provider(load: { snapshot }).entries(for: intent)[0].reading
}

@Test func eachWidgetShowsTheMachineChosenForIt() {
    #expect(reading("Studio Laptop") == .machine(fleet.machines[0]))
    #expect(reading("Attic PC") == .machine(fleet.machines[1]))
}

@Test func aWidgetWithoutAChoiceShowsThisMac() {
    #expect(reading(nil) == .machine(fleet.machines[0]))
}

@Test func aRemovedMachineLeavesNoFiguresBehind() {
    #expect(reading("Attic PC", in: smaller) == .removed(name: "Attic PC"))
}

@Test func withoutASnapshotNothingIsShown() {
    #expect(reading(nil, in: nil) == .none)
    #expect(reading("Attic PC", in: nil) == .none)
}

@Test func thePickerListsEveryMachineAndKeepsARemovedOne() async throws {
    let query = MachineQuery(load: { smaller })
    #expect(try await query.suggestedEntities().map(\.id) == ["Studio Laptop"])
    #expect(try await MachineQuery(load: { fleet }).suggestedEntities().map(\.id) == ["Studio Laptop", "Attic PC", "Garage PC"])
    // Dropping the choice would turn the widget into this Mac's.
    #expect(try await query.entities(for: ["Attic PC"]).map(\.id) == ["Attic PC"])
}

@Test func aBrokenConfigIsNamedOnEveryWidget() {
    let broken = Snapshot(takenAt: fleet.takenAt, machines: [fleet.machines[0]], problem: "\"ssh\" is missing.")
    #expect(reading(nil, in: broken) == .problem("\"ssh\" is missing."))
    #expect(reading("Attic PC", in: broken) == .problem("\"ssh\" is missing."))
}

/// What a widget draws and when, for a snapshot that was this many seconds old at the reload.
private func timeline(ageAtReload: TimeInterval) -> [(after: TimeInterval, age: Age)] {
    let reload = fleet.takenAt.addingTimeInterval(ageAtReload)
    return Provider(load: { fleet }).entries(for: ChooseMachine(), from: reload)
        .map { ($0.date.timeIntervalSince(fleet.takenAt), $0.age) }
}

@Test func theAgeShowsAfterAMinuteAndTheSquareGoesGreyAfterTwoWithNoReload() {
    let entries = timeline(ageAtReload: 3)
    #expect(entries.map(\.after) == [3, 60, 120])
    #expect(entries.map(\.age) == [.fresh, .old(since: fleet.takenAt), .lost(since: fleet.takenAt)])
}

@Test func anOldSnapshotStartsWithItsAge() {
    #expect(timeline(ageAtReload: 90).map(\.age) == [.old(since: fleet.takenAt), .lost(since: fleet.takenAt)])
    #expect(timeline(ageAtReload: 3600).map(\.age) == [.lost(since: fleet.takenAt)])
}

@Test func withoutASnapshotThereIsNothingToAge() {
    #expect(Provider(load: { nil }).entries(for: ChooseMachine(), from: .now).map(\.reading) == [.none])
}
