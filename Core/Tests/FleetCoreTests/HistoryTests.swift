import Foundation
import Testing

@testable import FleetCore

/// Runs the collector on a Mac with 1000 bytes of memory, and returns every snapshot.
/// `used` gives the bytes in use at a number of seconds after the clock's start, or nil when the
/// read fails.
private func snapshots(
    from start: TimeInterval = 0, until end: TimeInterval, after earlier: Snapshot? = nil, namelessAt: Int? = nil,
    used: @escaping @Sendable (Int) -> Int?
) async -> [Snapshot] {
    struct Mac: CommandRunner {
        let clock: FakeClock
        let namelessAt: Int?
        let used: @Sendable (Int) -> Int?
        func run(_ executable: String, _ arguments: [String]) async throws -> String {
            var answers = ["scutil": "Studio Laptop\n", "sysctl": "1000\n", "ps": "1 0 /sbin/launchd\n"]
            if Int(clock.now.timeIntervalSince(FakeClock.start)) == namelessAt { answers["scutil"] = nil }
            if let used = used(Int(clock.now.timeIntervalSince(FakeClock.start))) {
                answers["vm_stat"] = """
                    Mach Virtual Memory Statistics: (page size of 1 bytes)
                    Pages free: \(1000 - used).
                    Pages purgeable: 0.
                    File-backed pages: 0.
                    """
            }
            return try await ScriptedRunner(answers: answers).run(executable, arguments)
        }
        func start(_ executable: String, _ arguments: [String], input: String) throws -> any RunningCommand {
            throw CocoaError(.executableNotLoadable)
        }
    }
    let clock = FakeClock(until: end)
    clock.advance(by: start)
    var result: [Snapshot] = []
    await Collector(runner: Mac(clock: clock, namelessAt: namelessAt, used: used), clock: clock)
        .run(after: earlier) { result.append($0) }
    return result
}

private func line(_ snapshot: Snapshot?) -> [Double?]? { snapshot?.machines.first?.ram?.history }

@Test func anHourOfSamplesGivesOnePointPerMinuteAndNothingOlder() async {
    // 90 minutes. The bytes in use are the number of the minute.
    let last = await snapshots(until: 90 * 60 - 5) { $0 / 60 }.last
    // Minutes 30 to 89.
    #expect(line(last)?.count == 60)
    #expect(line(last)?.first == 0.030)
    #expect(line(last)?.last == 0.089)
}

@Test func aShortHistoryHoldsOnlyTheMinutesThatWereRead() async {
    let all = await snapshots(until: 3 * 60) { 100 + $0 / 60 }
    #expect(line(all.first) == [0.1])
    #expect(line(all.last) == [0.1, 0.101, 0.102, 0.103])
}

@Test func theLineEndsAtTheFigureOnTheCard() async {
    for snapshot in await snapshots(until: 130, used: { 100 + $0 }) {
        let ram = snapshot.machines[0].ram!
        #expect(ram.history?.last == Double(ram.used) / 1000)
    }
}

@Test func aRestartKeepsTheLineAndLeavesTheMinutesInBetweenEmpty() async {
    let before = await snapshots(until: 2 * 60) { _ in 500 }.last
    let after = await snapshots(from: 5 * 60, until: 6 * 60, after: before) { _ in 700 }.last
    #expect(line(after) == [0.5, 0.5, 0.5, nil, nil, 0.7, 0.7])
}

@Test func aRestartAfterMoreThanAnHourStartsANewLine() async {
    let before = await snapshots(until: 2 * 60) { _ in 500 }.last
    let after = await snapshots(from: 63 * 60, until: 63 * 60, after: before) { _ in 700 }.last
    #expect(line(after) == [0.7])
}

@Test func anotherMachinesLineIsNotTakenOver() async {
    // Demo mode saves to the same file.
    var other = Snapshot.demo(at: FakeClock.start)
    other.machines[0].name = "Other Laptop"
    #expect(line(await snapshots(from: 60, until: 60, after: other) { _ in 700 }.last) == [0.7])
}

@Test func aFailedReadLeavesItsMinuteEmptyAndKeepsTheRest() async {
    let last = await snapshots(until: 3 * 60) { (60..<120).contains($0) ? nil : 500 }.last
    #expect(line(last) == [0.5, nil, 0.5, 0.5])
}

@Test func aClockSetBackKeepsTheLine() async {
    let before = await snapshots(until: 2 * 60) { _ in 500 }.last
    let after = await snapshots(from: 60, until: 2 * 60, after: before) { _ in 700 }.last
    #expect(line(after) == [0.5, 0.5, 0.7, 0.7])
}

@Test func aComputerNameThatCannotBeReadAtTheStartDoesNotCostTheLine() async {
    let before = await snapshots(until: 2 * 60) { _ in 500 }.last
    let after = await snapshots(from: 180, until: 185, after: before, namelessAt: 180) { _ in 700 }
    #expect(after.first?.machines[0].name == "This Mac")
    #expect(line(after.last) == [0.5, 0.5, 0.5, 0.7])
}
