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
                ram: Memory(used: 7_000_000_001, installed: 17_179_869_184),
                vram: Memory(used: 3_000_000_001, installed: 8_589_934_592), agents: nil)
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
    #expect(machine.sentence == "Studio Laptop, online, RAM 62 percent of 64 gigabytes, 3 agents")
    machine.vram = Memory(used: 12_200_000_000, installed: 17_179_869_184)
    #expect(
        machine.sentence
            == "Studio Laptop, online, RAM 62 percent of 64 gigabytes, VRAM 71 percent of 16 gigabytes, 3 agents")
    machine.agents = 1
    machine.ram = nil
    machine.vram = nil
    #expect(machine.sentence == "Studio Laptop, online, 1 agent")
    machine.agents = nil
    machine.online = false
    #expect(machine.sentence == "Studio Laptop, offline")
}
