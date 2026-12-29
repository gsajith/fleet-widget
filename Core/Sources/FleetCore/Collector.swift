import Foundation

/// Runs commands on this Mac.
public protocol CommandRunner: Sendable {
    /// Runs one command to its end and returns what it printed.
    func run(_ executable: String, _ arguments: [String]) async throws -> String
    /// Starts a command that keeps running, with `input` on its standard input. Does not wait.
    func start(_ executable: String, _ arguments: [String], input: String) throws -> any RunningCommand
}

/// A command that keeps running and prints lines.
public protocol RunningCommand: Sendable {
    /// The whole lines printed since the last call.
    func newLines() -> [String]
    var ended: Bool { get }
    func stop()
}

/// The time, and a way to wait. Tests pass one that never waits.
public protocol CollectorClock: Sendable {
    var now: Date { get }
    func sleep(for seconds: TimeInterval) async throws
}

/// Samples the machines on a fixed pace.
public struct Collector: Sendable {
    /// Seconds between two samples.
    public static let sampleInterval: TimeInterval = 5

    private let runner: any CommandRunner
    private let clock: any CollectorClock
    private let config: Config
    private let problem: Config.Problem?
    private let saved: Snapshot?

    /// `problem` is what is wrong with the config file. `saved` is the snapshot of the app's last run.
    public init(
        runner: any CommandRunner, clock: any CollectorClock, config: Config = Config(),
        problem: Config.Problem? = nil, saved: Snapshot? = nil
    ) {
        self.runner = runner
        self.clock = clock
        self.config = config
        self.problem = problem
        self.saved = saved
    }

    /// Hands over each new snapshot.
    /// Runs until its task is cancelled.
    public func run(
        isolation: isolated (any Actor)? = #isolation,
        _ deliver: (Snapshot) -> Void
    ) async {
        var remotes = config.remotes.map { remote in
            RemotePC(remote, runner: runner, saved: saved?.machines.first { $0.name == remote.name })
        }
        repeat {
            let started = clock.now
            var mac = await ThisMac(runner: runner).sample()
            if let name = config.thisMac { mac.name = name }
            let now = clock.now
            var machines = [mac]
            for index in remotes.indices { machines.append(remotes[index].sample(at: now)) }
            deliver(Snapshot(takenAt: now, machines: machines, problem: problem?.text ?? sharedName(mac.name)))

            // The time spent reading comes off the wait. The upper bound covers a clock set back.
            let spent = clock.now.timeIntervalSince(started)
            let wait = min(max(Self.sampleInterval - spent, 0), Self.sampleInterval)
            do { try await clock.sleep(for: wait) } catch { return }
        } while !Task.isCancelled
    }

    /// The config cannot know the computer name, so this check waits for the first sample.
    private func sharedName(_ mac: String) -> String? {
        config.remotes.firstIndex { $0.name == mac }
            .map { "\"name\" in machine \($0 + 1) is also this Mac's name." }
    }
}
