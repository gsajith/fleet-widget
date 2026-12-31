import Foundation
import Synchronization
import Testing

@testable import FleetCore

/// A healthy Mac, and a PC that prints one sample per 5 seconds of fake time while it is `up`.
private final class PCRunner: CommandRunner {
    let clock: FakeClock
    let up: @Sendable (TimeInterval) -> Bool
    /// What the PC prints for a sample, one or more lines.
    let line: String
    /// An SSH that hangs without a word, in place of one that fails at once.
    let hangs: Bool
    let starts = Mutex<[(at: TimeInterval, arguments: [String], input: String)]>([])
    let stops = Mutex(0)

    init(
        clock: FakeClock, line: String = "ram 4194304 33000000 34359738368", hangs: Bool = false,
        up: @escaping @Sendable (TimeInterval) -> Bool
    ) {
        (self.clock, self.line, self.hangs, self.up) = (clock, line, hangs, up)
    }

    var seconds: TimeInterval { clock.now.timeIntervalSince(FakeClock.start) }

    func run(_ executable: String, _ arguments: [String]) async throws -> String {
        try await ScriptedRunner(answers: healthy).run(executable, arguments)
    }

    func start(_ executable: String, _ arguments: [String], input: String) throws -> any RunningCommand {
        starts.withLock { $0.append((seconds, [executable] + arguments, input)) }
        return Connection(pc: self, line: arguments.last == RemoteSystem.question ? "fleet-system ~ /*" : line)
    }

    private final class Connection: RunningCommand {
        let pc: PCRunner
        let line: String
        init(pc: PCRunner, line: String) { (self.pc, self.line) = (pc, line) }
        func newLines() -> [String] { pc.up(pc.seconds) ? line.components(separatedBy: "\n") : [] }
        var errors: String { "" }
        var ended: Bool { !pc.hangs && !pc.up(pc.seconds) }
        func stop() { pc.stops.withLock { $0 += 1 } }
    }
}

private let config = try! Config(json: Data(#"{"machines": [{"name": "Attic PC", "ssh": "secret-alias", "os": "windows"}]}"#.utf8))

/// The snapshots by the second they were taken.
private func run(_ pc: PCRunner, saved: Snapshot? = nil) async -> [TimeInterval: Snapshot] {
    var result: [TimeInterval: Snapshot] = [:]
    await Collector(runner: pc, clock: pc.clock, config: config)
        .run(after: saved) { result[$0.takenAt.timeIntervalSince(FakeClock.start)] = $0 }
    return result
}

@Test func thePCComesAfterThisMacWithItsMemory() async throws {
    let pc = PCRunner(clock: FakeClock(until: 5)) { _ in true }
    let snapshots = await run(pc)
    #expect(snapshots[0]?.machines.map(\.name) == ["Studio Laptop", "Attic PC"])
    #expect(snapshots[0]?.machines[1].online == false)
    let machine = try #require(snapshots[5]?.machines[1])
    #expect(machine.kind == .desktop)
    #expect(machine.online)
    // 32 GB installed and 4 GB free. What the hardware reserves counts as used.
    #expect(machine.ram == Memory(used: 28 * 1_073_741_824, installed: 32 * 1_073_741_824, history: [0.875]))
    #expect(machine.ram?.percent == 88)
    #expect(machine.agents == nil)
    #expect(machine.vram == nil)
}

/// Windows counts the used part of the usable memory, and the card the used part of the installed memory.
@Test func thePercentageIsCloseToWindowsOwn() async throws {
    let line = "ram 4000000 33000000 34359738368"
    let snapshots = await run(PCRunner(clock: FakeClock(until: 5), line: line) { _ in true })
    let percent = try #require(snapshots[5]?.machines[1].ram?.percent)
    let windows = 100 * (1 - 4_000_000 / 33_000_000.0)
    #expect(abs(Double(percent) - windows) <= 3)
}

@Test(arguments: [
    "", "ram", "ram 1 2", "ram -5 100 100", "ram 200 100 100", "ram 0 0 0", "Zugriff verweigert",
    "ram 99999999999999999999 99999999999999999999 1",
])
func aGarbledLineIsNoSample(line: String) async {
    let snapshots = await run(PCRunner(clock: FakeClock(until: 60), line: line) { _ in true })
    #expect(snapshots[60]?.machines[1].online == false)
    #expect(snapshots[60]?.machines[1].ram == nil)
}

@Test func aPCThatDoesNotReportItsInstalledMemoryShowsTheUsableMemory() async {
    let snapshots = await run(PCRunner(clock: FakeClock(until: 5), line: "ram 4194304 16777216 0") { _ in true })
    #expect(snapshots[5]?.machines[1].ram == Memory(used: 12 * 1_073_741_824, installed: 16 * 1_073_741_824, history: [0.75]))
}

@Test func thePCIsReadOverOneConnectionThatLasts() async {
    let pc = PCRunner(clock: FakeClock(until: 300)) { _ in true }
    let snapshots = await run(pc)
    #expect(snapshots.count == 61)
    #expect(pc.starts.withLock { $0.count } == 1)
}

@Test func thePCGoesOfflineThirtySecondsAfterItsLastSample() async {
    // The last sample arrives at 20 seconds.
    let snapshots = await run(PCRunner(clock: FakeClock(until: 60)) { $0 <= 20 })
    #expect(snapshots[45]?.machines[1].online == true)
    #expect(snapshots[50]?.machines[1].online == false)
    #expect(snapshots[60]?.machines[1].lastSeen == FakeClock.start + 20)
}

@Test func anUnreachablePCIsRetriedEverMoreSlowlyAndKeepsThisMacsPace() async {
    let pc = PCRunner(clock: FakeClock(until: 300)) { _ in false }
    let snapshots = await run(pc)
    // Each failure shows 5 seconds after its start. The waits after it are 5, 10, 20, 40, 60 and 60.
    #expect(pc.starts.withLock { $0.map(\.at) } == [0, 10, 25, 50, 95, 160, 225, 290])
    #expect(snapshots.count == 61)
    #expect(snapshots.values.allSatisfy { $0.machines[0].online && !$0.machines[1].online })
}

@Test func aConnectionThatHangsIsReplaced() async {
    let pc = PCRunner(clock: FakeClock(until: 60), hangs: true) { _ in false }
    _ = await run(pc)
    #expect(pc.starts.withLock { $0.map(\.at) } == [0, 35])
    #expect(pc.stops.withLock { $0 } == 1)
}

@Test func aPCThatReturnsIsOnlineAgainWithinNinetySeconds() async {
    let pc = PCRunner(clock: FakeClock(until: 1000)) { $0 < 10 || $0 >= 701 && $0 < 800 }
    let snapshots = await run(pc)
    let back = snapshots.filter { $0.key > 100 && $0.value.machines[1].online }.keys.min()
    #expect((back ?? .infinity) - 701 <= 90)
    // A sample makes the next loss start again from the shortest wait.
    #expect(pc.starts.withLock { $0.map(\.at).first { $0 > 800 } } == 805)
}

@Test func lastSeenSurvivesARestart() async {
    let first = await run(PCRunner(clock: FakeClock(until: 60)) { $0 <= 20 })
    let second = await run(PCRunner(clock: FakeClock(until: 100)) { _ in false }, saved: first[60])
    #expect(second[100]?.machines[1].lastSeen == FakeClock.start + 20)
    #expect(second[100]?.machines[1].ram?.installedGB == 32)
    #expect(second[100]?.machines[1].online == false)
}

@Test func anOfflinePCsLineStopsAtItsLastSampleAndLeavesTheMinutesAwayEmpty() async {
    let first = await run(PCRunner(clock: FakeClock(until: 175)) { $0 <= 65 })
    #expect(first[175]?.machines[1].ram?.history == [0.875, 0.875])
    // The app restarts, and the PC answers again in the fourth minute.
    let clock = FakeClock(until: 185)
    clock.advance(by: 180)
    let second = await run(PCRunner(clock: clock) { _ in true }, saved: first[175])
    #expect(second[185]?.machines[1].ram?.history == [0.875, 0.875, nil, 0.875])
}

@Test func sshAsksNothingAndGetsTheProbeOnItsInput() async throws {
    let pc = PCRunner(clock: FakeClock()) { _ in true }
    _ = await run(pc)
    let start = try #require(pc.starts.withLock { $0.first })
    #expect(start.arguments.first == "/usr/bin/ssh")
    #expect(start.arguments.contains("BatchMode=yes"))
    #expect(start.arguments.contains("-axkT"))
    #expect(start.arguments.contains("StrictHostKeyChecking=yes"))
    // The alias comes after the options have ended.
    #expect(start.arguments.suffix(3) == ["--", "secret-alias", #"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -NonInteractive -Command -"#])
    #expect(start.input == RemotePC.probe(agentNames: ["claude", "codex"]))
    #expect(!start.input.contains("\n"))
}

@Test func theSavedSnapshotHoldsNoAlias() async throws {
    let snapshot = try #require(await run(PCRunner(clock: FakeClock(until: 5)) { _ in true })[5])
    #expect(!String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self).contains("secret-alias"))
}

@Test func theConfigNamesThisMacAndNoPCMayShareItsName() async throws {
    func first(_ json: String) async throws -> Snapshot {
        var snapshots: [Snapshot] = []
        let config = try Config(json: Data(json.utf8))
        await Collector(runner: ScriptedRunner(answers: healthy), clock: FakeClock(), config: config)
            .run { snapshots.append($0) }
        return try #require(snapshots.first)
    }
    #expect(try await first(#"{"thisMac": {"name": "Desk"}}"#).machines.map(\.name) == ["Desk"])
    // The computer name, which the config file cannot know.
    let shared = try await first(#"{"machines": [{"ssh": "a", "name": "Studio Laptop"}]}"#)
    #expect(shared.problem == "\"name\" in machine 1 is also this Mac's name.")
}

@Test func aStartWithABrokenConfigKeepsWhatWasSaved() async throws {
    let saved = try #require(await run(PCRunner(clock: FakeClock(until: 65)) { $0 <= 20 })[65])
    #expect(saved.machines[0].ram?.history?.count == 2)
    var broken: [Snapshot] = []
    await Collector(
        runner: ScriptedRunner(answers: healthy), clock: FakeClock(until: 5), problem: Config.Problem(text: "Broken.")
    ).run(after: saved) { broken.append($0) }
    #expect(broken.map(\.problem) == ["Broken.", "Broken."])
    #expect(broken.last?.machines == saved.machines)
    // The next start with a good file.
    let clock = FakeClock(until: 130)
    clock.advance(by: 125)
    let fixed = await run(PCRunner(clock: clock) { _ in false }, saved: broken.last)[125]
    #expect(fixed?.problem == nil)
    #expect(fixed?.machines[0].ram?.history?.count == 3)
    #expect(fixed?.machines[1].lastSeen == saved.machines[1].lastSeen)
    #expect(fixed?.machines[1].ram == saved.machines[1].ram)
}

@Test func aPCDoesNotTakeOverThisMacsSavedFigures() async throws {
    // This Mac was saved under the name the PC has now.
    let mac = Machine(
        name: "Attic PC", kind: .laptop, online: true, ram: Memory(used: 1, installed: 2, history: [0.5]))
    let saved = Snapshot(takenAt: FakeClock.start, machines: [mac])
    let snapshot = await run(PCRunner(clock: FakeClock()) { _ in false }, saved: saved)[0]
    #expect(snapshot?.machines[1].name == "Attic PC")
    #expect(snapshot?.machines[1].ram == nil)
    // The PC's own line starts with its first answer.
    let clock = FakeClock(until: 65)
    clock.advance(by: 60)
    let answered = await run(PCRunner(clock: clock) { _ in true }, saved: saved)[65]
    #expect(answered?.machines[1].ram?.history == [0.875])
}

private func pcAfterOneSample(_ lines: String, saved: Snapshot? = nil) async -> Machine? {
    await run(PCRunner(clock: FakeClock(until: 5), line: lines) { _ in true }, saved: saved)[5]?.machines[1]
}

/// 16 GB, more than the 4 GB where Windows' older figure ends.
private let gpu = "vram 12884901888 17179869184"

@Test func thePCShowsTheMemoryOfItsGPU() async throws {
    let machine = try #require(await pcAfterOneSample("ram 4194304 33000000 34359738368\n\(gpu)"))
    #expect(machine.vram?.used == 12_884_901_888)
    #expect(machine.vram?.installedGB == 16)
    #expect(machine.vram?.percent == 75)
    #expect(machine.ram?.percent == 88)
}

@Test(arguments: ["vram 6000000000 8589934592 12884901888 17179869184", "vram 12884901888 17179869184 6000000000 8589934592"])
func theAdapterWithTheMostMemoryCounts(line: String) async {
    let machine = await pcAfterOneSample("ram 4194304 33000000 34359738368\n\(line)")
    #expect(machine?.vram?.used == 12_884_901_888)
    #expect(machine?.vram?.installed == 17_179_869_184)
}

/// The third is a GPU that shares the RAM and calls 128 MB of it its own.
@Test(arguments: ["vram", "vram ", "vram 1000 134217728", "vram 0 0", "vram 5", "vram x y", "vram 1 2 3", "vram -1 17179869184", "vram 5 \u{0665}"])
func withoutGPUMemoryTheFigureIsAbsentAndRAMStays(line: String) async throws {
    let before = await run(PCRunner(clock: FakeClock(), line: gpu) { _ in true })[0]
    var saved = try #require(before)
    saved.machines[1].vram = Memory(used: 1, installed: 17_179_869_184)
    let machine = await pcAfterOneSample("ram 4194304 33000000 34359738368\n\(line)", saved: saved)
    #expect(machine?.vram == nil)
    #expect(machine?.ram?.percent == 88)
    #expect(machine?.online == true)
}

@Test func aFullGPUKeepsItsFigure() async {
    let machine = await pcAfterOneSample("ram 4194304 33000000 34359738368\nvram 17179869185 17179869184")
    #expect(machine?.vram?.percent == 100)
}

@Test func theLastHourOfVRAMIsKeptThroughARestart() async {
    let ram = "ram 4194304 33000000 34359738368"
    let first = await run(PCRunner(clock: FakeClock(until: 65), line: "\(ram)\n\(gpu)") { _ in true })
    #expect(first[65]?.machines[1].vram?.history == [0.75, 0.75])
    let clock = FakeClock(until: 185)
    clock.advance(by: 180)
    let second = await run(PCRunner(clock: clock, line: "\(ram)\nvram 4294967296 17179869184") { _ in true }, saved: first[65])
    #expect(second[185]?.machines[1].vram?.history == [0.75, 0.75, nil, 0.25])
    #expect(second[185]?.machines[1].ram?.history == [0.875, 0.875, nil, 0.875])
}

/// Before any cmdlet, because PowerShell loads a cmdlet's module when it is first used.
@Test func theProbeFirstLimitsModulesToTheSystemFolder() {
    let probe = RemotePC.probe(agentNames: ["claude"])
    #expect(probe.hasPrefix("$env:PSModulePath = \"$PSHOME/Modules\"; "))
    #expect(probe.count { $0 == "\n" } == 0)
    #expect(probe.ranges(of: "PSModulePath").count == 1)
}

@Test func theProbeKnowsBothNamesOfTheProcessThatServesAConnection() {
    #expect(RemotePC.probe(agentNames: []).contains("'sshd.exe', 'sshd-session.exe'"))
}

/// Free bytes, seconds and names of an agent, in the lines after the RAM.
private let detailLines = "\(ramLine)\ndisk 784000000000\nup 73440\nnames 0 20 2520 c2hlZC1jYW0=\nagents 4 0 System/20 4 claude.exe/21 4 codex.exe"
private let ramLine = "ram 4194304 33000000 34359738368"

@Test func anOfflinePCKeepsItsDetailsAndARestartLosesOnlyTheNames() async throws {
    let first = await run(PCRunner(clock: FakeClock(until: 60), line: detailLines) { $0 <= 20 })
    let offline = try #require(first[60]?.machines[1])
    #expect(!offline.online && offline.lastSeen == FakeClock.start + 20)
    #expect(offline.agents == 2 && offline.agentList == [Agent(name: "shed-cam", seconds: 2520), Agent(name: "codex")])
    // 33,000,000 KB usable and 4 GB free: what Task Manager calls in use, without the memory the hardware reserves.
    let texts = ["27.5 of 32 GB", "730 GB", "20h 24m"]
    #expect([offline.ramText, offline.diskText, offline.uptimeText] == texts)
    // What the file holds, read by the next start.
    let saved = try JSONDecoder().decode(Snapshot.self, from: JSONEncoder().encode(#require(first[60])))
    let restarted = try #require(await run(PCRunner(clock: FakeClock()) { _ in false }, saved: saved)[0]?.machines[1])
    #expect([restarted.ramText, restarted.diskText, restarted.uptimeText] == texts)
    #expect(restarted.agents == 2 && restarted.agentNames == nil)
}

@Test(arguments: ["disk\nup", "disk -1\nup -1", "disk 99999999999999999999\nup 1.5", "disk \u{0665}\nup \u{0665}"])
func aDetailThatCannotBeReadIsLeftOut(lines: String) async {
    let machine = await pcAfterOneSample("\(ramLine)\n\(lines)")
    #expect(machine?.online == true && machine?.diskText == nil && machine?.uptimeText == nil)
}

@Test(arguments: ["names", "names 0 20", "names 0 20 - ====", "names 0 20 - ", "names x", "names 1 20 - c2hlZC1jYW0="])
func aNameThatCannotBeReadLeavesTheProgram(line: String) async {
    let machine = await pcAfterOneSample("\(ramLine)\n\(line)\nagents 4 0 System/20 4 claude.exe")
    #expect(machine?.agents == 1 && machine?.agentNames == ["claude"])
}

/// Windows and each distribution have process numbers of their own.
@Test func aProcessNumberUsedTwiceKeepsItsOwnName() async {
    let machine = await pcAfterOneSample("\(ramLine)\nnames 0 20 60 c2hlZC1jYW0=,1 20 7200 cmVjaXBlLWJveA==\nagents 4 0 System/20 4 claude.exe|1 0 init/20 1 codex")
    #expect(machine?.agentList == [Agent(name: "shed-cam", seconds: 60), Agent(name: "recipe-box", seconds: 7200)])
}

/// The machine's own clock counted the seconds, so the made-up time of this Mac plays no part.
@Test(arguments: [
    ("0 20 5040 ", Agent(name: "claude", seconds: 5040)), ("0 20 - c2hlZC1jYW0=", Agent(name: "shed-cam")),
    ("0 20 -5 c2hlZC1jYW0=", Agent(name: "shed-cam", seconds: 0)), ("0 20 -5000 c2hlZC1jYW0=", Agent(name: "shed-cam")),
    ("0 20 1.5 c2hlZC1jYW0=", Agent(name: "claude")), ("0 20 9999999999999999999999 c2hlZC1jYW0=", Agent(name: "claude")),
])
func theTimeOfAnAgentIsReadApartFromItsName(entry: String, agent: Agent) async {
    let machine = await pcAfterOneSample("\(ramLine)\nnames \(entry)\nagents 4 0 System/20 4 claude.exe")
    #expect(machine?.agentList == [agent])
}
