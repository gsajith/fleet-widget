import Foundation
import Synchronization
import Testing

@testable import FleetCore

/// A healthy Mac with these processes, and a PC that prints `lines` for each sample.
private struct HermesRunner: CommandRunner {
    /// Process, parent, executable and arguments.
    var processes: [(pid: Int, parent: Int, path: String, arguments: String)] = []
    var lines: @Sendable () -> [String] = { [] }
    let inputs = Inputs()

    final class Inputs: Sendable { let all = Mutex<[String]>([]) }

    func run(_ executable: String, _ arguments: [String]) async throws -> String {
        guard executable.hasSuffix("/ps") else { return try await ScriptedRunner(answers: healthy).run(executable, arguments) }
        let full = arguments.last?.hasSuffix("command=") == true
        return processes.map { "\($0.pid) \($0.parent) \($0.path)\(full ? " " + $0.arguments : "")\n" }.joined()
    }

    func start(_ executable: String, _ arguments: [String], input: String) throws -> any RunningCommand {
        inputs.all.withLock { $0.append(input) }
        return Connection(lines: lines)
    }

    private struct Connection: RunningCommand {
        let lines: @Sendable () -> [String]
        func newLines() -> [String] { lines() }
        var ended: Bool { false }
        func stop() {}
    }
}

private func snapshots(
    _ runner: HermesRunner, _ json: String, clock: FakeClock = FakeClock(until: 5), saved: Snapshot? = nil
) async throws -> [Snapshot] {
    var result: [Snapshot] = []
    await Collector(runner: runner, clock: clock, config: try Config(json: Data(json.utf8)))
        .run(after: saved) { result.append($0) }
    return result
}

private let macConfig = #"{"thisMac": {"hermes": "hermes-courier"}}"#
private let pcConfig = #"{"machines": [{"ssh": "attic-pc", "hermes": "hermes-courier"}]}"#
private let ram = "ram 4194304 33000000 34359738368"
private let shell = (pid: 10, parent: 1, path: "/bin/zsh", arguments: "-l")

@Test(arguments: [
    ("/opt/hermes-courier", ""), ("/usr/bin/python3", "-m hermes-courier run"), ("/Applications/Hermes-Courier", ""),
])
func aNameOrACommandLineOnThisMacLightsHermes(path: String, arguments: String) async throws {
    let up = HermesRunner(processes: [shell, (20, 1, path, arguments)])
    #expect(try await snapshots(up, macConfig).last?.machines[0].hermes == true)
    #expect(try await snapshots(HermesRunner(processes: [shell]), macConfig).last?.machines[0].hermes == false)
    #expect(try await snapshots(up, "{}").last?.machines[0].hermes == nil)
}

@Test func thisAppAndWhatItStartedAreNotHermes() async throws {
    let app = Int(ProcessInfo.processInfo.processIdentifier)
    let runner = HermesRunner(processes: [
        (app, 1, "/Applications/FleetWidget", "hermes-courier"), (app + 1, app, "/bin/sh", "-c hermes-courier"),
        (app + 2, app + 1, "/usr/bin/ssh", "hermes-courier"),
    ])
    #expect(try await snapshots(runner, macConfig).last?.machines[0].hermes == false)
}

@Test func hermesDoesNotChangeTheAgentCount() async throws {
    let session = (pid: 30, parent: 10, path: "/opt/bin/claude", arguments: "")
    let hermes = [
        // Hermes itself runs under an agent's name, and starts another agent through a shell.
        (pid: 40, parent: 1, path: "/opt/bin/codex", arguments: "hermes-courier"),
        (pid: 41, parent: 40, path: "/bin/sh", arguments: "-c claude"), (pid: 42, parent: 41, path: "/opt/bin/claude", arguments: ""),
    ]
    let down = try await snapshots(HermesRunner(processes: [shell, session]), macConfig).last?.machines[0]
    let up = try await snapshots(HermesRunner(processes: [shell, session] + hermes), macConfig).last?.machines[0]
    #expect(down?.hermes == false && up?.hermes == true)
    #expect(down?.agents == 1 && up?.agents == 1)
}

@Test func theStateOnAPCFollowsWithinTenSeconds() async throws {
    // The PC answers every 5 seconds. Hermes starts at 20 seconds and stops at 60.
    let clock = FakeClock(until: 100)
    let runner = HermesRunner(lines: {
        let seconds = clock.now.timeIntervalSince(FakeClock.start)
        return [ram, "hermes \((20..<60).contains(seconds) ? 1 : 0)"]
    })
    let states = try await snapshots(runner, pcConfig, clock: clock)
        .map { ($0.takenAt.timeIntervalSince(FakeClock.start), $0.machines[1].hermes) }
    #expect(states.first?.1 == nil)
    #expect(states.filter { $0.1 == true }.map(\.0) == Array(stride(from: 20, to: 60, by: 5)))
    #expect(states.last?.1 == false)
}

@Test(arguments: ["hermes", "hermes 2", "hermes yes", "xhermes 1", "hermes 1 1"])
func aGarbledHermesLineChangesNothing(line: String) async throws {
    let machine = try await snapshots(HermesRunner(lines: { [ram, line] }), pcConfig).last?.machines[1]
    #expect(machine?.online == true)
    #expect(machine?.hermes == nil)
}

@Test func aPCWithoutTheSettingIsNotAskedAndShowsNoOldState() async throws {
    let runner = HermesRunner(lines: { [ram] })
    let saved = try await snapshots(HermesRunner(lines: { [ram, "hermes 1"] }), pcConfig).last
    #expect(saved?.machines[1].hermes == true)
    let machine = try await snapshots(runner, #"{"machines": [{"ssh": "attic-pc"}]}"#, saved: saved).last?.machines[1]
    #expect(machine?.hermes == nil)
    #expect(runner.inputs.all.withLock { $0 } == [RemotePC.probe()])
    #expect(!RemotePC.probe().contains("hermes"))
}

/// PowerShell takes a curly quote for a straight one, so doubling quotes would not be enough.
@Test func theNameReachesThePCAsDataOnly() async throws {
    let name = "it's ’); Stop-Computer; $(\"x\") `n é"
    let probe = RemotePC.probe(hermes: name)
    #expect(!probe.contains("Stop-Computer") && !probe.contains("’") && !probe.contains("\n"))
    let data = try #require(probe.firstMatch(of: /FromBase64String\('([A-Za-z0-9+\/=]+)'\)/)?.1)
    #expect(Data(base64Encoded: String(data)) == Data(name.utf8))
    // Nothing else in the script depends on the name.
    #expect(probe.replacing(data, with: "") == RemotePC.probe(hermes: "x").replacing("eA==", with: ""))
}

@Test func theSavedSnapshotHoldsNoProcessNameOrCommandLine() async throws {
    let runner = HermesRunner(processes: [shell, (20, 1, "/usr/bin/python3", "hermes-courier --token abc")])
    let snapshot = try #require(try await snapshots(runner, macConfig).last)
    let saved = String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self)
    #expect(!saved.contains("courier") && !saved.contains("python") && !saved.contains("token"))
}

@Test func aSnapshotFromBeforeHermesStillOpens() throws {
    let json = #"{"takenAt": 0, "machines": [{"name": "Attic PC", "kind": "desktop", "online": true}]}"#
    #expect(try JSONDecoder().decode(Snapshot.self, from: Data(json.utf8)).machines[0].hermes == nil)
}
