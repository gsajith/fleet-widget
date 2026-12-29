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

    /// Activity Monitor's Memory Used, and the physical memory. Used is everything that is neither
    /// free nor cached files. Activity Monitor's App Memory, Wired and Compressed add up to about
    /// 1 GB less, because they leave out what the hardware reserves.
    private func usedMemory(vmStat: String?, physicalMemory: String?) -> Memory? {
        guard let vmStat,
            let physical = trimmed(physicalMemory).flatMap(Int.init),
            let pageSize = vmStat.firstMatch(of: /page size of (\d+) bytes/).flatMap({ Int($0.1) }),
            let free = pages("Pages free", in: vmStat),
            let fileBacked = pages("File-backed pages", in: vmStat),
            let purgeable = pages("Pages purgeable", in: vmStat)
        else { return nil }
        // Counts too large to add or multiply give no reading.
        let (some, first) = free.addingReportingOverflow(fileBacked)
        let (unused, second) = some.addingReportingOverflow(purgeable)
        let (bytes, third) = unused.multipliedReportingOverflow(by: pageSize)
        let (used, fourth) = physical.subtractingReportingOverflow(bytes)
        guard !first, !second, !third, !fourth else { return nil }
        return Memory(used: used, installed: physical)
    }

    /// The count on a line such as "Pages free:      17520."
    private func pages(_ label: String, in vmStat: String) -> Int? {
        vmStat.split(separator: "\n")
            .first { $0.hasPrefix(label + ":") }
            .flatMap { Int($0.dropFirst(label.count + 1).trimmingCharacters(in: [" ", "."])) }
    }
}
