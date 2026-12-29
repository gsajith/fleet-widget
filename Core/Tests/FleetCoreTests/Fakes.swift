import Foundation
import Synchronization

@testable import FleetCore

/// Answers each command with prepared text. A command with no answer fails.
struct ScriptedRunner: CommandRunner {
    /// Keyed by the executable's name, such as "ps".
    var answers: [String: String]

    func run(_ executable: String, _ arguments: [String]) async throws -> String {
        guard let answer = answers[URL(filePath: executable).lastPathComponent] else {
            throw CocoaError(.executableNotLoadable)
        }
        return answer
    }

    func start(_ executable: String, _ arguments: [String], input: String) throws -> any RunningCommand {
        throw CocoaError(.executableNotLoadable)
    }
}

/// Time moves only when the collector sleeps. After `until` seconds the next sleep ends the run.
final class FakeClock: CollectorClock {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let elapsed = Mutex<TimeInterval>(0)
    private let end: TimeInterval

    init(until end: TimeInterval = 0) { self.end = end }

    var now: Date { Self.start + elapsed.withLock { $0 } }

    func sleep(for seconds: TimeInterval) async throws {
        try elapsed.withLock {
            guard $0 + seconds <= end else { throw CancellationError() }
            $0 += seconds
        }
    }

    /// Makes a command take time.
    func advance(by seconds: TimeInterval) { elapsed.withLock { $0 += seconds } }
}
