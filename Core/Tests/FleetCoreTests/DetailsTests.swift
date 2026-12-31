import Foundation
import Testing

@testable import FleetCore

// Disk free, uptime and the agents by name, on this Mac and from a PC's lines.

private let sessions = "1 0 /sbin/launchd\n20 1 claude\n21 20 /bin/zsh\n22 21 codex\n30 1 /opt/tools/codex\n40 1 claude\n50 1 claude\n"

private func mac(_ files: MacFiles, boot: String = "{ sec = 1799456398, usec = 751181 } Sun Dec 20 18:18:41 2026\n") async -> Snapshot? {
    var answers = healthy
    answers["ps"] = sessions
    answers["sysctl kern.boottime"] = boot
    var result: Snapshot?
    await Collector(runner: ScriptedRunner(answers: answers), clock: FakeClock(), files: files).run { result = $0 }
    return result
}

private let files = MacFiles(
    freeDisk: { 412_999_999_999 },
    folder: { [20: "/Users/me/one", 30: "/Users/me/recipe-box", 40: "/Users/me/shed-cam"][$0] },
    sessionRecord: {
        // FakeClock starts at 1,800,000,000 seconds. The name of 40 has no time.
        [
            20: #"{"name": "Fix the\nlogin redirect", "cwd": "/Users/me/one", "startedAt": 1799990000000, "nameSince": 1799997480999}"#,
            40: #"{"name": " ", "cwd": "/Users/me/old", "nameSince": "soon", "startedAt": 1799990000000}"#,
            22: #"{"name": "Inside another agent"}"#, 50: "{",
        ][$0].map { Data($0.utf8) }
    },
    started: { [20: FakeClock.start, 30: FakeClock.start - 420, 40: FakeClock.start][$0] })

@Test func thisMacHasItsDiskUptimeAndAgentsByName() async throws {
    let machine = try #require(await mac(files)?.machines.first)
    #expect(machine.diskText == "412 GB")
    #expect(machine.uptimeText == "6d 7h")
    #expect(machine.ramText == "9.6 of 16 GB")
    // A name, its folder, its folder again, and nothing but the program.
    #expect(machine.agentNames == ["Fix the login redirect", "recipe-box", "shed-cam", "claude"])
    #expect(machine.agentNames?.count == machine.agents)
    // Since its name, since its process, since its session, and unknown.
    #expect(machine.agentList?.map(\.timeText) == ["41m", "7m", "2.7h", nil])
}

@Test func aFailedReadLeavesItsFigureOut() async {
    let none = MacFiles(freeDisk: { nil }, folder: { _ in nil }, sessionRecord: { _ in nil }, started: { _ in nil })
    let machine = await mac(none, boot: "?")?.machines.first
    #expect(machine?.diskText == nil && machine?.uptimeText == nil)
    #expect(machine?.agentList == ["claude", "codex", "claude", "claude"].map { Agent(name: $0) })
    #expect(machine?.ram?.percent == 60)
}

@Test func theSavedSnapshotHoldsNoAgentNameOrTime() async throws {
    let snapshot = try #require(await mac(files))
    let data = try JSONEncoder().encode(snapshot)
    for word in ["login", "recipe", "shed", "claude", "codex", "seconds"] { #expect(!String(decoding: data, as: UTF8.self).contains(word)) }
    let read = try JSONDecoder().decode(Snapshot.self, from: data).machines[0]
    #expect(read.agents == 4 && read.agentList == nil)
    #expect(read.diskFreeGB == 412 && read.uptime == snapshot.machines[0].uptime)
}

@Test(arguments: [(0, "0m"), (59, "0m"), (3600, "1h"), (90_061, "1d 1h 1m")])
func theUptimeCountsWholeMinutes(seconds: Int, text: String) {
    #expect(Machine(name: "Attic PC", kind: .desktop, online: true, uptime: seconds).uptimeText == text)
}

@Test(arguments: [
    (0, "0m", "0 minutes"), (119, "1m", "1 minute"), (3599, "59m", "59 minutes"), (3600, "1.0h", "1.0 hours"),
    (5040, "1.4h", "1.4 hours"), (7199, "1.9h", "1.9 hours"), (35_999, "9.9h", "9.9 hours"), (36_000, "10h", "10 hours"),
    (46_799, "12h", "12 hours"), (4_500_000, "1250h", "1250 hours"),
] as [(Int, String, String)])
func theTimeOnATaskIsInMinutesAndThenInHours(seconds: Int, text: String, spoken: String) {
    let agent = Agent(name: "shed-cam", seconds: seconds)
    #expect(agent.timeText == text && agent.spokenTime == spoken)
}

@Test func anAgentWithoutAKnownStartHasNoTime() {
    // A clock corrected a moment ago can put the start a little ahead.
    #expect(Agent(name: "shed-cam", seconds: -60).timeText == "0m")
    for unknown in [nil, -61] as [Int?] {
        let agent = Agent(name: "shed-cam", seconds: unknown)
        #expect(agent.timeText == nil && agent.spokenTime == nil)
    }
}

/// It started with this process.
@Test func theStartOfARealProcessIsFound() throws {
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sleep")
    process.arguments = ["60"]
    try process.run()
    defer { process.terminate() }
    #expect(abs(try #require(MacFiles.real.started(Int(process.processIdentifier))).timeIntervalSinceNow) < 30)
    #expect(MacFiles.real.started(-1) == nil)
}

@Test func charactersThatOnlyChangeOthersAreLeftOut() {
    #expect(oneLine("\u{202E}shed\u{200B}-cam\t👩‍🌾 ") == "shed-cam 👩‍🌾")
    #expect(oneLine("\u{200B}\n") == nil)
}

/// A field missing from the list of saved ones would be lost without an error.
@Test func theAgentsAreTheOnlyThingNotSaved() throws {
    var machine = Machine(
        name: "Attic PC", kind: .desktop, online: true, ram: Memory(used: 1, installed: 2), vram: Memory(used: 1, installed: 2),
        agents: 1, lastSeen: FakeClock.start, picture: "attic.png", diskFreeGB: 3, ramInUse: 4, uptime: 5, fix: "Needs an SSH key",
        agentList: [Agent(name: "shed-cam", seconds: 60)], problem: "A made-up problem.")
    #expect(Mirror(reflecting: machine).children.allSatisfy { "\($0.value)" != "nil" })
    let read = try JSONDecoder().decode(Machine.self, from: JSONEncoder().encode(machine))
    machine.agentList = nil
    #expect(read == machine)
}
