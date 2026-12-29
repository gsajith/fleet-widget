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
        [
            20: #"{"name": "Fix the\nlogin redirect", "cwd": "/Users/me/one"}"#, 40: #"{"name": " ", "cwd": "/Users/me/old"}"#,
            22: #"{"name": "Inside another agent"}"#, 50: "{",
        ][$0].map { Data($0.utf8) }
    })

@Test func thisMacHasItsDiskUptimeAndAgentsByName() async throws {
    let machine = try #require(await mac(files)?.machines.first)
    #expect(machine.diskText == "412 GB")
    #expect(machine.uptimeText == "6d 7h")
    #expect(machine.ramText == "9.6 of 16 GB")
    // A name, its folder, its folder again, and nothing but the program.
    #expect(machine.agentNames == ["Fix the login redirect", "recipe-box", "shed-cam", "claude"])
    #expect(machine.agentNames?.count == machine.agents)
}

@Test func aFailedReadLeavesItsFigureOut() async {
    let none = MacFiles(freeDisk: { nil }, folder: { _ in nil }, sessionRecord: { _ in nil })
    let machine = await mac(none, boot: "?")?.machines.first
    #expect(machine?.diskText == nil && machine?.uptimeText == nil)
    #expect(machine?.agentNames == ["claude", "codex", "claude", "claude"])
    #expect(machine?.ram?.percent == 60)
}

@Test func theSavedSnapshotHoldsNoAgentName() async throws {
    let snapshot = try #require(await mac(files))
    let data = try JSONEncoder().encode(snapshot)
    for word in ["login", "recipe", "shed", "claude", "codex"] { #expect(!String(decoding: data, as: UTF8.self).contains(word)) }
    let read = try JSONDecoder().decode(Snapshot.self, from: data).machines[0]
    #expect(read.agents == 4 && read.agentNames == nil)
    #expect(read.diskFreeGB == 412 && read.uptime == snapshot.machines[0].uptime)
}

@Test(arguments: [(0, "0m"), (59, "0m"), (3600, "1h"), (90_061, "1d 1h 1m")])
func theUptimeCountsWholeMinutes(seconds: Int, text: String) {
    #expect(Machine(name: "Attic PC", kind: .desktop, online: true, uptime: seconds).uptimeText == text)
}

@Test func charactersThatOnlyChangeOthersAreLeftOut() {
    #expect(oneLine("\u{202E}shed\u{200B}-cam\t👩‍🌾 ") == "shed-cam 👩‍🌾")
    #expect(oneLine("\u{200B}\n") == nil)
}

/// A field missing from the list of saved ones would be lost without an error.
@Test func theNamesAreTheOnlyThingNotSaved() throws {
    var machine = Machine(
        name: "Attic PC", kind: .desktop, online: true, ram: Memory(used: 1, installed: 2), vram: Memory(used: 1, installed: 2),
        agents: 1, lastSeen: FakeClock.start, picture: "attic.png", diskFreeGB: 3, ramInUse: 4, uptime: 5, fix: "Needs an SSH key",
        agentNames: ["shed-cam"], problem: "A made-up problem.")
    #expect(Mirror(reflecting: machine).children.allSatisfy { "\($0.value)" != "nil" })
    let read = try JSONDecoder().decode(Machine.self, from: JSONEncoder().encode(machine))
    machine.agentNames = nil
    #expect(read == machine)
}
