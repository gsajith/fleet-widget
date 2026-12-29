import Foundation
import Testing

@testable import FleetCore

/// A made-up Mac with 16 GB, or 1,048,576 pages of 16 KB.
/// Used: 300,000 anonymous - 20,000 purgeable + 100,000 wired + 40,000 compressed = 420,000 pages.
private let healthy = [
    "scutil": "Studio Laptop\n",
    "sysctl": "17179869184\n",
    "vm_stat": """
        Mach Virtual Memory Statistics: (page size of 16384 bytes)
        Pages free:                               20000.
        Pages active:                            300000.
        Pages inactive:                          290000.
        Pages wired down:                        100000.
        Pages purgeable:                          20000.
        "Translation faults":                1192661704.
        File-backed pages:                       290000.
        Anonymous pages:                         300000.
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
    #expect(try abs(#require(mac.ram) - 0.4005) < 0.0001)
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
