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
    machine.hermes = true
    #expect(machine.sentence() == "Studio Laptop, online, 1 agent, Hermes running")
    machine.hermes = false
    #expect(machine.sentence() == "Studio Laptop, online, 1 agent, Hermes not running")
    machine.hermes = nil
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

/// Saves a snapshot, swaps one figure in the file for another, and reads it back.
private func ram(savedWith old: String, replacedBy new: String) throws -> Memory? {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    var machine = Snapshot.demo().machines[0]
    machine.ram = Memory(used: 1000, installed: 2000, history: [0.25, 0.5, 0.75])
    try Snapshot(takenAt: FakeClock.start, machines: [machine]).write(to: url)
    let text = try String(contentsOf: url, encoding: .utf8)
    try #require(text.contains(old))
    try Data(text.replacingOccurrences(of: old, with: new).utf8).write(to: url)
    return Snapshot(contentsOf: url)?.machines[0].ram
}

@Test(arguments: [
    ("\"installed\":2000", "\"installed\":0"),
    ("\"installed\":2000", "\"installed\":-1"),
    ("\"used\":1000", "\"used\":2001"),
    ("\"used\":1000", "\"used\":-1"),
])
func aFileWithAnImpossibleFigureIsNoSnapshot(old: String, new: String) throws {
    #expect(try ram(savedWith: old, replacedBy: new) == nil)
}

@Test(arguments: ["-0.5", "1.5", "1e300"])
func aHistoryValueOutsideZeroToOneIsDroppedAndItsMinuteLeftEmpty(value: String) throws {
    #expect(try ram(savedWith: "0.5", replacedBy: value)?.history == [0.25, nil, 0.75])
}

/// With nothing used, only the check on installed stands between this and a division by 0.
@Test func nothingUsedOfNothingInstalledIsNoMemory() {
    #expect(Memory(used: 0, installed: 0) == nil)
}
