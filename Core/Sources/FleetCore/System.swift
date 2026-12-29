import Foundation

/// Runs real commands. One that takes longer than the timeout is stopped and throws, so a stuck
/// command cannot stop the collector.
public struct SystemCommandRunner: CommandRunner {
    struct Failed: Error { let status: Int32 }

    private let timeout: TimeInterval

    public init(timeout: TimeInterval = 4) { self.timeout = timeout }

    public func run(_ executable: String, _ arguments: [String]) async throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments
        process.environment = ["LC_ALL": "en_US.UTF-8"]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe

        return try await withCheckedThrowingContinuation { continuation in
            // Reading blocks, so it gets a thread of its own instead of one of Swift's few.
            DispatchQueue.global().async {
                do {
                    try process.run()
                    let stop = DispatchWorkItem {
                        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                    }
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
                    // Read to the end before waiting: a full pipe would block the command.
                    let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
                    process.waitUntilExit()
                    stop.cancel()
                    guard process.terminationStatus == 0 else {
                        throw Failed(status: process.terminationStatus)
                    }
                    continuation.resume(returning: String(decoding: data, as: UTF8.self))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

/// The real time.
public struct SystemClock: CollectorClock {
    public init() {}

    public var now: Date { .now }

    public func sleep(for seconds: TimeInterval) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }
}
