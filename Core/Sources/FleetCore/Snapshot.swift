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
    public var ram: Memory?
    /// Open agent sessions.
    public var agents: Int?
}

/// Used and installed memory in bytes. Every figure on the card is made from these two.
public struct Memory: Codable, Equatable, Sendable {
    public var used: Int
    /// Never 0.
    public var installed: Int

    /// Used over installed, as whole percent.
    public var percent: Int { Int((Double(used) / Double(installed) * 100).rounded()) }

    /// Used and installed, such as "40 / 64 GB".
    public var amounts: String { "\(gigabytes(used)) / \(gigabytes(installed)) GB" }

    /// The same amounts for VoiceOver.
    var spokenAmounts: String { "\(gigabytes(used)) of \(gigabytes(installed)) gigabytes" }

    /// Counted in 1024s, as About This Mac does. One decimal below 10 GB, unless it is a zero.
    private func gigabytes(_ bytes: Int) -> String {
        let value = Double(bytes) / 1_073_741_824
        let tenths = (value * 10).rounded() / 10
        return tenths < 10 && tenths != tenths.rounded() ? "\(tenths)" : "\(Int(value.rounded()))"
    }
}

extension Machine {
    /// The card as VoiceOver reads it. A figure that is not on the card is not spoken.
    public var sentence: String {
        [
            name,
            online ? "online" : "offline",
            ram.map { "RAM \($0.percent) percent, \($0.spokenAmounts)" },
            agents.map { $0 == 1 ? "1 agent" : "\($0) agents" },
        ]
        .compactMap { $0 }
        .joined(separator: ", ")
    }
}

extension Snapshot {
    /// Made-up machines, for screenshots and the widget gallery.
    public static func demo(at date: Date = .now) -> Snapshot {
        Snapshot(
            takenAt: date,
            machines: [
                Machine(
                    name: "Studio Laptop", kind: .laptop, online: true,
                    ram: Memory(used: 42_600_000_000, installed: 64 * 1_073_741_824), agents: 4),
                Machine(
                    name: "Attic PC", kind: .desktop, online: true,
                    ram: Memory(used: 13_100_000_000, installed: 32 * 1_073_741_824), agents: 1),
            ])
    }
}
