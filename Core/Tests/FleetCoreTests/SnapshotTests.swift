import Foundation
import Testing

@testable import FleetCore

@Test func aSavedSnapshotReadsBackTheSame() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(Snapshot(contentsOf: url) == nil)

    let saved = Snapshot(
        takenAt: FakeClock.start,
        machines: [
            Machine(
                name: "Studio Laptop", kind: .laptop, online: true,
                ram: Memory(used: 7_000_000_001, installed: 17_179_869_184), agents: nil)
        ])
    try saved.write(to: url)
    #expect(Snapshot(contentsOf: url) == saved)

    try Data("{".utf8).write(to: url)
    #expect(Snapshot(contentsOf: url) == nil)
}

@Test func aCardIsSpokenAsOneSentence() {
    var machine = Machine(
        name: "Studio Laptop", kind: .laptop, online: true,
        ram: Memory(used: 42_600_000_000, installed: 68_719_476_736), agents: 3)
    #expect(
        machine.sentence
            == "Studio Laptop, online, RAM 62 percent, 40 of 64 gigabytes, 3 agents")
    machine.agents = 1
    machine.ram = nil
    #expect(machine.sentence == "Studio Laptop, online, 1 agent")
    machine.agents = nil
    machine.online = false
    #expect(machine.sentence == "Studio Laptop, offline")
}

@Test(arguments: [
    (0.04, "0"), (0.96, "1"), (7.5, "7.5"), (8, "8"), (9.94, "9.9"), (9.96, "10"), (10.4, "10"), (39.7, "40"),
])
func amountsHaveOneDecimalOnlyBelowTenGigabytes(gigabytes: Double, text: String) {
    let memory = Memory(used: Int(gigabytes * 1_073_741_824), installed: 64 * 1_073_741_824)
    #expect(memory.amounts == "\(text) / 64 GB")
}
