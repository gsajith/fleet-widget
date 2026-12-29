import Foundation

/// What the app saves for the widget: the latest sample of every machine.
public struct Snapshot: Codable, Equatable, Sendable {
    public var takenAt: Date
    public var machines: [Machine]

    public init(takenAt: Date, machines: [Machine]) {
        self.takenAt = takenAt
        self.machines = machines
    }

    /// Nil when there is no readable snapshot at the URL.
    public init?(contentsOf url: URL) {
        guard let data = try? Data(contentsOf: url),
            let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data)
        else { return nil }
        self = snapshot
    }

    /// Replaces the file in one step, so the widget never reads half a snapshot.
    public func write(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

/// One machine's latest sample. A figure that could not be read is nil, and its row is left out.
public struct Machine: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case laptop, desktop }

    public var name: String
    public var kind: Kind
    public var online: Bool
    /// Used memory over physical memory, from 0 to 1.
    public var ram: Double?
    /// Open agent sessions.
    public var agents: Int?
}
