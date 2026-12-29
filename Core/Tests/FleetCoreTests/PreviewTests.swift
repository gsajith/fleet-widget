import FleetCore
import Foundation
import Testing

// A preview copy draws a saved snapshot file: the app saves it again, and the widget reads that.

/// Written by hand, with a machine and a time the demo does not have.
private let fixture = #"""
    {"takenAt": 0, "machines": [
        {"name": "Shed PC", "kind": "desktop", "online": true, "agents": 7,
         "ram": {"used": 4000000000, "installed": 8589934592, "history": [0.4, null, 0.47]}}
    ]}
    """#

private func file(_ text: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "preview-\(UUID()).json")
    try Data(text.utf8).write(to: url)
    return url
}

@MainActor @Test(arguments: [(once: true, saves: 1), (once: false, saves: 3)])
func theWidgetDrawsTheSavedFile(once: Bool, saves: Int) async throws {
    let saved = try #require(Snapshot(contentsOf: file(fixture)))
    let written = try file("")
    var times: [Date] = []
    // Ten seconds hold the first save and two more.
    await saveAsNew(saved, once: once, clock: FakeClock(until: 10)) {
        times.append($0.takenAt)
        try? $0.write(to: written)
    }

    #expect(times.count == saves)
    // Stamped as it is saved, and left alone from then on.
    let drawn = try #require(Snapshot(contentsOf: written))
    #expect(drawn.takenAt == FakeClock.start + Double(saves - 1) * 5)
    let entry = Provider(load: { drawn }).entries(for: ChooseMachine(), from: drawn.takenAt)[0]
    #expect(entry.reading == .machine(saved.machines[0]))
    #expect(entry.age == .fresh)
}

@Test func theDemoMachinesDoNotFollowTheClock() {
    let first = Snapshot.demo(at: Date(timeIntervalSince1970: 1_800_000_000))
    let second = Snapshot.demo(at: Date(timeIntervalSince1970: 1_900_000_000))
    #expect(first.machines == second.machines)
}
