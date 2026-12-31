import Darwin
import Foundation

/// What the app reads of this Mac without a command. Tests pass made-up answers.
public struct MacFiles: Sendable {
    /// Free bytes on the startup disk.
    var freeDisk: @Sendable () -> Int?
    /// The folder a process works in.
    var folder: @Sendable (_ pid: Int) -> String?
    /// Claude Code's own record of the session with this process.
    var sessionRecord: @Sendable (_ pid: Int) -> Data?
    /// When a process started.
    var started: @Sendable (_ pid: Int) -> Date?

    public static let real = MacFiles(
        freeDisk: {
            // What Finder and System Settings call available. It counts files that macOS deletes when it needs the room.
            let values = try? URL(filePath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            return values?.volumeAvailableCapacityForImportantUsage.map(Int.init)
        },
        folder: { pid in
            var info = proc_vnodepathinfo()
            let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
            guard proc_pidinfo(Int32(pid), PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
            return withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        },
        sessionRecord: { pid in
            let file = URL.homeDirectory.appending(path: ".claude/sessions/\(pid).json")
            // Anything else could block the sample.
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                values.isRegularFile == true, let size = values.fileSize, size < 65536
            else { return nil }
            return try? Data(contentsOf: file)
        },
        started: { pid in
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(Int32(pid), PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
            return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec))
        })
}

/// Reads the Mac the app runs on, with commands and files that it only reads.
struct ThisMac {
    let runner: any CommandRunner
    let files: MacFiles
    let agentNames: Set<String>
    /// Text in the name or command line of Hermes, which counts as one agent. Nil when this Mac runs none.
    var hermes: String?

    func sample(at now: Date) async -> Machine {
        async let name = output("/usr/sbin/scutil", "--get", "ComputerName")
        async let physicalMemory = output("/usr/sbin/sysctl", "-n", "hw.memsize")
        async let memory = output("/usr/bin/vm_stat")
        async let processes = output("/bin/ps", "-axo", "pid=,ppid=,comm=")
        async let hermes = hermesProcesses()
        async let boot = output("/usr/sbin/sysctl", "-n", "kern.boottime")
        let agents = await self.agents(processes, hermes: hermes)
        return await Machine(
            name: trimmed(name) ?? "This Mac",
            kind: .laptop,
            online: true,
            ram: usedMemory(vmStat: memory, physicalMemory: physicalMemory),
            agents: agents?.count,
            // Finder counts a GB as 1000 MB.
            diskFreeGB: files.freeDisk().map { $0 / 1_000_000_000 },
            uptime: uptime(boot, at: now),
            agentList: agents?.map { listed($0, at: now) })
    }

    private func listed(_ agent: AgentProcess, at now: Date) -> Agent {
        guard let pid = agent.pid else { return Agent(name: agent.program) }
        let record = files.sessionRecord(pid).flatMap { try? JSONDecoder().decode(SessionRecord.self, from: $0) }
        let start = record?.since.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) } ?? files.started(pid)
        return Agent(
            name: agentName(record, folder: files.folder(pid), program: agent.program),
            seconds: start.map { Int(now.timeIntervalSince($0)) })
    }

    /// Seconds since the start in "{ sec = 1797808721, usec = 751181 } Sun Dec 20 ...", which `uptime` counts from too.
    private func uptime(_ boot: String?, at now: Date) -> Int? {
        guard let match = boot?.firstMatch(of: /sec = ([0-9]{1,12}),/), let start = Int(match.1) else { return nil }
        return max(Int(now.timeIntervalSince1970) - start, 0)
    }

    /// Nil when a list could not be read, so that the count is left out rather than too low.
    private func agents(_ processes: String?, hermes: Set<Int>?) -> [AgentProcess]? {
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
