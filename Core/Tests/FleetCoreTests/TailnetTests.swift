import Foundation
import Synchronization
import Testing

@testable import FleetCore

/// A made-up answer of `tailscale status --json`, with only the fields the app reads and a few it does not.
private func status(_ peers: [(name: String, os: String)], state: String = "Running", tailnet: String = "made-up.ts.net") -> String {
    var list: [String: Any] = [:]
    for (index, peer) in peers.enumerated() {
        list["nodekey:\(index)"] = ["DNSName": peer.name, "OS": peer.os, "HostName": "never used", "Online": true]
    }
    let status: [String: Any] = [
        "BackendState": state, "MagicDNSSuffix": tailnet, "Peer": list,
        "Self": ["DNSName": "studio-laptop.\(tailnet).", "OS": "macOS"],
    ]
    return String(decoding: try! JSONSerialization.data(withJSONObject: status), as: UTF8.self)
}

private let shed = (name: "shed-pc.made-up.ts.net.", os: "windows")
private let porch = (name: "porch-laptop.made-up.ts.net.", os: "macOS")
private let cellar = (name: "cellar-box.made-up.ts.net.", os: "linux")

@Test func theTailnetsComputersAreListedWithoutPhonesTabletsAndThisMac() {
    let answer = status([
        shed, porch, cellar, ("pocket-phone.made-up.ts.net.", "iOS"), ("sofa-tablet.made-up.ts.net.", "iOS"),
        ("old-phone.made-up.ts.net.", "android"), ("tv.made-up.ts.net.", "tvOS"), ("what.made-up.ts.net.", ""),
    ])
    #expect(
        Tailnet.computers(in: answer) == [
            Detected(name: "cellar-box", system: "Linux")!, Detected(name: "porch-laptop", system: "macOS")!,
            Detected(name: "shed-pc", system: "Windows")!,
        ])
}

@Test func machinesOutsideTheTailnetAreLeftOut() {
    let answer = status([("se-wg-001.mullvad.ts.net.", "linux"), ("friend-pc.other.ts.net.", "windows"), ("made-up.ts.net.", "linux")])
    #expect(Tailnet.computers(in: answer) == [])
}

private let oddNames = [
    "-oProxyCommand=touch", "two words", "it's", "a\"b", "a;b", "$(id)", "`id`", "a@b", "a\nb", "a/b", "%h", "caf\u{e9}", "",
]

@Test(arguments: oddNames) func aNameThatIsNoHostNameIsNotListed(name: String) {
    #expect(Tailnet.computers(in: status([(name + ".made-up.ts.net.", "linux"), shed]))?.map(\.name) == ["shed-pc"])
}

@Test(arguments: ["", "not json", "[]", "{}", status([shed], state: "NeedsLogin"), status([shed], state: "Stopped"), status([shed], tailnet: "")])
func withoutASignedInTailscaleThereIsNoList(answer: String) {
    #expect(Tailnet.computers(in: answer) == nil)
}

@Test func aTailnetOfOneHasAnEmptyList() {
    #expect(Tailnet.computers(in: #"{"BackendState": "Running", "MagicDNSSuffix": "made-up.ts.net", "Peer": null}"#) == [])
}

/// This Mac with a tailnet. Every machine that `ssh` is started for answers, or fails with `error`.
private final class TailnetRunner: CommandRunner {
    let clock: FakeClock
    /// What `tailscale` prints at this second. Nil is a Mac without it.
    let status: @Sendable (TimeInterval) -> String?
    let error: String?
    let started = Mutex<[[String]]>([])
    let startedAt = Mutex<[TimeInterval]>([])
    let stopped = Mutex<[String]>([])
    let commands = Mutex<[[String]]>([])

    init(clock: FakeClock, error: String? = nil, status: @escaping @Sendable (TimeInterval) -> String?) {
        (self.clock, self.error, self.status) = (clock, error, status)
    }

    func run(_ executable: String, _ arguments: [String]) async throws -> String {
        guard executable.lowercased().hasSuffix("tailscale") else {
            return try await ScriptedRunner(answers: healthy).run(executable, arguments)
        }
        commands.withLock { $0.append([executable] + arguments) }
        guard let answer = status(clock.now.timeIntervalSince(FakeClock.start)) else { throw CocoaError(.executableNotLoadable) }
        return answer
    }

    func start(_ executable: String, _ arguments: [String], input: String) throws -> any RunningCommand {
        started.withLock { $0.append([executable] + arguments) }
        startedAt.withLock { $0.append(clock.now.timeIntervalSince(FakeClock.start)) }
        return Connection(runner: self, host: arguments[arguments.count - 2])
    }

    /// The hosts in the order `ssh` was started for them.
    var hosts: [String] { started.withLock { $0.map { $0[$0.count - 2] } } }

    private struct Connection: RunningCommand {
        let runner: TailnetRunner
        let host: String
        func newLines() -> [String] { runner.error == nil ? ["ram 4194304 33000000 34359738368"] : [] }
        var errors: String { runner.error ?? "" }
        var ended: Bool { runner.error != nil }
        func stop() { runner.stopped.withLock { $0.append(host) } }
    }
}

/// The snapshots by the second they were taken. `picks` says what the widgets show at a second.
private func run(
    _ runner: TailnetRunner, config: String = "{}", saved: Snapshot? = nil, picks: @escaping @Sendable (TimeInterval) -> Set<String>? = { _ in [] }
) async throws -> [TimeInterval: Snapshot] {
    let clock = runner.clock
    var result: [TimeInterval: Snapshot] = [:]
    await Collector(
        runner: runner, clock: clock, config: try Config(json: Data(config.utf8)),
        picks: { picks(clock.now.timeIntervalSince(FakeClock.start)) }
    ).run(after: saved) { result[$0.takenAt.timeIntervalSince(FakeClock.start)] = $0 }
    return result
}

private let allThree = status([shed, porch, cellar])

@Test func noDetectedMachineIsContactedUntilAWidgetPicksIt() async throws {
    let runner = TailnetRunner(clock: FakeClock(until: 65)) { _ in allThree }
    let snapshots = try await run(runner, config: #"{"machines": [{"name": "Attic PC", "ssh": "attic-pc", "os": "windows"}]}"#)
    #expect(snapshots[65]?.detected?.map(\.name) == ["cellar-box", "porch-laptop", "shed-pc"])
    #expect(snapshots[65]?.machines.map(\.name) == ["Studio Laptop", "Attic PC"])
    #expect(runner.hosts == ["attic-pc"])
}

@Test func onlyThePickedMachineIsContactedAndOnlyWhileItIsPicked() async throws {
    let runner = TailnetRunner(clock: FakeClock(until: 60)) { _ in allThree }
    // A widget can also hold a name that is in no tailnet.
    let snapshots = try await run(runner) { (10..<30).contains($0) ? ["shed-pc", "gone-pc", "-oProxyCommand=touch"] : [] }
    #expect(runner.hosts == ["shed-pc"])
    #expect(snapshots[5]?.machines.count == 1)
    #expect(snapshots[15]?.machines.last?.name == "shed-pc")
    #expect(snapshots[15]?.machines.last?.online == true)
    #expect(runner.stopped.withLock { $0 } == ["shed-pc"])
    #expect(snapshots[30]?.machines.count == 1)
}

@Test func aPickedMachineGetsTheSameSSHOptionsAndItsNameAsOneArgument() async throws {
    let runner = TailnetRunner(clock: FakeClock()) { _ in allThree }
    _ = try await run(runner, config: #"{"machines": [{"ssh": "attic-pc", "os": "windows"}]}"#) { _ in ["shed-pc"] }
    let starts = runner.started.withLock { $0 }
    try #require(starts.count == 2)
    // Before the last one, which is the command for the machine.
    #expect(starts[1].suffix(3).prefix(2) == ["--", "shed-pc"])
    #expect(starts[1].contains("BatchMode=yes") && starts[1].contains("StrictHostKeyChecking=yes"))
    #expect(starts[0].map { $0 == "attic-pc" ? "shed-pc" : $0 } == starts[1])
}

/// Tailscale can be wrong, and only the command for a PC is safe on every system.
@Test func onlyAPickedPCGetsItsProbeWithoutAQuestion() async throws {
    let runner = TailnetRunner(clock: FakeClock()) { _ in allThree }
    _ = try await run(runner) { _ in ["cellar-box", "porch-laptop", "shed-pc"] }
    #expect(runner.started.withLock { $0.map(\.last) } == [RemoteSystem.question, RemoteSystem.question, RemoteSystem.windows.command])
}

/// Also when the odd name was saved by an earlier run and a widget holds it.
@Test(arguments: oddNames) func anOddNameNeverReachesSSH(name: String) async throws {
    let runner = TailnetRunner(clock: FakeClock(until: 10)) { $0 == 0 ? nil : status([(name + ".made-up.ts.net.", "windows")]) }
    let json = try JSONSerialization.data(withJSONObject: [
        "takenAt": 0, "machines": [], "detected": [["name": name, "system": "Windows"]],
    ])
    let saved = try JSONDecoder().decode(Snapshot.self, from: json)
    #expect(saved.detected?.first?.name == name)
    _ = try await run(runner, saved: saved) { _ in [name] }
    #expect(runner.hosts == [])
}

@Test func theConfigWinsOverADetectedMachine() async throws {
    let runner = TailnetRunner(clock: FakeClock(until: 5)) { _ in
        status([shed, porch, cellar, ("Studio-Laptop.made-up.ts.net.", "macOS")])
    }
    let config = #"""
        {"thisMac": {"name": "studio-laptop"}, "machines": [{"name": "Shed", "ssh": "Shed-PC"},
        {"name": "Porch", "ssh": "me@porch-laptop.made-up.ts.net"}, {"name": "cellar-box", "ssh": "other"}]}
        """#
    let snapshots = try await run(runner, config: config) { _ in ["shed-pc", "porch-laptop", "cellar-box", "Studio-Laptop"] }
    #expect(snapshots[5]?.detected == [])
    #expect(snapshots[5]?.machines.map(\.name) == ["studio-laptop", "Shed", "Porch", "cellar-box"])
    #expect(runner.hosts == ["Shed-PC", "me@porch-laptop.made-up.ts.net", "other"])
}

@Test func detectionCanBeTurnedOff() async throws {
    let earlier = TailnetRunner(clock: FakeClock()) { _ in allThree }
    let saved = try await run(earlier) { _ in ["shed-pc"] }[0]
    let runner = TailnetRunner(clock: FakeClock(until: 5)) { _ in allThree }
    let snapshots = try await run(runner, config: #"{"detect": false}"#, saved: saved) { _ in ["shed-pc"] }
    #expect(runner.commands.withLock { $0 } == [])
    #expect(runner.hosts == [])
    #expect(snapshots[5]?.detected == nil)
    #expect(snapshots[5]?.machines.count == 1)
}

@Test(arguments: [nil, status([shed], state: "NeedsLogin")]) func withoutTailscaleNothingChanges(answer: String?) async throws {
    let runner = TailnetRunner(clock: FakeClock(until: 5)) { _ in answer }
    let snapshot = try #require(try await run(runner) { _ in ["shed-pc"] }[5])
    #expect(snapshot.machines.map(\.name) == ["Studio Laptop"])
    #expect(snapshot.detected == nil && snapshot.problem == nil)
    #expect(runner.hosts == [])
}

@Test func theTailnetIsReadOnceAMinuteAndOnlyRead() async throws {
    let runner = TailnetRunner(clock: FakeClock(until: 125)) { $0 < 60 ? status([shed]) : allThree }
    let snapshots = try await run(runner)
    #expect(runner.commands.withLock { $0 } == Array(repeating: ["/usr/local/bin/tailscale", "status", "--json"], count: 3))
    #expect(snapshots[55]?.detected?.count == 1)
    #expect(snapshots[60]?.detected?.count == 3)
}

@Test func aPickedMachineStaysWhenTailscaleStopsAndAfterARestart() async throws {
    let runner = TailnetRunner(clock: FakeClock(until: 70)) { $0 < 60 ? allThree : nil }
    let snapshots = try await run(runner) { _ in ["shed-pc"] }
    #expect(snapshots[70]?.machines.last?.name == "shed-pc")
    // What the picker lists: the machine that a widget shows, and none of the others.
    #expect(snapshots[70]?.detected?.map(\.name) == ["shed-pc"])
    // Tailscale is off at the restart and on again a minute later. Until then no other network is asked for the name.
    let second = TailnetRunner(clock: FakeClock(until: 60)) { $0 < 60 ? nil : allThree }
    let after = try await run(second, saved: snapshots[70]) { _ in ["shed-pc"] }
    #expect(second.startedAt.withLock { $0 } == [60])
    #expect(after[55]?.machines.last?.name == "shed-pc")
    #expect(after[0]?.machines.last?.ram?.installedGB == 32)
}

@Test func withoutAnAnswerAboutThePicksNothingIsContactedAndNothingIsLost() async throws {
    let runner = TailnetRunner(clock: FakeClock(until: 60)) { _ in allThree }
    let snapshots = try await run(runner) { $0 < 10 || $0 >= 50 ? ["shed-pc"] : nil }
    #expect(runner.stopped.withLock { $0 } == ["shed-pc"])
    #expect(runner.hosts == ["shed-pc", "shed-pc"])
    #expect(snapshots[45]?.machines.last?.seen()?.hasPrefix("Last seen") == true)
    #expect(snapshots[45]?.machines.last?.ram?.installedGB == 32)
    // A start before the first answer.
    let second = TailnetRunner(clock: FakeClock(until: 5)) { _ in allThree }
    let after = try await run(second, saved: snapshots[45]) { _ in nil }
    #expect(second.hosts == [])
    #expect(after[5]?.machines.last?.lastSeen == snapshots[45]?.machines.last?.lastSeen)
}

@Test func aMachinePickedAgainHasItsFiguresBack() async throws {
    let runner = TailnetRunner(clock: FakeClock(until: 20)) { _ in allThree }
    let snapshots = try await run(runner) { $0 == 10 ? [] : ["shed-pc"] }
    #expect(snapshots[10]?.machines.count == 1)
    #expect(snapshots[15]?.machines.last?.ram?.installedGB == 32)
}

@Test(arguments: [
    ("No ED25519 host key is known for shed-pc and you have requested strict checking.\nHost key verification failed.\n", "Check its host key"),
    ("@    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @\nHost key verification failed.\n", "Check its host key"),
    ("me@shed-pc: Permission denied (publickey,password,keyboard-interactive).\n", "Needs an SSH key"),
    ("Received disconnect from 100.64.0.9 port 22:2: Too many authentication failures\n", "Needs an SSH key"),
    ("ssh: connect to host shed-pc port 22: Connection refused\n", "Turn on SSH server"),
    ("ssh: connect to host shed-pc port 22: Operation timed out\n", "Not reached yet"),
    ("", "Not reached yet"),
])
func aDetectedMachineThatSSHCannotEnterSaysWhatToDo(error: String, text: String) async throws {
    let runner = TailnetRunner(clock: FakeClock(until: 5), error: error) { _ in allThree }
    let machine = try #require(try await run(runner) { _ in ["shed-pc"] }[5]?.machines.last)
    #expect(machine.seen() == text)
    #expect(machine.sentence() == "shed-pc, offline, \(text)")
    // The widget reads it from the saved file.
    #expect(try JSONDecoder().decode(Machine.self, from: JSONEncoder().encode(machine)).seen() == text)
}

@Test func aMachineOfTheConfigKeepsItsOwnWords() async throws {
    let runner = TailnetRunner(clock: FakeClock(until: 5), error: "Host key verification failed.\n") { _ in nil }
    let snapshots = try await run(runner, config: #"{"machines": [{"ssh": "attic-pc"}]}"#)
    #expect(snapshots[5]?.machines.last?.seen() == "Not reached yet")
}
