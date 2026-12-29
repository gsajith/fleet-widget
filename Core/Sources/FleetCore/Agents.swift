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

/// Counts open agent sessions in lines of process, parent and command, as `ps -axo pid=,ppid=,comm=` prints. A session is a live
/// process with an agent's executable name, idle or not. One started by another agent process,
/// directly or through a shell, belongs to that session and is not counted. All `hermes`
/// processes together, with what they started, are one agent.
/// Returns nil when the text holds no process at all.
func openAgents(inProcessList text: String, names: Set<String>, hermes: Set<Int> = []) -> Int? {
    let processes = processList(text)
    guard !processes.isEmpty else { return nil }
    let parents = Dictionary(processes.map { ($0.pid, $0.parent) }) { _, last in last }
    let agents = Set(processes.filter { names.contains(String($0.command.split(separator: "/").last ?? "")) }.map(\.pid))
    let others = agents.subtracting(hermes).count { !hasAncestor($0, in: agents.union(hermes), parents: parents) }
    return others + (hermes.isEmpty ? 0 : 1)
}
