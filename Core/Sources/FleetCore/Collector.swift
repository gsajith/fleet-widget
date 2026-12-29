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

    /// Hands over each new snapshot.
    /// Runs until its task is cancelled.
    public func run(
        isolation: isolated (any Actor)? = #isolation,
        _ deliver: (Snapshot) -> Void
    ) async {
        repeat {
            let started = clock.now
            let machine = await ThisMac(runner: runner).sample()
            deliver(Snapshot(takenAt: clock.now, machines: [machine]))

            // The time spent reading comes off the wait. The upper bound covers a clock set back.
            let spent = clock.now.timeIntervalSince(started)
            let wait = min(max(Self.sampleInterval - spent, 0), Self.sampleInterval)
            do { try await clock.sleep(for: wait) } catch { return }
        } while !Task.isCancelled
    }
}
