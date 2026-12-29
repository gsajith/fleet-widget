import Foundation
import Synchronization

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
        // The second one keeps Tailscale's Mac app from opening when its program is run as a command.
        process.environment = ["LC_ALL": "en_US.UTF-8", "TAILSCALE_BE_CLI": "1"]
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
                        // With all it started, which hold the pipe open too: Tailscale's command is a script.
                        // Foundation starts each process in a group of its own.
                        if process.isRunning { kill(-process.processIdentifier, SIGKILL) }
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
    public func start(_ executable: String, _ arguments: [String], input: String) throws -> any RunningCommand {
        try LongCommand(executable, arguments, input: input)
    }
}

/// A command that must not outlive the app, even when the app is killed. A shell sits between them. It
/// waits for the end of its own input, which only the app holds open, and then ends the command.
private final class LongCommand: RunningCommand {
    private static let shell = """
        exec 3<&0
        printf '%s\\n' "$1" | (shift; exec "$@") 3<&- &
        command=$!
        (read -r _ <&3; kill $command) > /dev/null 2>&1 &
        watcher=$!
        exec 3<&-
        wait $command
        kill $watcher 2> /dev/null
        """
    /// Far more than a sample. A line that never ends must not fill the memory.
    private static let mostUnread = 65536

    /// The reason `ssh` gives comes last.
    private static let mostErrors = 4096

    private let output = Mutex<(unread: Data, ended: Bool)>((Data(), false))
    private let printedErrors = Mutex(Data())
    private let hold = Pipe()

    init(_ executable: String, _ arguments: [String], input: String) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", Self.shell, "sh", input, executable] + arguments
        process.standardInput = hold
        let pipe = Pipe(), errorPipe = Pipe()
        process.standardOutput = pipe
        process.standardError = errorPipe
        try process.run()
        errorPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            self?.printedErrors.withLock { $0 = Data(($0 + data).suffix(Self.mostErrors)) }
        }
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            // Without this, the handler is called for ever at the end of the output.
            if data.isEmpty { handle.readabilityHandler = nil }
            self?.output.withLock {
                if data.isEmpty { $0.ended = true }
                if $0.unread.count + data.count > Self.mostUnread { $0.unread = Data() }
                $0.unread.append(data.suffix(Self.mostUnread))
            }
        }
    }

    deinit { stop() }

    func newLines() -> [String] {
        output.withLock {
            guard let end = $0.unread.lastIndex(of: UInt8(ascii: "\n")) else { return [] }
            let lines = String(decoding: $0.unread[..<end], as: UTF8.self)
            $0.unread = Data($0.unread[(end + 1)...])
            return lines.split(whereSeparator: \.isNewline).map(String.init)
        }
    }

    var errors: String { String(decoding: printedErrors.withLock { $0 }, as: UTF8.self) }

    var ended: Bool { output.withLock { $0.ended } }

    func stop() { try? hold.fileHandleForWriting.close() }
}

/// The real time.
public struct SystemClock: CollectorClock {
    public init() {}

    public var now: Date { .now }

    public func sleep(for seconds: TimeInterval) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }
}
