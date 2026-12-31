import Foundation
import Synchronization
import Testing

@testable import FleetCore

// How the app finds out what a remote machine runs, and what it does with the answer.

/// Machines that answer the question with these lines and then print `sample` for any probe they can run.
private final class Remote: CommandRunner {
    /// What the machine runs at a time. Nil while it cannot be reached.
    let system: @Sendable (TimeInterval) -> RemoteSystem?
    let clock: FakeClock
    let sample: String
    /// Without, the shell prints something that names no system.
    let answersTheQuestion: Bool
    /// Whether `ssh` itself does not start.
    let startsFail = Mutex(false)
    let commands = Mutex<[(at: TimeInterval, command: String, input: String)]>([])

    init(until end: TimeInterval, sample: String = "ram 4194304 16777216 17179869184", answersTheQuestion: Bool = true, system: @escaping @Sendable (TimeInterval) -> RemoteSystem?) {
        (clock, self.sample, self.answersTheQuestion, self.system) = (FakeClock(until: end), sample, answersTheQuestion, system)
    }

    func run(_ executable: String, _ arguments: [String]) async throws -> String {
        try await ScriptedRunner(answers: healthy).run(executable, arguments)
    }

    func start(_ executable: String, _ arguments: [String], input: String) throws -> any RunningCommand {
        if startsFail.withLock({ $0 }) { throw CocoaError(.executableNotLoadable) }
        let now = clock.now.timeIntervalSince(FakeClock.start)
        commands.withLock { $0.append((now, arguments.last!, input)) }
        let running = system(now)
        if arguments.last == RemoteSystem.question { return Answer(lines: running.map { answersTheQuestion ? answers[$0]! : ["fleet-system /home/me /*"] } ?? []) }
        // Each probe ends at once on a system that is not its own.
        let fits = running.map { input == $0.probe(agentNames: ["claude", "codex"], hermes: nil) } ?? false
        return Probe(remote: self, system: fits ? running : nil)
    }

    private struct Answer: RunningCommand {
        let lines: [String]
        var ended: Bool { true }
        var errors: String { "" }
        func newLines() -> [String] { lines }
        func stop() {}
    }

    /// Prints for as long as the machine runs the system it was started on.
    private struct Probe: RunningCommand {
        let remote: Remote
        let system: RemoteSystem?
        var ended: Bool { system == nil || remote.system(remote.clock.now.timeIntervalSince(FakeClock.start)) != system }
        var errors: String { "" }
        func newLines() -> [String] { ended ? [] : remote.sample.components(separatedBy: "\n") }
        func stop() {}
    }
}

let answers: [RemoteSystem: [String]] = [
    // `cmd.exe`. PowerShell prints two lines.
    .windows: ["fleet-system ~ /*"],
    .macOS: ["fleet-system /Users/me /Applications /Library /System /Users /bin /etc /usr"],
    .linux: ["fleet-system /home/me /bin /boot /dev /etc /home /proc /sys /usr"],
]

/// The remote machine by the second of the sample.
private func run(_ remote: Remote, os: String? = nil, saved: Machine? = nil) async throws -> [TimeInterval: Machine] {
    let field = os.map { #", "os": "\#($0)""# } ?? ""
    let config = try Config(json: Data(#"{"machines": [{"name": "Shed Box", "ssh": "secret-alias"\#(field)}]}"#.utf8))
    let earlier = saved.map { Snapshot(takenAt: FakeClock.start, machines: [Machine(name: "Studio Laptop", kind: .laptop, online: true), $0]) }
    var result: [TimeInterval: Machine] = [:]
    await Collector(runner: remote, clock: remote.clock, config: config)
        .run(after: earlier) { result[$0.takenAt.timeIntervalSince(FakeClock.start)] = $0.machines[1] }
    return result
}

@Test(arguments: RemoteSystem.allCases)
func theFirstConnectionFindsTheSystemAndTheNextOneReadsIt(system: RemoteSystem) async throws {
    let remote = Remote(until: 60) { _ in system }
    let machines = try await run(remote)
    #expect(remote.commands.withLock { $0.map(\.command) } == [RemoteSystem.question, system.command])
    #expect(remote.commands.withLock { $0.map(\.input) } == ["", system.probe(agentNames: ["claude", "codex"], hermes: nil)])
    #expect(machines[5]?.online == false)
    #expect(machines[10]?.online == true && machines[10]?.ram?.percent == 75 && machines[10]?.problem == nil)
}

@Test func windowsInTheConfigSavesTheQuestion() async throws {
    let remote = Remote(until: 5) { _ in .windows }
    #expect(try await run(remote, os: "windows")[5]?.online == true)
    #expect(remote.commands.withLock { $0.map(\.command) } == [RemoteSystem.windows.command])
}

/// Windows would look for `exec` in folders that others may write to.
@Test(arguments: [nil, "linux", "macos"])
func aPCNeverGetsTheCommandForAMacOrLinux(os: String?) async throws {
    let always = Remote(until: 200) { _ in .windows }
    _ = try await run(always, os: os)
    #expect(always.commands.withLock { !$0.contains { $0.command == RemoteSystem.linux.command } })
    let later = Remote(until: 200) { $0 < 60 ? .linux : .windows }
    let machines = try await run(later, os: os == "macos" ? "linux" : os)
    #expect(machines[55]?.online == true)
    #expect(later.commands.withLock { !$0.contains { $0.at >= 60 && $0.command == RemoteSystem.linux.command } })
}

/// As when the last widget that shows it goes, or Tailscale stops, and it comes back as something else.
@Test func aMachineAnswersAgainAfterTheAppStoppedReadingIt() async throws {
    let remote = Remote(until: 60) { _ in .linux }
    var machine = RemotePC(Config.Remote(name: "shed-box", ssh: "shed-box", detected: true), agentNames: ["claude", "codex"], runner: remote, saved: nil)
    for connects in [true, true, true, false, true, false, true, true] {
        if !connects, remote.commands.withLock({ $0.count }) == 2 { machine.stop() }
        _ = machine.sample(at: remote.clock.now, connects: connects)
        try await remote.clock.sleep(for: 5)
    }
    // Read, stopped, asked, and asked again because the answer could not be used right away.
    let (question, probe) = (RemoteSystem.question, RemoteSystem.linux.command)
    #expect(remote.commands.withLock { $0.map(\.command) } == [question, probe, question, question, probe])

    let late = Remote(until: 60) { _ in .linux }
    machine = RemotePC(Config.Remote(name: "shed-box", ssh: "shed-box"), agentNames: ["claude", "codex"], runner: late, saved: nil)
    for fails in [false, true, true, false, false] {
        late.startsFail.withLock { $0 = fails }
        _ = machine.sample(at: late.clock.now)
        try await late.clock.sleep(for: 5)
    }
    #expect(late.commands.withLock { $0.map(\.command) } == [question, question, probe])
}

@Test func theConfigTakesTheSystemInAnyCase() throws {
    let config = try Config(json: Data(#"{"machines": [{"ssh": "a", "os": "macOS"}, {"ssh": "b"}]}"#.utf8))
    #expect(config.remotes.map(\.system) == [.macOS, nil])
}

@Test(arguments: [
    (RemoteSystem.windows, RemoteSystem.linux, "\"os\" of Shed Box is \"windows\", but it runs Linux."),
    (.linux, .macOS, "\"os\" of Shed Box is \"linux\", but it runs macOS."),
    (.macOS, .windows, "\"os\" of Shed Box is \"macos\", but it runs Windows."),
])
func aWrongSystemInTheConfigShowsOnThatMachineOnly(wanted: RemoteSystem, found: RemoteSystem, text: String) async throws {
    let machine = try #require(try await run(Remote(until: 30) { _ in found }, os: wanted.rawValue)[30])
    #expect(machine.problem == text)
    #expect(!machine.online && machine.seen() == "Check config.json")
    let mac = Machine(name: "Studio Laptop", kind: .laptop, online: true)
    let snapshot = Snapshot(takenAt: FakeClock.start, machines: [mac, machine])
    #expect(Reading(of: "Shed Box", in: snapshot) == .problem(text))
    #expect(Reading(of: nil, in: snapshot) == .machine(mac))
}

@Test func aSystemInTheConfigIsTriedAgainWhenTheQuestionGetsNoAnswer() async throws {
    let machines = try await run(Remote(until: 200, answersTheQuestion: false) { (30..<50).contains($0) ? nil : .windows }, os: "windows")
    #expect(machines[25]?.online == true)
    #expect(machines[200]?.online == true && machines[200]?.problem == nil)
}

/// Such as a machine with two systems, started in the other one.
@Test func aMachineThatRunsTheRightSystemAgainIsRead() async throws {
    let machines = try await run(Remote(until: 200) { $0 < 60 ? .linux : .windows }, os: "windows")
    #expect(machines[60]?.problem != nil)
    #expect(machines[200]?.online == true && machines[200]?.problem == nil)
    // Off for a while in between, so that the sample comes without a question.
    let late = try await run(Remote(until: 400) { $0 < 60 ? .linux : $0 < 120 ? nil : .windows }, os: "windows")
    #expect(late[60]?.problem != nil)
    #expect(late[400]?.online == true && late[400]?.problem == nil)
}

/// Tailscale can be behind too, and that is no mistake in the config.
@Test func aDetectedMachineThatRunsAnotherSystemIsReadWithoutAMessage() async throws {
    let remote = Remote(until: 60) { _ in .linux }
    let found = Config.Remote(name: "shed-box", ssh: "shed-box", system: .windows, detected: true)
    var pc = RemotePC(found, agentNames: ["claude", "codex"], runner: remote, saved: nil)
    var machines: [Machine] = []
    for _ in 0..<8 {
        machines.append(pc.sample(at: remote.clock.now))
        try await remote.clock.sleep(for: 5)
    }
    #expect(machines.last?.online == true)
    #expect(machines.allSatisfy { $0.problem == nil })
}

/// A Mac or Linux is asked again after every connection.
@Test func anUnreachableMachineIsAskedUntilItAnswers() async throws {
    let remote = Remote(until: 130) { (50..<90).contains($0) || $0 > 90 ? .linux : nil }
    let machines = try await run(remote)
    // The answer of second 50 is there at 55, and the connection breaks at 90.
    #expect(remote.commands.withLock { $0.map(\.at) } == [0, 10, 25, 50, 55, 95, 100])
    #expect(remote.commands.withLock { $0.map(\.command) }.suffix(4) == [RemoteSystem.question, "exec /bin/sh", RemoteSystem.question, "exec /bin/sh"])
    #expect(machines[130]?.online == true)
}

@Test(arguments: [nil, "windows"])
func aRestartIntoTheOtherSystemIsNoticed(os: String?) async throws {
    let remote = Remote(until: 200) { $0 < 60 ? .windows : $0 < 80 ? nil : .linux }
    let machines = try await run(remote, os: os)
    #expect(machines[55]?.online == true)
    #expect(machines[200]?.online == (os == nil))
    #expect(machines[200]?.problem == os.map { _ in "\"os\" of Shed Box is \"windows\", but it runs Linux." })
}

@Test func anAnswerThatBreaksOffDecidesNothing() {
    for (system, lines) in answers {
        #expect(RemoteSystem(answer: ["Welcome!"] + lines.map { $0 + "\r" } + [""]) == system)
    }
    // PowerShell.
    #expect(RemoteSystem(answer: ["fleet-system", "~", "/*"]) == .windows)
    for lines in [[], ["fleet-system"], ["fleet-system", "~"], ["~ /*"], ["/proc /sys"], ["~", "/*", "fleet-system"]] {
        #expect(RemoteSystem(answer: lines) == nil)
    }
}

/// Only a PC gets the command for PowerShell. The third may not list the top of its disk, and the last is Git Bash on Windows.
@Test func aSystemThatIsNeitherOfTheThreeGetsNoProbe() {
    for answer in ["fleet-system /home/me /bin /bsd /etc /home /usr", "fleet-system /home/me /bin /proc /usr", "fleet-system /home/me /*", "fleet-system /c/Users/me /bin /cmd /dev /etc /mingw64 /proc /usr"] {
        #expect(RemoteSystem(answer: [answer]) == nil)
    }
}

@Test func aMachineThatPrintsOnWithoutAnAnswerIsDroppedLikeASilentOne() async throws {
    final class Endless: CommandRunner {
        let starts = Mutex(0)
        func run(_ executable: String, _ arguments: [String]) async throws -> String { throw CocoaError(.executableNotLoadable) }
        func start(_ executable: String, _ arguments: [String], input: String) throws -> any RunningCommand {
            starts.withLock { $0 += 1 }
            return Printing()
        }
        struct Printing: RunningCommand {
            var ended: Bool { false }
            var errors: String { "" }
            func newLines() -> [String] { ["fleet-system", "ram 4194304 16777216 17179869184"] }
            func stop() {}
        }
    }
    let runner = Endless()
    var config = Config()
    config.remotes = [Config.Remote(name: "Shed Box", ssh: "secret-alias")]
    var machine: Machine?
    await Collector(runner: runner, clock: FakeClock(until: 40), config: config).run { machine = $0.machines[1] }
    #expect(machine?.online == false && machine?.ram == nil)
    #expect(runner.starts.withLock { $0 } == 2)
}

/// `sshd` hands the command to the login shell in this way.
@Test(arguments: ["/bin/sh", "/bin/dash", "/bin/bash", "/bin/zsh", "/bin/tcsh"])
func everyLoginShellAnswersTheQuestionAndStartsTheProbe(shell: String) async throws {
    // `sshd` always sets HOME.
    let answer = try await SystemCommandRunner().run("/usr/bin/env", ["HOME=/Users/me", shell, "-c", RemoteSystem.question])
    #expect(RemoteSystem(answer: answer.components(separatedBy: "\n")) == .macOS)
    let started = try SystemCommandRunner().start(shell, ["-c", RemoteSystem.macOS.command], input: "echo up")
    var lines: [String] = []
    for _ in 0..<200 where !started.ended { try await Task.sleep(for: .milliseconds(50)) }
    lines += started.newLines()
    #expect(lines == ["up"])
}

@Test func theLinesOfAMacAreCountedAsAMacDoes() async throws {
    let sample = "kind laptop\nram 4194304 16777216 17179869184\nvram\ndisk 412999999999\nup 3700\nnames 0 20 60 c2hlZC1jYW0=\nagents 1 0 launchd/20 1 claude"
    let mac = try #require(try await run(Remote(until: 10, sample: sample) { _ in .macOS })[10])
    #expect(mac.kind == .laptop && mac.vram == nil && mac.agentList == [Agent(name: "shed-cam", seconds: 60)])
    #expect([mac.ramText, mac.diskText, mac.uptimeText] == ["12.0 of 16 GB", "412 GB", "1h 1m"])
    let linux = try #require(try await run(Remote(until: 10, sample: sample) { _ in .linux })[10])
    #expect(linux.diskText == "384 GB")
}

@Test func anOfflineLaptopKeepsItsDrawingAndAPCNeverIsOne() async throws {
    let saved = Machine(name: "Shed Box", kind: .laptop, online: true)
    #expect(try await run(Remote(until: 5) { _ in nil }, saved: saved)[5]?.kind == .laptop)
    #expect(try await run(Remote(until: 10) { _ in .windows }, saved: saved)[10]?.kind == .desktop)
}

/// This Mac behind a made-up `ssh`, which runs the command in a login shell as `sshd` does. The clock goes faster than the real one.
@Test(.timeLimit(.minutes(1))) func aMadeUpHostIsFoundAndReadFromTheFirstConnectionOn() async throws {
    struct MadeUpSSH: CommandRunner {
        let system = SystemCommandRunner()
        func run(_ executable: String, _ arguments: [String]) async throws -> String { try await system.run(executable, arguments) }
        func start(_ executable: String, _ arguments: [String], input: String) throws -> any RunningCommand {
            try system.start("/bin/zsh", ["-c", arguments.last!], input: input)
        }
    }
    struct FastClock: CollectorClock {
        let fake = FakeClock(until: 90)
        var now: Date { fake.now }
        func sleep(for seconds: TimeInterval) async throws {
            try await Task.sleep(for: .seconds(2))
            try await fake.sleep(for: seconds)
        }
    }
    let config = try Config(json: Data(#"{"machines": [{"name": "Shed Box", "ssh": "no-such-host"}]}"#.utf8))
    let task = Task { () -> [Machine] in
        var last: [Machine] = []
        await Collector(runner: MadeUpSSH(), clock: FastClock(), config: config).run {
            guard last.last?.online != true else { return }
            last = $0.machines
            if last.last?.online == true { withUnsafeCurrentTask { $0?.cancel() } }
        }
        return last
    }
    let machines = await task.value
    let mac = try #require(machines.first), remote = try #require(machines.last)
    #expect(remote.online && remote.name == "Shed Box" && remote.vram == nil)
    // The two were not read at the same moment. UnixProbeTests compares the share in use.
    #expect(remote.ram != nil && remote.ram?.installed == mac.ram?.installed)
    #expect(remote.agents != nil && remote.agentNames?.count == remote.agents)
    // The first machine counts from the made-up time.
    let uptime = await ThisMac(runner: SystemCommandRunner(), files: .real, agentNames: []).sample(at: .now).uptime
    #expect(abs(try #require(remote.uptime) - #require(uptime)) <= 120)
    #expect(remote.diskText != nil)
}
