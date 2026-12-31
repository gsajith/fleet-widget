import Foundation

/// The lines of `ps -axo pid=,ppid=,comm=`, or of the same with `command=`.
func processList(_ text: String) -> [(pid: Int, parent: Int, command: String)] {
    text.split(separator: "\n").compactMap { line in
        // The command comes last and may hold spaces.
        let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard fields.count == 3, let pid = Int(fields[0]), let parent = Int(fields[1]) else { return nil }
        return (pid, parent, fields[2].trimmingCharacters(in: .whitespaces))
    }
}

/// Whether one of `ancestors` started this process, directly or through others.
func hasAncestor(_ pid: Int, in ancestors: Set<Int>, parents: [Int: Int]) -> Bool {
    var seen: Set<Int> = [pid]
    var next = parents[pid]
    while let ancestor = next, seen.insert(ancestor).inserted {
        if ancestors.contains(ancestor) { return true }
        next = parents[ancestor]
    }
    return false
}

/// An open agent session.
struct AgentProcess: Equatable, Sendable {
    /// Nil for Hermes, which can be several processes.
    var pid: Int?
    /// The agent's executable name, or "Hermes".
    var program: String
}

/// Finds the open agent sessions in lines of process, parent and command, as `ps -axo pid=,ppid=,comm=` prints. A session is a live
/// process with an agent's executable name, idle or not. One started by another agent process,
/// directly or through a shell, belongs to that session and is not counted. All `hermes`
/// processes together, with what they started, are one agent, the last one.
/// Returns nil when the text holds no process at all.
func openAgents(inProcessList text: String, names: Set<String>, hermes: Set<Int> = []) -> [AgentProcess]? {
    let processes = processList(text)
    guard !processes.isEmpty else { return nil }
    let parents = Dictionary(processes.map { ($0.pid, $0.parent) }) { _, last in last }
    let agents = processes.map { AgentProcess(pid: $0.pid, program: String($0.command.split(separator: "/").last ?? "")) }
        .filter { names.contains($0.program) }
    let ancestors = hermes.union(agents.compactMap(\.pid))
    let others = agents.filter { !hermes.contains($0.pid!) && !hasAncestor($0.pid!, in: ancestors, parents: parents) }
    return others + (hermes.isEmpty ? [] : [AgentProcess(pid: nil, program: "Hermes")])
}

/// The parts of Claude Code's own record of a session that name it and tell its age. The file is
/// `~/.claude/sessions/<process>.json`.
struct SessionRecord: Decodable {
    var name: String?
    var cwd: String?
    /// When the session got its current name, else when it started, in milliseconds since 1970.
    var since: Int?

    private enum CodingKeys: CodingKey { case name, cwd, nameSince, startedAt }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decodeIfPresent(String.self, forKey: .name)
        cwd = try values.decodeIfPresent(String.self, forKey: .cwd)
        // A time that is no number costs only itself.
        since = [CodingKeys.nameSince, .startedAt].lazy.compactMap { try? values.decode(Int.self, forKey: $0) }.first { $0 > 0 }
    }
}

/// What the panel lists for a session: its name in Claude Code, else the name of its folder, else the program.
/// A line break would take a second row.
func agentName(_ record: SessionRecord?, folder: String?, program: String) -> String {
    let folder = (folder ?? record?.cwd).map { URL(filePath: $0).lastPathComponent }
    return [record?.name, folder].compactMap { $0.flatMap(oneLine) }.first ?? program
}

/// Without line breaks and characters that only change how others are drawn. Nil for a text without a visible character. More than 200 characters never fit on the panel.
func oneLine(_ text: String) -> String? {
    func only(_ category: Unicode.GeneralCategory, _ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { $0.properties.generalCategory == category }
    }
    let line = text.prefix(200).filter { !only(.format, $0) }.split { $0.isWhitespace || only(.control, $0) }.joined(separator: " ")
    return line.isEmpty ? nil : line
}
