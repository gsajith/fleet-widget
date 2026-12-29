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
