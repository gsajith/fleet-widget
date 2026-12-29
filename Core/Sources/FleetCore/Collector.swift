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
    /// The end of what it printed on standard error. For matching only: a remote machine can write there too.
    var errors: String { get }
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
    /// Seconds between two looks at the tailnet.
    static let detectInterval: TimeInterval = 60

    private let runner: any CommandRunner
    private let clock: any CollectorClock
    private let files: MacFiles
    private let config: Config
    private let problem: Config.Problem?
    private let pictures: MachinePictures?
    private let picks: @Sendable () -> Set<String>?

    /// `problem` is what is wrong with the config file. Without `pictures` no machine has its own.
    /// `picks` gives the names that placed widgets have picked, or nil while macOS does not say. A detected machine is
    /// contacted only while it is one of them and Tailscale is on.
    public init(
        runner: any CommandRunner, clock: any CollectorClock, config: Config = Config(),
        problem: Config.Problem? = nil, pictures: MachinePictures? = nil, files: MacFiles = .real,
        picks: @escaping @Sendable () -> Set<String>? = { nil }
    ) {
        self.runner = runner
        self.clock = clock
        self.files = files
        self.config = config
        self.problem = problem
        self.pictures = pictures
        self.picks = picks
    }

    /// Hands over each new snapshot. The lines of the last hour and the times a PC was last seen go on
    /// from the earlier snapshot, the one saved before the app stopped.
    /// Runs until its task is cancelled.
    public func run(
        after earlier: Snapshot? = nil,
        isolation: isolated (any Actor)? = #isolation,
        _ deliver: (Snapshot) -> Void
    ) async {
        // This Mac comes first in a snapshot. A PC that got its name must not take over its figures.
        let savedPCs = earlier?.machines.dropFirst() ?? []
        var remotes = config.remotes.map { remote in
            RemotePC(remote, agentNames: config.agentNames, runner: runner, saved: savedPCs.first { $0.name == remote.name })
        }
        // By machine name and figure, with this Mac's apart from a PC's. Kept here and not in the last snapshot,
        // which has no line when a read failed.
        let figures: [(name: String, path: WritableKeyPath<Machine, Memory?>)] = [("ram", \.ram), ("vram", \.vram)]
        func key(_ index: Int, _ machine: Machine, _ figure: String) -> String {
            "\(figure) \(index == 0 ? "mac" : "pc") \(machine.name)"
        }
        var lines: [String: MemoryLine] = [:]
        for (index, machine) in (earlier?.machines ?? []).enumerated() {
            for figure in figures {
                // An offline PC's line ends when it was last seen.
                lines[key(index, machine, figure.name)] = MemoryLine(
                    points: machine[keyPath: figure.path]?.history ?? [], endsAt: machine.lastSeen ?? earlier!.takenAt)
            }
        }
        var pictures = pictures
        var last = earlier
        // Only an answer without it removes a detected machine: from Tailscale, or from macOS about the picks. While one
        // of them does not answer it stays as it was last shown, also in the last run. A saved name goes through the
        // same check as a new one.
        var detected: [Detected]?
        var known = (earlier?.detected ?? []).compactMap { Detected(name: $0.name, system: $0.system) }
        var detectAt = Date.distantPast
        repeat {
            let started = clock.now
            var mac = await ThisMac(runner: runner, files: files, agentNames: config.agentNames, hermes: config.hermes).sample(at: started)
            if let name = config.thisMac { mac.name = name }
            let takenAt = clock.now
            if let problem = problem?.text ?? sharedName(mac.name) {
                // Keeps what was saved, for when the file is fixed.
                var broken = last ?? Snapshot(takenAt: takenAt, machines: [mac])
                broken.problem = problem
                deliver(broken)
            } else {
                if config.detect, takenAt >= detectAt || detectAt > takenAt + Self.detectInterval {
                    detected = await Tailnet.computers(runner: runner)
                    known = detected ?? known
                    detectAt = takenAt + Self.detectInterval
                }
                // The config wins, and a name is used once.
                let isFree = { (one: Detected) in
                    config.detect && one.name.lowercased() != mac.name.lowercased() && !config.remotes.contains(where: one.isNamed)
                }
                let picks = picks()
                let wanted = picks ?? Set((last?.machines ?? []).dropFirst().map(\.name))
                let shown = known.filter { isFree($0) && wanted.contains($0.name) }
                for one in shown where !remotes.contains(where: { $0.remote.name == one.name }) {
                    remotes.append(
                        RemotePC(
                            Config.Remote(name: one.name, ssh: one.name, system: RemoteSystem(rawValue: one.system.lowercased()), detected: true),
                            agentNames: config.agentNames, runner: runner, saved: last?.machines.dropFirst().first { $0.name == one.name }))
                }
                var machines = [mac]
                for index in remotes.indices {
                    let remote = remotes[index].remote
                    if remote.detected, picks == nil || !shown.contains(where: { $0.name == remote.name }) { remotes[index].stop() }
                    // One that no widget shows is kept here, so its figures are back when it is picked again.
                    guard !remote.detected || shown.contains(where: { $0.name == remote.name }) else { continue }
                    // Without Tailscale another network would be asked for the name.
                    machines.append(remotes[index].sample(at: takenAt, connects: !remote.detected || picks != nil && detected != nil))
                }
                for (index, machine) in machines.enumerated() {
                    for figure in figures {
                        guard let memory = machine[keyPath: figure.path] else { continue }
                        var line = lines[key(index, machine, figure.name), default: MemoryLine()]
                        // A PC without a new sample shows its last figure, which is no new point.
                        if machine.lastSeen == nil || machine.lastSeen == takenAt {
                            line.add(Double(memory.used) / Double(memory.installed), at: takenAt)
                            lines[key(index, machine, figure.name)] = line
                        }
                        machines[index][keyPath: figure.path]!.history = line.points
                    }
                }
                let copies = await pictures?.update(for: machines.map(\.name)) ?? [:]
                for index in machines.indices { machines[index].picture = copies[machines[index].name] }
                // Without Tailscale the picker keeps the machines that widgets show, and a restart knows them again.
                let snapshot = Snapshot(
                    takenAt: takenAt, machines: machines, detected: detected?.filter(isFree) ?? (shown.isEmpty ? nil : shown))
                last = snapshot
                deliver(snapshot)
            }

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

/// The last hour of one machine's RAM or VRAM, a point for each minute of the clock.
private struct MemoryLine {
    /// Oldest first. Nil for a minute without a sample.
    private(set) var points: [Double?] = []
    /// The minute of the last point, since 2001.
    private var minute = 0.0

    init() {}

    init(points: [Double?], endsAt date: Date) {
        self.points = points
        minute = Self.minute(of: date)
    }

    /// Adds this value at the end. Of the samples in one minute the latest counts, so
    /// the line always ends at the current figure.
    mutating func add(_ value: Double, at date: Date) {
        let now = Self.minute(of: date)
        // After a clock is set back, the line goes on from its last point.
        let passed = Int(min(max(now - minute, 0), Double(Memory.historyMinutes)))
        minute = now
        if passed == 0, !points.isEmpty { points.removeLast() }
        points += Array(repeating: nil, count: max(passed - 1, 0)) + [value]
        points = Array(points.suffix(Memory.historyMinutes).drop { $0 == nil })
    }

    private static func minute(of date: Date) -> Double { (date.timeIntervalSinceReferenceDate / 60).rounded(.down) }
}
