import Foundation
import Synchronization
import Testing

@testable import FleetCore

/// A made-up Mac with 16 GB, or 1,048,576 pages of 16 KB.
/// Used, as Activity Monitor has it: everything but 100,000 free, 300,000 file-backed and 20,000
/// purgeable pages. That leaves 628,576 pages, or 59.9%.
let healthy = [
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
        .run { snapshots.append($0) }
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
    #expect(mac.ram?.used == 628_576 * 16384)
    #expect(mac.ram?.installed == 17_179_869_184)
    #expect(mac.vram == nil)
}

@Test(arguments: [
    // Installed GB, pages of 16 KB that are not used, and the percentage worked out by hand.
    (8, 32_768, 94), (16, 420_000, 60), (24, 524_288, 67), (64, 1_593_836, 62), (128, 0, 100),
])
func theCardShowsInstalledMemoryAndThePercentageOfItInUse(
    installedGB: Int, unusedPages: Int, percent: Int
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
    #expect(ram.installedGB == installedGB)
    #expect(ram.percent == percent)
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

/// Answers like a healthy Mac, but each `vm_stat` call takes the next of `readTimes`, in turn.
private final class SlowRunner: CommandRunner {
    private let clock: FakeClock
    private let readTimes: Mutex<[TimeInterval]>

    init(clock: FakeClock, readTimes: [TimeInterval]) {
        self.clock = clock
        self.readTimes = Mutex(readTimes)
    }

    func run(_ executable: String, _ arguments: [String]) async throws -> String {
        if executable.hasSuffix("vm_stat") {
            let readTime = readTimes.withLock {
                let next = $0.removeFirst()
                $0.append(next)
                return next
            }
            clock.advance(by: readTime)
        }
        return try await ScriptedRunner(answers: healthy).run(executable, arguments)
    }

    func start(_ executable: String, _ arguments: [String], input: String) throws -> any RunningCommand {
        throw CocoaError(.executableNotLoadable)
    }
}

/// Runs the collector for a stretch of fake time and returns, per sample, the seconds since the
/// start at which it was taken, which is when its read ended.
private func samples(over seconds: TimeInterval, readTimes: [TimeInterval]) async -> [TimeInterval] {
    let clock = FakeClock(until: seconds)
    var result: [TimeInterval] = []
    await Collector(runner: SlowRunner(clock: clock, readTimes: readTimes), clock: clock)
        .run { result.append($0.takenAt.timeIntervalSince(FakeClock.start)) }
    return result
}

@Test func samplesEveryFiveSecondsAlsoWhenReadTimesVary() async {
    // Reads start at 0, 5, 10, 15 and 20 seconds. A quick read after a slow one puts two stamps
    // less than 5 seconds apart. Quarter seconds keep the dates exact.
    #expect(await samples(over: 20, readTimes: [1, 0.25]) == [1, 5.25, 11, 15.25, 21])
}

@Test func deliversOneSnapshotPerSampleForTheAppToReloadOn() async {
    #expect(await samples(over: 10 * 60 - 1, readTimes: [1, 0.25]).count == 120)
}

@Test func theSavedSnapshotHoldsNoAgentNames() async throws {
    var answers = healthy
    answers["ps"] = "111 1 /opt/secret-folder/claude\n"
    let saved = String(decoding: try JSONEncoder().encode(await firstSnapshot(answers)), as: UTF8.self)
    #expect(saved.contains("\"agents\":1"))
    #expect(!saved.contains("claude"))
    #expect(!saved.contains("secret-folder"))
}

@Test(arguments: [
    // A page count near the integer maximum, one that overflows the sum, and readings below 0 and
    // above the installed memory.
    "\(Int.max - 1)", "\(Int.max / 16384)", "2000000", "-2000000",
])
func anImpossiblePageCountLeavesOutTheMemory(freePages: String) async throws {
    var answers = healthy
    answers["vm_stat"] = """
        Mach Virtual Memory Statistics: (page size of 16384 bytes)
        Pages free: \(freePages).
        Pages purgeable: 20000.
        File-backed pages: 300000.
        """
    let mac = try #require(try await firstSnapshot(answers).machines.first)
    #expect(mac.ram == nil)
    #expect(mac.name == "Studio Laptop")
}
