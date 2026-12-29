import Foundation
import Testing

@testable import FleetCore

/// A made-up Mac with 16 GB, or 1,048,576 pages of 16 KB.
/// Used, as Activity Monitor has it: everything but 100,000 free, 300,000 file-backed and 20,000
/// purgeable pages. That leaves 628,576 pages, or 59.9%.
private let healthy = [
    "scutil": "Studio Laptop\n",
    "sysctl": "17179869184\n",
    "vm_stat": """
        Mach Virtual Memory Statistics: (page size of 16384 bytes)
        Pages free:                              100000.
        Pages active:                            400000.
        Pages inactive:                          380000.
        Pages wired down:                        120000.
        Pages purgeable:                          20000.
        "Translation faults":                1192661704.
        File-backed pages:                       300000.
        Anonymous pages:                         480000.
        Pages stored in compressor:               90000.
        Pages occupied by compressor:             40000.
        """,
    "ps": "    1     0 /sbin/launchd\n",
]

private func firstSnapshot(_ answers: [String: String]) async throws -> Snapshot {
    var snapshots: [Snapshot] = []
    await Collector(runner: ScriptedRunner(answers: answers), clock: FakeClock())
        .run { snapshot, _ in snapshots.append(snapshot) }
    return try #require(snapshots.first)
}

@Test func thisMacIsOnlineWithItsNameAndTheMemoryActivityMonitorCallsUsed() async throws {
    let snapshot = try await firstSnapshot(healthy)
    let mac = try #require(snapshot.machines.first)
    #expect(snapshot.machines.count == 1)
    #expect(snapshot.takenAt == FakeClock.start)
    #expect(mac.name == "Studio Laptop")
    #expect(mac.kind == .laptop)
    #expect(mac.online)
    #expect(mac.ram == Memory(used: 628_576 * 16384, installed: 17_179_869_184))
}

@Test(arguments: [
    // Installed GB, pages of 16 KB that are not used, and the card's two figures worked out by hand.
    (8, 32_768, 94, "7.5 / 8 GB"),
    (16, 420_000, 60, "9.6 / 16 GB"),
    (24, 524_288, 67, "16 / 24 GB"),
    (36, 1_966_080, 17, "6 / 36 GB"),
    (64, 1_593_836, 62, "40 / 64 GB"),
    (128, 0, 100, "128 / 128 GB"),
])
func thePercentageIsUsedOverInstalled(
    installedGB: Int, unusedPages: Int, percent: Int, amounts: String
) async throws {
    var answers = healthy
    answers["sysctl"] = "\(installedGB * 1_073_741_824)\n"
    answers["vm_stat"] = """
        Mach Virtual Memory Statistics: (page size of 16384 bytes)
        Pages free:                              \(unusedPages).
        Pages purgeable:                               0.
        File-backed pages:                             0.
        """
    let ram = try #require(try await firstSnapshot(answers).machines[0].ram)
    #expect(ram.percent == percent)
    #expect(Int((Double(ram.used) / Double(ram.installed) * 100).rounded()) == percent)
    #expect(ram.amounts == amounts)
}

@Test func countsEachOpenSessionOnceAndLeavesOutAgentsStartedByAgents() async throws {
    var answers = healthy
    answers["ps"] = """
            1     0 /sbin/launchd
          100     1 /Applications/Some Terminal.app/Contents/MacOS/Some Terminal
          110   100 -zsh
          111   110 claude
          120   100 -zsh
          121   120 node
          122   121 /opt/tools/lib/codex/bin/codex
          200     1 /Applications/Some IDE.app/Contents/MacOS/Some IDE
          210   200 /Applications/Some IDE.app/Contents/MacOS/launcher
          211   210 /opt/my tools/bin/claude
          212   211 /bin/zsh
          213   212 claude
          214   213 codex
          300     1 /Applications/Claude.app/Contents/MacOS/Claude
          301     1 /opt/tools/bin/claude-helper
          302     1 (claude)
        """
    // 111 and 122 in the terminal, 211 in the IDE. 213 and 214 run under 211. 302 has ended.
    #expect(try await firstSnapshot(answers).machines[0].agents == 3)
}

@Test func aMacWithNoOpenSessionsHasZeroAgents() async throws {
    #expect(try await firstSnapshot(healthy).machines[0].agents == 0)
}

@Test func agentsWhoseParentsFormALoopAreStillRead() async throws {
    var answers = healthy
    // The process list is not read in one instant, so a reused identifier can close a loop.
    answers["ps"] = "10 11 zsh\n11 10 zsh\n12 11 claude\n"
    #expect(try await firstSnapshot(answers).machines[0].agents == 1)
}

@Test func garbledOutputLeavesTheFiguresOutInsteadOfInventingThem() async throws {
    var answers = healthy
    answers["scutil"] = "\n"
    answers["vm_stat"] = "Pages free: lots"
    answers["ps"] = "ps: something went wrong\n"
    let mac = try await firstSnapshot(answers).machines[0]
    #expect(mac.name == "This Mac")
    #expect(mac.ram == nil)
    #expect(mac.agents == nil)
}

@Test func aFailingCommandCostsOnlyItsOwnFigure() async throws {
    var answers = healthy
    answers["vm_stat"] = nil
    let mac = try await firstSnapshot(answers).machines[0]
    #expect(mac.ram == nil)
    #expect(mac.name == "Studio Laptop")
    #expect(mac.agents == 0)
}

/// Runs the collector for a stretch of fake time and returns, per sample, the seconds since the
/// start and whether it asked for a widget reload. Each `vm_stat` call takes `readTime` seconds.
private func samples(over seconds: TimeInterval, readTime: TimeInterval = 0) async
    -> [(second: TimeInterval, reload: Bool)]
{
    struct SlowRunner: CommandRunner {
        let clock: FakeClock
        let readTime: TimeInterval
        func run(_ executable: String, _ arguments: [String]) async throws -> String {
            if executable.hasSuffix("vm_stat") { clock.advance(by: readTime) }
            return try await ScriptedRunner(answers: healthy).run(executable, arguments)
        }
    }
    let clock = FakeClock(until: seconds)
    var result: [(TimeInterval, Bool)] = []
    await Collector(runner: SlowRunner(clock: clock, readTime: readTime), clock: clock)
        .run { snapshot, reload in
            result.append((snapshot.takenAt.timeIntervalSince(FakeClock.start), reload))
        }
    return result
}

@Test func samplesEveryFiveSecondsAlsoWhenReadingTakesTime() async {
    #expect(await samples(over: 20).map(\.second) == [0, 5, 10, 15, 20])
    #expect(await samples(over: 19, readTime: 2).map(\.second) == [2, 7, 12, 17])
}

@Test func asksForAWidgetReloadAtTheStartAndThenEveryThirtyMinutes() async {
    let reloads = await samples(over: 2 * 60 * 60).filter(\.reload).map(\.second)
    #expect(reloads == [0, 1800, 3600, 5400, 7200])
}

@Test func asksAgainAtTheNextSampleWhenTheSnapshotCouldNotBeSaved() async {
    var requests: [Bool] = []
    await Collector(runner: ScriptedRunner(answers: healthy), clock: FakeClock(until: 10))
        .run { _, reload in
            requests.append(reload)
            if requests.count == 1 { throw CocoaError(.fileWriteOutOfSpace) }
        }
    #expect(requests == [true, true, false])
}

@Test func aClockSetBackDoesNotStopTheReloads() async {
    let clock = FakeClock(until: 10)
    var requests: [Bool] = []
    await Collector(runner: ScriptedRunner(answers: healthy), clock: clock)
        .run { _, reload in
            requests.append(reload)
            if requests.count == 1 { clock.advance(by: -86400) }
            if requests.count == 3 { withUnsafeCurrentTask { $0?.cancel() } }
        }
    #expect(requests == [true, true, false])
}

@Test func theSavedSnapshotHoldsNoAgentNames() async throws {
    var answers = healthy
    answers["ps"] = "111 1 /opt/secret-folder/claude\n"
    let saved = String(decoding: try JSONEncoder().encode(await firstSnapshot(answers)), as: UTF8.self)
    #expect(saved.contains("\"agents\":1"))
    #expect(!saved.contains("claude"))
    #expect(!saved.contains("secret-folder"))
}
