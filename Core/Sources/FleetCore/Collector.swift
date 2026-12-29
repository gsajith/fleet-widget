import Foundation

/// Runs one command to its end and returns what it printed.
public protocol CommandRunner: Sendable {
    func run(_ executable: String, _ arguments: [String]) async throws -> String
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

    public init(runner: any CommandRunner, clock: any CollectorClock) {
        self.runner = runner
        self.clock = clock
    }

    /// Hands over each new snapshot. The lines of the last hour go on from the earlier snapshot, the
    /// one saved before the app stopped.
    /// Runs until its task is cancelled.
    public func run(
        after earlier: Snapshot? = nil,
        isolation: isolated (any Actor)? = #isolation,
        _ deliver: (Snapshot) -> Void
    ) async {
        // By machine name. Kept here and not in the last snapshot, which has no line when a read failed.
        var lines: [String: RAMLine] = [:]
        for machine in earlier?.machines ?? [] {
            lines[machine.name] = RAMLine(points: machine.ram?.history ?? [], endsAt: earlier!.takenAt)
        }
        repeat {
            let started = clock.now
            var machine = await ThisMac(runner: runner).sample()
            let takenAt = clock.now
            if let ram = machine.ram {
                machine.ram!.history = lines[machine.name, default: RAMLine()]
                    .add(Double(ram.used) / Double(ram.installed), at: takenAt)
            }
            deliver(Snapshot(takenAt: takenAt, machines: [machine]))

            // The time spent reading comes off the wait. The upper bound covers a clock set back.
            let spent = clock.now.timeIntervalSince(started)
            let wait = min(max(Self.sampleInterval - spent, 0), Self.sampleInterval)
            do { try await clock.sleep(for: wait) } catch { return }
        } while !Task.isCancelled
    }
}

/// The last hour of one machine's RAM, a point for each minute of the clock.
private struct RAMLine {
    /// Oldest first. Nil for a minute without a sample.
    private var points: [Double?] = []
    /// The minute of the last point, since 2001.
    private var minute = 0.0

    init() {}

    init(points: [Double?], endsAt date: Date) {
        self.points = points
        minute = Self.minute(of: date)
    }

    /// Returns the points, ending at this value. Of the samples in one minute the latest counts, so
    /// the line always ends at the current figure.
    mutating func add(_ value: Double, at date: Date) -> [Double?] {
        let now = Self.minute(of: date)
        // After a clock is set back, the line goes on from its last point.
        let passed = Int(min(max(now - minute, 0), Double(Memory.historyMinutes)))
        minute = now
        if passed == 0, !points.isEmpty { points.removeLast() }
        points += Array(repeating: nil, count: max(passed - 1, 0)) + [value]
        points = Array(points.suffix(Memory.historyMinutes).drop { $0 == nil })
        return points
    }

    private static func minute(of date: Date) -> Double { (date.timeIntervalSinceReferenceDate / 60).rounded(.down) }
}
