import Foundation

/// What the app saves for the widget: the latest sample of every machine.
public struct Snapshot: Codable, Equatable, Sendable {
    public var takenAt: Date
    /// This Mac comes first. A name is what a widget remembers its machine by.
    public var machines: [Machine]
    /// What is wrong with the config file. Every widget shows it until the file is fixed.
    public var problem: String?
    /// The computers that Tailscale knows and the config does not name, whether a widget shows them or not.
    /// Without Tailscale only those that a widget shows, or nil.
    public var detected: [Detected]?

    public init(takenAt: Date, machines: [Machine], problem: String? = nil, detected: [Detected]? = nil) {
        self.takenAt = takenAt
        self.machines = machines
        self.problem = problem
        self.detected = detected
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

/// One machine's latest sample. A figure that could not be read is nil, and the card leaves it out.
public struct Machine: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case laptop, desktop }

    public var name: String
    public var kind: Kind
    public var online: Bool
    public var ram: Memory?
    /// The memory of a GPU that has its own. Nil on a machine whose GPU shares the RAM.
    public var vram: Memory?
    /// Open agent sessions.
    public var agents: Int?
    /// When a remote machine last answered. Nil on this Mac, and on a machine that never did.
    public var lastSeen: Date?
    /// The file name of the user's own picture, a small copy in the app group folder. Nil without one.
    public var picture: String?
    /// Free on the system's disk, in whole GB as that system counts them: 1000 MB on a Mac, 1024 on Windows and Linux.
    public var diskFreeGB: Int?
    /// The bytes a remote machine itself calls in use. On Windows `ram` adds what the hardware reserves, almost 1 GB. Nil on this Mac.
    public var ramInUse: Int?
    /// Seconds since the system started, at the last sample.
    public var uptime: Int?
    /// What to do before `ssh` can reach a detected machine, in a few words. Nil when nothing is known to be wrong.
    public var fix: String?
    /// The agents by name, one for each in the count. Never saved: `CodingKeys` leaves it out.
    public var agentList: [Agent]?
    /// What the config file has wrong about this machine. Its widget shows it, and the others go on.
    public var problem: String?

    private enum CodingKeys: CodingKey {
        case name, kind, online, ram, vram, agents, lastSeen, picture, diskFreeGB, ramInUse, uptime, fix, problem
    }
}

/// A row of the panel's list of agents.
public struct Agent: Equatable, Sendable {
    public var name: String
    /// How long it has been on its task, by the clock of its own machine. Nil when that could not be read.
    public var seconds: Int?

    /// A start in the future is no reading. Up to a minute of it counts as now, for a clock that was just corrected.
    public init(name: String, seconds: Int? = nil) {
        self.name = name
        self.seconds = seconds.flatMap { $0 < -60 ? nil : max($0, 0) }
    }

    /// Such as "42m", and from an hour on "1.4h". From 10 hours on the hours are whole, such as "12h".
    /// Rounded down, so "1.0h" starts at 60 minutes and "10h" at 600.
    public var timeText: String? { time.map { $0.hours.map { "\($0)h" } ?? "\($0.minutes)m" } }

    /// The same for VoiceOver, such as "42 minutes".
    public var spokenTime: String? {
        time.map { $0.hours.map { "\($0) hours" } ?? ($0.minutes == 1 ? "1 minute" : "\($0.minutes) minutes") }
    }

    /// The hours are nil under 60 minutes.
    private var time: (minutes: Int, hours: String?)? {
        seconds.map { seconds in
            let minutes = seconds / 60
            // Six minutes are a tenth of an hour. The division to whole tenths or hours rounds down.
            let value = minutes < 600 ? Double(minutes / 6) / 10 : Double(minutes / 60)
            let hours = value.formatted(.number.precision(.fractionLength(minutes < 600 ? 1 : 0)).grouping(.never))
            return (minutes, minutes < 60 ? nil : hours)
        }
    }
}

/// Used and installed memory in bytes. The card's percentage and size are made from these two.
public struct Memory: Codable, Equatable, Sendable {
    public let used: Int
    /// More than 0.
    public let installed: Int
    /// The part in use over the last hour, 0 to 1, a point per minute, oldest first. The last point is
    /// this sample, and a minute without one is nil. Shorter than an hour until there is that much.
    /// The whole list is nil while nothing records it.
    public var history: [Double?]?

    /// The points in a full history.
    public static let historyMinutes = 60

    /// Nil for figures no machine can have. A history value outside 0 to 1 leaves its minute empty.
    public init?(used: Int, installed: Int, history: [Double?]? = nil) {
        guard installed > 0, (0...installed).contains(used) else { return nil }
        self.used = used
        self.installed = installed
        self.history = history?.map { point in point.flatMap { (0...1).contains($0) ? $0 : nil } }
    }

    /// A saved file goes through the same checks.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard
            let memory = Memory(
                used: try values.decode(Int.self, forKey: .used),
                installed: try values.decode(Int.self, forKey: .installed),
                history: try values.decodeIfPresent([Double?].self, forKey: .history))
        else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Impossible memory figures"))
        }
        self = memory
    }

    /// Used over installed, as whole percent.
    public var percent: Int { Int((Double(used) / Double(installed) * 100).rounded()) }

    /// Installed memory in whole GB. Counted in 1024s, as About This Mac does.
    public var installedGB: Int { Int((Double(installed) / 1_073_741_824).rounded()) }
}

extension Machine {
    /// The card as VoiceOver reads it. A figure that is not on the card is not spoken.
    public func sentence(_ age: Age = .fresh) -> String {
        let status: [String] =
            switch age {
            case _ where !online: ["offline"] + [seen()].compactMap { $0 }
            case .fresh: ["online"]
            case .old(let since): ["online", "updated at \(Age.time(since))"]
            case .lost(let since): ["last seen \(Age.time(since))"]
            }
        return [
            name,
            status.joined(separator: ", "),
            ram.map { "RAM \($0.percent) percent of \($0.installedGB) gigabytes" },
            vram.map { "VRAM \($0.percent) percent of \($0.installedGB) gigabytes" },
            agents.map { $0 == 1 ? "1 agent" : "\($0) agents" },
        ]
        .compactMap { $0 }
        .joined(separator: ", ")
    }

    /// What an offline machine needs, or when it last answered. After six days a weekday would be unclear, so it is a date.
    /// Nil while online.
    public func seen(now: Date = .now) -> String? {
        guard !online else { return nil }
        if problem != nil { return "Check config.json" }
        if let fix { return fix }
        guard let lastSeen else { return "Not reached yet" }
        let isThisWeek = now.timeIntervalSince(lastSeen) < 6 * 24 * 60 * 60
        return "Last seen \(isThisWeek ? Age.time(lastSeen) : lastSeen.formatted(date: .abbreviated, time: .omitted))"
    }

    /// The figures under the panel's large card. One that could not be read is left out.
    public var figures: [(label: String, value: String)] {
        [("RAM used", ramText), ("Disk free", diskText), ("Uptime", uptimeText)].compactMap { label, value in value.map { (label, $0) } }
    }

    /// Such as "39.7 of 64 GB". The used part is the one the machine's own system shows.
    public var ramText: String? {
        ram.map { "\((Double(ramInUse ?? $0.used) / 1_073_741_824).formatted(.number.precision(.fractionLength(1)))) of \($0.installedGB) GB" }
    }

    public var diskText: String? { diskFreeGB.map { "\($0.formatted()) GB" } }

    /// Such as "6d 4h 12m", down to the minute. A unit of 0 is left out.
    public var uptimeText: String? {
        uptime.map {
            Duration.seconds($0 / 60 * 60).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow))
        }
    }

    /// The installed sizes, as the card's quiet line. Nil when no memory could be read.
    public var sizes: String? {
        let parts = [ram.map { "\($0.installedGB) GB" }, vram.map { "\($0.installedGB) GB VRAM" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// How far the numbers can be trusted. The app saves new ones every few seconds, so numbers that stay
/// the same for minutes mean it has stopped.
public enum Age: Equatable, Sendable {
    /// Seconds until numbers are old, and until their machine is lost.
    public static let oldAfter: TimeInterval = 60, lostAfter: TimeInterval = 120

    case fresh
    case old(since: Date)
    case lost(since: Date)

    public init(of takenAt: Date, at date: Date) {
        let seconds = date.timeIntervalSince(takenAt)
        self = seconds >= Self.lostAfter ? .lost(since: takenAt) : seconds >= Self.oldAfter ? .old(since: takenAt) : .fresh
    }

    /// The weekday and the time, because a widget can stay lost for days.
    public static func time(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

/// What one widget has to show.
public enum Reading: Equatable, Sendable {
    /// No snapshot was saved yet, or it cannot be read.
    case none
    case machine(Machine)
    /// The chosen machine is no longer in the snapshot.
    case removed(name: String)
    /// The config file has to be fixed first.
    case problem(String)

    /// Without a name, this Mac.
    public init(of name: String?, in snapshot: Snapshot?) {
        if let problem = snapshot?.problem {
            self = .problem(problem)
            return
        }
        guard let machines = snapshot?.machines, let thisMac = machines.first else {
            self = .none
            return
        }
        guard let name else {
            self = .machine(thisMac)
            return
        }
        if let machine = machines.first(where: { $0.name == name }) {
            self = machine.problem.map(Reading.problem) ?? .machine(machine)
        } else if snapshot?.detected?.contains(where: { $0.name == name }) == true {
            // Picked a moment ago. The app connects to it with its next sample.
            self = .machine(Machine(name: name, kind: .desktop, online: false))
        } else {
            self = .removed(name: name)
        }
    }
}

extension Snapshot {
    /// Made-up machines, for screenshots and the widget gallery. Their figures and dates are fixed, so
    /// two runs draw the same pictures. `date` is only when the snapshot counts as taken.
    public static func demo(at date: Date = .now) -> Snapshot {
        Snapshot(
            takenAt: date,
            machines: [
                Machine(
                    name: "Studio Laptop", kind: .laptop, online: true,
                    ram: Memory(used: 42_600_000_000, installed: 64 * 1_073_741_824, history: demoHour(endsAt: 0.62)),
                    agents: 4, diskFreeGB: 412, uptime: 533_520,
                    agentList: [
                        Agent(name: "Fix the login redirect", seconds: 42 * 60), Agent(name: "recipe-box", seconds: 7 * 60),
                        Agent(name: "Write release notes for the spring version", seconds: 84 * 60), Agent(name: "Hermes"),
                    ]),
                Machine(
                    name: "Attic PC", kind: .desktop, online: true,
                    ram: Memory(used: 13_100_000_000, installed: 32 * 1_073_741_824, history: demoHour(endsAt: 0.38)),
                    vram: Memory(used: 12_200_000_000, installed: 16 * 1_073_741_824, history: demoHour(endsAt: 0.71)),
                    agents: 1, diskFreeGB: 731, uptime: 68_640, agentList: [Agent(name: "shed-cam", seconds: 2772 * 60)]),
                Machine(
                    name: "Garage PC", kind: .desktop, online: false,
                    ram: Memory(used: 29_400_000_000, installed: 32 * 1_073_741_824, history: demoHour(endsAt: 0.86)),
                    lastSeen: Date(timeIntervalSince1970: 1_780_000_000), diskFreeGB: 96, uptime: 11_220),
            ])
    }

    /// A wavy line that rises to its last value.
    private static func demoHour(endsAt end: Double) -> [Double] {
        (0..<60).map { minute in
            let t = Double(minute) / 59
            let wave = sin(t * 9 + end * 30) * 0.5 + sin(t * 23) * 0.3 + sin(t * 51 + 1) * 0.16
            return end + 0.05 * ((t - 1) * 1.2 + wave * (1 - pow(t, 8)))
        }
    }
}

/// What a demo or preview app does with its made-up or saved machines: it saves them as taken now,
/// again after every sample interval, or the widget would turn grey. With `once` it saves one time, so
/// that the numbers can be watched as they age.
@MainActor public func saveAsNew(
    _ snapshot: Snapshot, once: Bool, clock: some CollectorClock, save: (Snapshot) -> Void
) async {
    repeat {
        var new = snapshot
        new.takenAt = clock.now
        save(new)
        if once { return }
        do { try await clock.sleep(for: Collector.sampleInterval) } catch { return }
    } while true
}

/// Writes, then asks for a reload. A write that throws asks for none.
public func writeThenReload(_ write: () throws -> Void, reload: () -> Void) rethrows {
    try write()
    reload()
}
