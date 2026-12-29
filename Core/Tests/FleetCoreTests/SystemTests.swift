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

/// Such as a script that runs the real command: that one holds the output open after the script is gone.
@Test func aCommandThatHangsBehindAScriptIsStopped() async {
    let started = ContinuousClock.now
    await #expect(throws: (any Error).self) {
        try await SystemCommandRunner(timeout: 0.2).run("/bin/sh", ["-c", "sleep 150; echo"])
    }
    #expect(ContinuousClock.now - started < .seconds(140))
}

@Test func readsTheMacItRunsOn() async throws {
    var snapshots: [Snapshot] = []
    // Without detection, which would ask the real Tailscale.
    await Collector(runner: SystemCommandRunner(), clock: FakeClock(), config: try Config(json: Data(#"{"detect": false}"#.utf8)))
        .run { snapshots.append($0) }
    let mac = try #require(snapshots.first?.machines.first)
    #expect(try (1...100).contains(#require(mac.ram).percent))
    #expect(mac.agents != nil)
}

/// Waits up to 10 seconds for a long command to get somewhere.
private func eventually(_ condition: () -> Bool) async throws -> Bool {
    for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
    return condition()
}

@Test func aLongCommandGetsItsInputAndHandsOverWholeLines() async throws {
    let command = try SystemCommandRunner().start(
        "/bin/sh", ["-c", "cat; printf 'half'; sleep 1; echo ' line'"], input: "it's $HOME")
    var lines: [String] = []
    #expect(try await eventually { lines += command.newLines(); return command.ended })
    lines += command.newLines()
    #expect(lines == ["it's $HOME", "half line"])
}

/// `ssh` says there why it could not connect. Only the end is kept.
@Test func aLongCommandHandsOverTheEndOfItsErrors() async throws {
    let command = try SystemCommandRunner().start(
        "/bin/sh", ["-c", "seq 1 20000 >&2; echo 'Host key verification failed.' >&2; echo out"], input: "")
    #expect(try await eventually { command.ended && command.errors.hasSuffix("Host key verification failed.\n") })
    #expect(command.errors.utf8.count == 4096)
    #expect(command.newLines() == ["out"])
}

@Test func stoppingALongCommandEndsItsProcess() async throws {
    let command = try SystemCommandRunner().start("/bin/sh", ["-c", "echo $$; exec sleep 300"], input: "")
    var pid: pid_t?
    #expect(try await eventually { pid = command.newLines().first.flatMap { pid_t($0) } ?? pid; return pid != nil })
    #expect(!command.ended)
    command.stop()
    #expect(try await eventually { command.ended && kill(pid!, 0) != 0 })
}
