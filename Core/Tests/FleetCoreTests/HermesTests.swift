import Foundation
import Testing

@testable import FleetCore

// Hermes on this Mac counts as one agent. RemoteAgentsTests covers a PC.

/// A healthy Mac with these processes. Without `readsArguments`, `ps` fails when it is asked for them.
private struct HermesRunner: CommandRunner {
    var processes: [(pid: Int, parent: Int, path: String, arguments: String)]
    var readsArguments = true

    func run(_ executable: String, _ arguments: [String]) async throws -> String {
        guard executable.hasSuffix("/ps") else { return try await ScriptedRunner(answers: healthy).run(executable, arguments) }
        let full = arguments.last?.hasSuffix("command=") == true
        if full, !readsArguments { throw CocoaError(.fileReadUnknown) }
        return processes.map { "\($0.pid) \($0.parent) \($0.path)\(full ? " " + $0.arguments : "")\n" }.joined()
    }

    func start(_ executable: String, _ arguments: [String], input: String) throws -> any RunningCommand {
        throw CocoaError(.featureUnsupported)
    }
}

private func agents(_ runner: HermesRunner, _ json: String = #"{"thisMac": {"hermes": "hermes-courier"}}"#) async throws -> Int? {
    var mac: Machine?
    await Collector(runner: runner, clock: FakeClock(), config: try Config(json: Data(json.utf8))).run { mac = $0.machines[0] }
    return try #require(mac).agents
}

private let session = [
    (pid: 10, parent: 1, path: "/bin/zsh", arguments: "-l"), (pid: 11, parent: 10, path: "/opt/bin/claude", arguments: ""),
]

@Test(arguments: [
    ("/opt/hermes-courier", ""), ("/usr/bin/python3", "-m hermes-courier run"), ("/Applications/Hermes-Courier", ""),
    // Under an agent's name it is still one agent.
    ("/opt/bin/codex", "hermes-courier"),
])
func hermesIsOneMoreAgent(path: String, arguments: String) async throws {
    #expect(try await agents(HermesRunner(processes: session)) == 1)
    #expect(try await agents(HermesRunner(processes: session + [(20, 1, path, arguments)])) == 2)
}

@Test func severalHermesProcessesAndWhatTheyStartedAreOneAgent() async throws {
    let hermes = [
        (pid: 20, parent: 1, path: "/usr/bin/python3", arguments: "hermes-courier"),
        (pid: 21, parent: 1, path: "/usr/bin/python3", arguments: "hermes-courier worker"),
        (pid: 22, parent: 21, path: "/bin/sh", arguments: "-c claude"), (pid: 23, parent: 22, path: "/opt/bin/claude", arguments: ""),
    ]
    #expect(try await agents(HermesRunner(processes: session + hermes)) == 2)
}

@Test func withoutTheSettingHermesIsNotCounted() async throws {
    #expect(try await agents(HermesRunner(processes: session + [(20, 1, "/opt/hermes-courier", "")]), "{}") == 1)
}

@Test func thisAppAndWhatItStartedAreNotHermes() async throws {
    let app = Int(ProcessInfo.processInfo.processIdentifier)
    let own = [
        (pid: app, parent: 1, path: "/Applications/FleetWidget", arguments: "hermes-courier"),
        (pid: app + 1, parent: app, path: "/bin/sh", arguments: "-c hermes-courier"),
        (pid: app + 2, parent: app + 1, path: "/usr/bin/ssh", arguments: "hermes-courier"),
    ]
    #expect(try await agents(HermesRunner(processes: session + own)) == 1)
}

/// Rather than a count that is one too low.
@Test func unreadableCommandLinesLeaveTheCountOut() async throws {
    #expect(try await agents(HermesRunner(processes: session, readsArguments: false)) == nil)
    #expect(try await agents(HermesRunner(processes: session, readsArguments: false), "{}") == 1)
}

/// PowerShell takes a curly quote for a straight one, so doubling quotes would not be enough.
@Test func theNameReachesThePCAsDataOnly() throws {
    let name = "it's ’); Stop-Computer; $(\"x\") `n é"
    let probe = RemotePC.probe(agentNames: [], hermes: name)
    #expect(!probe.contains("Stop-Computer") && !probe.contains("’") && !probe.contains("\n"))
    let data = try #require(probe.firstMatch(of: /FromBase64String\('([A-Za-z0-9+\/=]+)'\)/)?.1)
    #expect(Data(base64Encoded: String(data)) == Data(name.utf8))
    // Nothing else in the script depends on the name.
    #expect(probe.replacing(data, with: "") == RemotePC.probe(agentNames: [], hermes: "x").replacing("eA==", with: ""))
}
