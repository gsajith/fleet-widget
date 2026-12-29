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
    private let runner: any CommandRunner
    private let clock: any CollectorClock

    public init(runner: any CommandRunner, clock: any CollectorClock) {
        self.runner = runner
        self.clock = clock
    }

    /// Hands over each new snapshot, and whether to ask for a widget reload with it.
    public func run(
        isolation: isolated (any Actor)? = #isolation,
        _ deliver: (Snapshot, _ reloadWidget: Bool) -> Void
    ) async {
        let machine = await ThisMac(runner: runner).sample()
        deliver(Snapshot(takenAt: clock.now, machines: [machine]), true)
    }
}
