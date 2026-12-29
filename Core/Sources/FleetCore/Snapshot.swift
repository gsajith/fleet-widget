import Foundation

/// What the app saves for the widget: the latest sample of every machine.
public struct Snapshot: Codable, Equatable, Sendable {
    public var takenAt: Date
    public var machines: [Machine]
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
