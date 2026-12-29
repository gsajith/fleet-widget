import Foundation

/// Reads the Mac the app runs on, with commands that only read.
struct ThisMac {
    let runner: any CommandRunner
    let agentNames: Set<String>
    /// Text in the name or command line of Hermes, which counts as one agent. Nil when this Mac runs none.
    var hermes: String?

    func sample() async -> Machine {
        async let name = output("/usr/sbin/scutil", "--get", "ComputerName")
        async let physicalMemory = output("/usr/sbin/sysctl", "-n", "hw.memsize")
        async let memory = output("/usr/bin/vm_stat")
        async let processes = output("/bin/ps", "-axo", "pid=,ppid=,comm=")
        async let hermes = hermesProcesses()
        return await Machine(
            name: trimmed(name) ?? "This Mac",
            kind: .laptop,
            online: true,
            ram: usedMemory(vmStat: memory, physicalMemory: physicalMemory),
            agents: agents(processes, hermes: hermes))
    }

    /// Nil when a list could not be read, so that the count is left out rather than too low.
    private func agents(_ processes: String?, hermes: Set<Int>?) -> Int? {
        guard let processes, let hermes else { return nil }
        return openAgents(inProcessList: processes, names: agentNames, hermes: hermes)
    }

    /// The processes with the text of the setting in their path or arguments. Empty without the setting, and nil when
    /// they could not be read. This app and what it started are left out: the probe of a PC may carry the same name.
    private func hermesProcesses() async -> Set<Int>? {
        guard let hermes else { return [] }
        guard let text = await output("/bin/ps", "-axww", "-o", "pid=,ppid=,command=") else { return nil }
        let processes = processList(text)
        let parents = Dictionary(processes.map { ($0.pid, $0.parent) }) { _, last in last }
        let own: Set = [Int(ProcessInfo.processInfo.processIdentifier)]
        return Set(processes.filter { $0.command.range(of: hermes, options: .caseInsensitive) != nil }.map(\.pid))
            .filter { !own.contains($0) && !hasAncestor($0, in: own, parents: parents) }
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
