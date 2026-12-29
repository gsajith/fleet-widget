import Foundation

/// An open agent session.
struct AgentProcess: Equatable, Sendable {
    var pid: Int
    /// The agent's executable name.
    var program: String
}

/// Finds the open agent sessions in lines of process, parent and command, as `ps -axo pid=,ppid=,comm=` prints. A session is a live
/// process with an agent's executable name, idle or not. One started by another agent process,
/// directly or through a shell, belongs to that session and is not counted.
/// Returns nil when the text holds no process at all.
func openAgents(inProcessList text: String, names: Set<String>) -> [AgentProcess]? {
    var parents: [Int: Int] = [:]
    var agents: [Int: String] = [:]
    for line in text.split(separator: "\n") {
        // The command comes last and may hold spaces.
        let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard fields.count == 3, let pid = Int(fields[0]), let parent = Int(fields[1]) else { continue }
        parents[pid] = parent
        let command = fields[2].trimmingCharacters(in: .whitespaces)
        let program = String(command.split(separator: "/").last ?? "")
        if names.contains(program) { agents[pid] = program }
    }
    guard !parents.isEmpty else { return nil }

    func isInsideAnotherAgent(_ pid: Int) -> Bool {
        var seen: Set<Int> = [pid]
        var next = parents[pid]
        while let ancestor = next, seen.insert(ancestor).inserted {
            if agents[ancestor] != nil { return true }
            next = parents[ancestor]
        }
        return false
    }
    return agents.filter { !isInsideAnotherAgent($0.key) }.sorted { $0.key < $1.key }
        .map { AgentProcess(pid: $0.key, program: $0.value) }
}

/// The parts of Claude Code's own record of a session that name it. The file is
/// `~/.claude/sessions/<process>.json`.
struct SessionRecord: Decodable {
    var name: String?
    var cwd: String?
}

/// What the panel lists for a session: its name in Claude Code, else the name of its folder, else the program.
/// A line break would take a second row.
func agentName(_ record: SessionRecord?, folder: String?, program: String) -> String {
    let folder = (folder ?? record?.cwd).map { URL(filePath: $0).lastPathComponent }
    return [record?.name, folder].compactMap { $0.flatMap(oneLine) }.first ?? program
}

/// Nil for a text without a visible character. More than 200 characters never fit on the panel.
func oneLine(_ text: String) -> String? {
    let line = text.prefix(200).split { $0.isWhitespace || $0.unicodeScalars.allSatisfy { $0.properties.generalCategory == .control } }
        .joined(separator: " ")
    return line.isEmpty ? nil : line
}
