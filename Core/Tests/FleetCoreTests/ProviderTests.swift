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
    return Provider(load: { snapshot }).entry(for: intent).reading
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
