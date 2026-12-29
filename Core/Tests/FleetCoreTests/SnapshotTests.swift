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
                ram: Memory(used: 7_000_000_001, installed: 17_179_869_184, history: [0.25, 0.41]),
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
    #expect(machine.sentence == "Studio Laptop, offline, Not reached yet")
}

@Test func anOfflineMachineSaysWhenItWasLastSeen() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let locale = Locale(identifier: "en_GB")
    // 1,800,000,000 is 15 January 2027 at 08:00 in London.
    var machine = Machine(name: "Attic PC", kind: .desktop, online: false, lastSeen: FakeClock.start)
    func seen(after hours: Double) -> String? {
        machine.seen(now: FakeClock.start + hours * 3600, calendar: calendar, locale: locale)
    }
    #expect(seen(after: 3) == "Last seen 08:00")
    #expect(seen(after: 16) == "Last seen 15 Jan")
    machine.online = true
    #expect(seen(after: 3) == nil)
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
