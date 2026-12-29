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
                ram: Memory(used: 7_000_000_001, installed: 17_179_869_184, history: [0.25, nil, 0.41]),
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
    #expect(machine.sentence() == "Studio Laptop, online, RAM 62 percent of 64 gigabytes, 3 agents")
    machine.vram = Memory(used: 12_200_000_000, installed: 17_179_869_184)
    #expect(
        machine.sentence()
            == "Studio Laptop, online, RAM 62 percent of 64 gigabytes, VRAM 71 percent of 16 gigabytes, 3 agents")
    machine.agents = 1
    machine.ram = nil
    machine.vram = nil
    #expect(machine.sentence() == "Studio Laptop, online, 1 agent")
    machine.agents = nil
    machine.online = false
    #expect(machine.sentence() == "Studio Laptop, offline, Not reached yet")
}

@Test func anOfflineMachineSaysWhenItWasLastSeen() {
    var machine = Machine(name: "Attic PC", kind: .desktop, online: false, lastSeen: FakeClock.start)
    let day: TimeInterval = 24 * 60 * 60
    #expect(machine.seen(now: FakeClock.start + 5 * day) == "Last seen \(Age.time(FakeClock.start))")
    #expect(machine.seen(now: FakeClock.start + 7 * day)?.contains("2027") == true)
    // The app stopped too, and the PC had been away for longer.
    #expect(machine.sentence(.lost(since: .now)).hasPrefix("Attic PC, offline, Last seen "))
    machine.online = true
    #expect(machine.seen() == nil)
}

@Test func aLostMachineIsNotSpokenAsOnline() {
    let machine = Machine(
        name: "Studio Laptop", kind: .laptop, online: true,
        ram: Memory(used: 42_600_000_000, installed: 68_719_476_736), agents: 3)
    let time = FakeClock.start
    let old = machine.sentence(.old(since: time)), lost = machine.sentence(.lost(since: time))
    #expect(old.hasPrefix("Studio Laptop, online, updated "))
    #expect(lost.hasPrefix("Studio Laptop, last seen "))
    #expect(lost.hasSuffix(", RAM 62 percent of 64 gigabytes, 3 agents"))
}

@Test func theSizesLineNamesTheInstalledMemory() {
    var machine = Machine(
        name: "Attic PC", kind: .desktop, online: true,
        ram: Memory(used: 1, installed: 34_359_738_368), vram: Memory(used: 1, installed: 17_179_869_184))
    #expect(machine.sizes == "32 GB · 16 GB VRAM")
    machine.vram = nil
    #expect(machine.sizes == "32 GB")
    machine.ram = nil
    #expect(machine.sizes == nil)
}

@Test func aFailedWriteAsksForNoReloadAndTheNextGoodOneDoes() throws {
    var reloads = 0
    #expect(throws: CocoaError.self) {
        try writeThenReload { throw CocoaError(.fileWriteNoPermission) } reload: { reloads += 1 }
    }
    #expect(reloads == 0)
    writeThenReload {} reload: { reloads += 1 }
    #expect(reloads == 1)
}
