import Foundation

/// Counts open agent sessions in lines of process, parent and command, as `ps -axo pid=,ppid=,comm=` prints. A session is a live
/// process with an agent's executable name, idle or not. One started by another agent process,
/// directly or through a shell, belongs to that session and is not counted.
/// Returns nil when the text holds no process at all.
func openAgents(inProcessList text: String, names: Set<String>) -> Int? {
    var parents: [Int: Int] = [:]
    var agents: Set<Int> = []
    for line in text.split(separator: "\n") {
        // The command comes last and may hold spaces.
        let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard fields.count == 3, let pid = Int(fields[0]), let parent = Int(fields[1]) else { continue }
        parents[pid] = parent
        let command = fields[2].trimmingCharacters(in: .whitespaces)
        if names.contains(String(command.split(separator: "/").last ?? "")) { agents.insert(pid) }
    }
    guard !parents.isEmpty else { return nil }

    func isInsideAnotherAgent(_ pid: Int) -> Bool {
        var seen: Set<Int> = [pid]
        var next = parents[pid]
        while let ancestor = next, seen.insert(ancestor).inserted {
            if agents.contains(ancestor) { return true }
            next = parents[ancestor]
        }
        return false
    }
    return agents.count { !isInsideAnotherAgent($0) }
}
