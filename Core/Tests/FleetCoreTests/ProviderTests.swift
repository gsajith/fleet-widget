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
    return Provider(load: { snapshot }, loadWallpaper: { nil }).entries(for: intent)[0].reading
}

@Test func eachWidgetShowsTheMachineChosenForIt() {
    #expect(reading("Studio Laptop") == .machine(fleet.machines[0]))
    #expect(reading("Attic PC") == .machine(fleet.machines[1]))
}

@Test func aWidgetWithoutAChoiceShowsThisMac() {
    #expect(reading(nil) == .machine(fleet.machines[0]))
}

/// The wallpaper is this Mac's, so no other machine's card may show it.
@Test func onlyThisMacsCardGetsTheWallpaper() {
    let picture = Data("a picture".utf8)
    func wallpaper(_ name: String?, in snapshot: Snapshot? = fleet, saved: Data? = picture) -> Data? {
        let intent = ChooseMachine()
        intent.machine = name.map(MachineChoice.init)
        return Provider(load: { snapshot }, loadWallpaper: { saved }).entries(for: intent)[0].wallpaper
    }
    #expect(wallpaper(nil) == picture)
    #expect(wallpaper("Studio Laptop") == picture)
    #expect(wallpaper("Attic PC") == nil)
    #expect(wallpaper("Attic PC", in: smaller) == nil)
    #expect(wallpaper(nil, in: nil) == nil)
    #expect(wallpaper(nil, saved: nil) == nil)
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
    #expect(try await MachineQuery(load: { fleet }).suggestedEntities().map(\.id) == ["Studio Laptop", "Attic PC"])
    // Dropping the choice would turn the widget into this Mac's.
    #expect(try await query.entities(for: ["Attic PC"]).map(\.id) == ["Attic PC"])
}

/// What a widget draws and when, for a snapshot that was this many seconds old at the reload.
private func timeline(ageAtReload: TimeInterval) -> [(after: TimeInterval, age: Age)] {
    let reload = fleet.takenAt.addingTimeInterval(ageAtReload)
    return Provider(load: { fleet }, loadWallpaper: { nil }).entries(for: ChooseMachine(), from: reload)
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
    #expect(Provider(load: { nil }, loadWallpaper: { nil }).entries(for: ChooseMachine(), from: .now).map(\.reading) == [.none])
}
