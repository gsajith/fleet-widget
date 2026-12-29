import Foundation
import Testing

@testable import FleetCore

@Test func returnsMoreOutputThanAPipeHolds() async throws {
    let output = try await SystemCommandRunner().run("/usr/bin/seq", ["1", "50000"])
    #expect(output.hasSuffix("\n50000\n"))
}

@Test func aCommandThatFailsThrows() async {
    await #expect(throws: (any Error).self) { try await SystemCommandRunner().run("/usr/bin/false", []) }
    await #expect(throws: (any Error).self) { try await SystemCommandRunner().run("/no/such/tool", []) }
}

@Test(.timeLimit(.minutes(1))) func aCommandThatHangsIsStopped() async {
    await #expect(throws: (any Error).self) {
        try await SystemCommandRunner(timeout: 0.2).run("/bin/sleep", ["300"])
    }
}

@Test func readsTheMacItRunsOn() async throws {
    var snapshots: [Snapshot] = []
    await Collector(runner: SystemCommandRunner(), clock: FakeClock())
        .run { snapshot, _ in snapshots.append(snapshot) }
    let mac = try #require(snapshots.first?.machines.first)
    #expect(try (1...100).contains(#require(mac.ram).percent))
    #expect(mac.agents != nil)
}
