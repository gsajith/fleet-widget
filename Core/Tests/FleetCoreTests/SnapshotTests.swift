import Foundation
import Testing

@testable import FleetCore

@Test func aSavedSnapshotReadsBackTheSame() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(Snapshot(contentsOf: url) == nil)

    let saved = Snapshot(
        takenAt: FakeClock.start,
        machines: [Machine(name: "Studio Laptop", kind: .laptop, online: true, ram: 0.4, agents: nil)])
    try saved.write(to: url)
    #expect(Snapshot(contentsOf: url) == saved)

    try Data("{".utf8).write(to: url)
    #expect(Snapshot(contentsOf: url) == nil)
}

@Test func aCardIsSpokenAsOneSentence() {
    var machine = Machine(name: "Studio Laptop", kind: .laptop, online: true, ram: 0.616, agents: 3)
    #expect(machine.sentence == "Studio Laptop, online, RAM 62 percent, 3 agents")
    machine.agents = 1
    machine.ram = nil
    #expect(machine.sentence == "Studio Laptop, online, 1 agent")
    machine.agents = nil
    machine.online = false
    #expect(machine.sentence == "Studio Laptop, offline")
}
