import Foundation

/// Reads the Mac the app runs on, with commands that only read.
struct ThisMac {
    /// The executable names of Claude Code and Codex.
    static let agentNames: Set = ["claude", "codex"]

    let runner: any CommandRunner

    func sample() async -> Machine {
        async let name = output("/usr/sbin/scutil", "--get", "ComputerName")
        async let physicalMemory = output("/usr/sbin/sysctl", "-n", "hw.memsize")
        async let memory = output("/usr/bin/vm_stat")
        async let processes = output("/bin/ps", "-axo", "pid=,ppid=,comm=")
        return await Machine(
            name: trimmed(name) ?? "This Mac",
            kind: .laptop,
            online: true,
            ram: usedMemory(vmStat: memory, physicalMemory: physicalMemory),
            agents: processes.flatMap { openAgents(inProcessList: $0, names: Self.agentNames) })
    }

    /// A failed command gives nil, so one broken read costs one figure and not the sample.
    private func output(_ executable: String, _ arguments: String...) async -> String? {
        try? await runner.run(executable, arguments)
    }

    private func trimmed(_ text: String?) -> String? {
        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }

    /// Activity Monitor's Memory Used over physical memory. Memory Used is app memory (anonymous
    /// pages that cannot be purged) plus wired memory plus what the compressor occupies.
    private func usedMemory(vmStat: String?, physicalMemory: String?) -> Double? {
        guard let vmStat,
            let physical = trimmed(physicalMemory).flatMap(Double.init), physical > 0,
            let pageSize = vmStat.firstMatch(of: /page size of (\d+) bytes/).flatMap({ Double($0.1) }),
            let anonymous = pages("Anonymous pages", in: vmStat),
            let purgeable = pages("Pages purgeable", in: vmStat),
            let wired = pages("Pages wired down", in: vmStat),
            let compressor = pages("Pages occupied by compressor", in: vmStat)
        else { return nil }
        return (anonymous - purgeable + wired + compressor) * pageSize / physical
    }

    /// The count on a line such as "Pages wired down:      320940."
    private func pages(_ label: String, in vmStat: String) -> Double? {
        vmStat.split(separator: "\n")
            .first { $0.hasPrefix(label + ":") }
            .flatMap { Double($0.dropFirst(label.count + 1).trimmingCharacters(in: [" ", "."])) }
    }
}
