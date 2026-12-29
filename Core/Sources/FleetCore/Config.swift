import Foundation

/// The machines to show, from the local config file. An empty one means this Mac only.
public struct Config: Equatable, Sendable {
    /// A machine to read over `ssh`: one from the file, or a detected one that a widget shows.
    struct Remote: Equatable, Sendable {
        /// What the card and the picker show.
        var name: String
        /// A host alias from the user's SSH config, which holds the address and the user name.
        var ssh: String
        /// Text in the name or command line of its Hermes process. Nil when it runs no Hermes.
        var hermes: String?
        /// From the file, or what Tailscale says of a detected one. Nil without, and then the app asks the machine.
        var system: RemoteSystem?
        /// From Tailscale and not from the file.
        var detected = false
    }

    /// What is wrong with the file, in words for the widget.
    public struct Problem: Error, Equatable { public let text: String }

    /// Shown in place of the computer name.
    var thisMac: String?
    /// As in `Remote`, for this Mac.
    var hermes: String?
    var remotes: [Remote] = []
    /// The executable names that count as an agent, on every machine. Claude Code and Codex by default.
    var agentNames: Set = ["claude", "codex"]
    /// Whether the picker also lists the computers that Tailscale knows.
    var detect = true

    public init() {}

    /// A missing file is an empty config.
    public init(contentsOf url: URL) throws(Problem) {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            self.init()
            return
        } catch {
            throw Problem(text: "The file cannot be read.")
        }
        try self.init(json: data)
    }

    init(json: Data) throws(Problem) {
        if let field = Self.unknownField(json) { throw Problem(text: "\(field) is not a known field.") }
        let file: File
        do {
            file = try JSONDecoder().decode(File.self, from: json)
        } catch let error as DecodingError {
            throw Problem(error)
        } catch {
            throw Problem(text: "The file cannot be read.")
        }
        if let mac = file.thisMac?.name { thisMac = try Self.name(mac, in: "thisMac") }
        hermes = try Self.hermes(file.thisMac?.hermes, in: "thisMac")
        if let agents = file.agents {
            // A path would match nothing, because the folder is left out of the comparison.
            guard !agents.isEmpty, agents.allSatisfy({ $0.wholeMatch(of: /[^\s\/\\]([^\/\\]*[^\s\/\\])?/) != nil }) else {
                throw Problem(text: "\"agents\" must hold the names of programs, without a folder.")
            }
            agentNames = Set(agents)
        }
        detect = file.detect ?? true
        for (index, entry) in (file.machines ?? []).enumerated() {
            let place = "machine \(index + 1)"
            // `ssh` would take a leading dash as an option.
            guard entry.ssh.wholeMatch(of: /[^\s-]\S*/) != nil else {
                throw Problem(text: "\"ssh\" in \(place) is not a host alias.")
            }
            let name = try Self.name(entry.name ?? entry.ssh, in: place)
            // A widget remembers its machine by name.
            guard name != thisMac, !remotes.contains(where: { $0.name == name }) else {
                throw Problem(text: "\"name\" in \(place) is used twice.")
            }
            remotes.append(Remote(
                name: name, ssh: entry.ssh, hermes: try Self.hermes(entry.hermes, in: place), system: try Self.system(entry.os, in: place)))
        }
    }

    /// A misspelled field, such as `"shh" in machine 2`. Decoding would pass over it.
    private static func unknownField(_ json: Data) -> String? {
        guard let file = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        func unknown(_ object: Any?, _ known: Set<String>, _ place: String) -> String? {
            (object as? [String: Any])?.keys.filter { !known.contains($0) }.min().map { "\"\($0)\"\(place)" }
        }
        if let field = unknown(file, ["thisMac", "machines", "agents", "detect"], "") { return field }
        if let field = unknown(file["thisMac"], ["name", "hermes"], " in thisMac") { return field }
        for (index, machine) in (file["machines"] as? [Any] ?? []).enumerated() {
            if let field = unknown(machine, ["name", "ssh", "hermes", "os"], " in machine \(index + 1)") { return field }
        }
        return nil
    }

    private static func name(_ text: String, in place: String, field: String = "name") throws(Problem) -> String {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Problem(text: "\"\(field)\" in \(place) is empty.") }
        return name
    }

    /// An empty text would match every process.
    private static func hermes(_ text: String?, in place: String) throws(Problem) -> String? {
        guard let text else { return nil }
        return try name(text, in: place, field: "hermes")
    }

    private static func system(_ text: String?, in place: String) throws(Problem) -> RemoteSystem? {
        guard let text else { return nil }
        guard let system = RemoteSystem(rawValue: text.lowercased()) else {
            throw Problem(text: "\"os\" in \(place) must be \"windows\", \"macos\" or \"linux\".")
        }
        return system
    }

    /// The file as it is written.
    private struct File: Decodable {
        struct Mac: Decodable {
            var name: String?
            var hermes: String?
        }
        struct Entry: Decodable {
            var name: String?
            var ssh: String
            var hermes: String?
            var os: String?
        }
        var thisMac: Mac?
        var machines: [Entry]?
        var agents: [String]?
        var detect: Bool?
    }
}

extension Config.Problem {
    fileprivate init(_ error: DecodingError) {
        switch error {
        case .keyNotFound(let key, let context):
            text = "\(Self.field(context.codingPath + [key])) is missing."
        case .valueNotFound(_, let context):
            text = "\(Self.field(context.codingPath)) is empty."
        case .typeMismatch(let type, let context):
            let wanted = type == String.self ? "text" : type == Bool.self ? "true or false" : type is any Collection.Type && type != [String: Any].self ? "a list" : "an object"
            text = "\(Self.field(context.codingPath)) must be \(wanted)."
        case .dataCorrupted(let context):
            // Foundation names the place, as in "Unexpected character around line 4, column 5."
            let detail = (context.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
            let place = detail?.firstMatch(of: /line \d+/).map { " Look at \($0.0)." } ?? ""
            text = "It is not valid JSON.\(place)"
        @unknown default:
            text = "The file cannot be read."
        }
    }

    /// Such as `"ssh" in machine 2`.
    private static func field(_ path: [any CodingKey]) -> String {
        if let list = path.first, list.stringValue == "agents", path.count > 1 { return "Each name in \"agents\"" }
        let machine = path.compactMap(\.intValue).first.map { "machine \($0 + 1)" }
        guard let key = path.last, key.intValue == nil else { return machine.map { $0.capitalized } ?? "The file" }
        let parent = machine ?? path.dropLast().last?.stringValue
        return "\"\(key.stringValue)\"" + (parent.map { " in \($0)" } ?? "")
    }
}
