import Foundation

/// Reads a Windows PC over one long-lived SSH connection. The collector asks for its state on every
/// sample. Nothing here waits, so a dead PC cannot delay another machine.
struct RemotePC {
    /// Without a sample for this long, the PC is offline and its connection is replaced.
    static let offlineAfter: TimeInterval = 30
    /// The wait before a new connection. It doubles after each failure.
    static let retryDelays: ClosedRange<TimeInterval> = 5...60

    /// Runs on the PC and only reads. It first looks up the process that serves this connection, `sshd` or
    /// from OpenSSH 9.8 on `sshd-session`, and ends when that is gone: Windows does not end a command whose connection was lost.
    /// PowerShell reads its input line by line, so this has to be one line. It waits 4 seconds and not 5, so that with
    /// the time its reads take and the collector's own 5 seconds a change shows within 10.
    static func probe(hermes: String? = nil) -> String {
        let hermes = hermes.map(hermesProbe)
        return [
        "$ProgressPreference = 'SilentlyContinue'",
        "$id = $PID",
        "do { $p = Get-CimInstance Win32_Process -Filter \"ProcessId=$id\"; $id = $p.ParentProcessId } while ($p -and $p.Name -notin 'sshd.exe', 'sshd-session.exe')",
        "$installed = [long](Get-CimInstance Win32_PhysicalMemory | Measure-Object Capacity -Sum).Sum",
        hermes?.setup,
        "while ($p -and (Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue)) { $os = Get-CimInstance Win32_OperatingSystem; [Console]::Out.WriteLine(\"ram $($os.FreePhysicalMemory) $($os.TotalVisibleMemorySize) $installed\")",
        vramProbe,
        hermes?.sample,
        "Start-Sleep 4 }",
        ].compactMap { $0 }.joined(separator: "; ")
    }

    /// Prints "hermes 1" while the name or command line of a process holds the text, and else "hermes 0". The command
    /// lines stay on the PC. The text goes in as Base64, whose letters cannot end the quotes around it, so
    /// PowerShell never reads it as code. It also keeps the text out of the probe's own command lines. The probe
    /// and the shell that `sshd` started it from are still left out, for a text such as "powershell".
    private static func hermesProbe(_ text: String) -> (setup: String, sample: String) {
        (
            "$hermes = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('\(Data(text.utf8).base64EncodedString())')); $own = $PID, (Get-CimInstance Win32_Process -Filter \"ProcessId=$PID\").ParentProcessId",
            "$all = Get-CimInstance Win32_Process -Property ProcessId, Name, CommandLine; if ($all) { $up = @($all | Where-Object { $_.ProcessId -notin $own -and \"$($_.Name)`n$($_.CommandLine)\".IndexOf($hermes, [StringComparison]::OrdinalIgnoreCase) -ge 0 }).Count -gt 0; [Console]::Out.WriteLine(\"hermes $([int]$up)\") }"
        )
    }

    /// Prints used and total dedicated bytes of each adapter, or "vram" alone without any. The counters know
    /// an adapter only by its LUID, and the DirectX key holds the size for each LUID. `AdapterRAM` of
    /// `Win32_VideoController` is easier to read, but it ends at 4 GB.
    private static let vramProbe = [
        "$used = @{}",
        "Get-CimInstance Win32_PerfRawData_GPUPerformanceCounters_GPUAdapterMemory -ErrorAction SilentlyContinue | ForEach-Object { $used[$_.Name] = $_.DedicatedUsage }",
        "$vram = Get-ItemProperty 'HKLM:\\SOFTWARE\\Microsoft\\DirectX\\*' -ErrorAction SilentlyContinue | ForEach-Object { $luid = 'luid_0x{0:X8}_0x{1:X8}_phys_0' -f ($_.AdapterLuid -shr 32), ($_.AdapterLuid -band 4294967295); if ($used.ContainsKey($luid)) { \"$($used[$luid]) $($_.DedicatedVideoMemory)\" } }",
        "[Console]::Out.WriteLine(\"vram $vram\")",
    ].joined(separator: "; ")

    private let remote: Config.Remote
    private let runner: any CommandRunner
    private var connection: (any RunningCommand)?
    /// When this connection last gave a sample, or was opened.
    private var heard = Date.distantPast
    private var retryAt = Date.distantPast
    private var delay = retryDelays.lowerBound
    private var ram: Memory?
    private var vram: Memory?
    private var lastSeen: Date?
    private var hermes: Bool?

    /// `saved` is this PC in the last snapshot, so "last seen" survives a restart of the app.
    init(_ remote: Config.Remote, runner: any CommandRunner, saved: Machine?) {
        self.remote = remote
        self.runner = runner
        ram = saved?.ram
        vram = saved?.vram
        lastSeen = saved?.lastSeen
        // Without the setting, a saved state is from an older config.
        hermes = remote.hermes == nil ? nil : saved?.hermes
    }

    mutating func sample(at now: Date) -> Machine {
        if let connection {
            let lines = connection.newLines()
            if let up = lines.compactMap(Self.hermesIsUp).last { hermes = up }
            // The PC prints this line with every sample. One that names no adapter removes the figure.
            if let line = lines.last(where: { $0.hasPrefix("vram") }) { vram = Self.gpuMemory(line) }
            if let memory = lines.compactMap(Self.memory).last {
                ram = memory
                lastSeen = now
                heard = now
                delay = Self.retryDelays.lowerBound
            }
            if connection.ended || !isRecent(heard, at: now) {
                connection.stop()
                self.connection = nil
                retryAt = now + delay
                delay = min(delay * 2, Self.retryDelays.upperBound)
            }
        }
        // The second test covers a clock set back.
        if connection == nil, now >= retryAt || retryAt > now + Self.retryDelays.upperBound {
            connection = try? runner.start("/usr/bin/ssh", Self.arguments(for: remote.ssh), input: Self.probe(hermes: remote.hermes))
            heard = now
        }
        return Machine(
            name: remote.name, kind: .desktop, online: lastSeen.map { isRecent($0, at: now) } ?? false,
            ram: ram, vram: vram, hermes: hermes, lastSeen: lastSeen)
    }

    private func isRecent(_ date: Date, at now: Date) -> Bool {
        abs(now.timeIntervalSince(date)) < Self.offlineAfter
    }

    /// Never asks a question, shares no connection and forwards nothing. A silent connection ends after
    /// about 15 seconds.
    private static func arguments(for alias: String) -> [String] {
        let options = [
            "BatchMode=yes", "StrictHostKeyChecking=yes", "ConnectTimeout=10", "ServerAliveInterval=5",
            "ServerAliveCountMax=3", "ControlMaster=no", "ControlPath=none", "ClearAllForwardings=yes",
            "PermitLocalCommand=no",
        ]
        // No agent, X11 or Kerberos forwarding, and no terminal, whatever the SSH config says.
        return ["-axkT"] + options.flatMap { ["-o", $0] }
            + ["--", alias, "powershell -NoProfile -NonInteractive -Command -"]
    }

    /// A line "hermes 1" or "hermes 0".
    private static func hermesIsUp(_ line: String) -> Bool? {
        line.wholeMatch(of: /hermes ([01])\s*/).map { $0.1 == "1" }
    }

    /// A line such as "ram 4000000 33000000 34359738368": free and usable KB, then installed bytes.
    /// Like on the Mac, what the hardware reserves counts as used. A PC that does not report what is
    /// installed gives 0, and then the usable memory stands in.
    private static func memory(_ line: String) -> Memory? {
        guard let match = line.wholeMatch(of: /ram (\d{1,12}) (\d{1,12}) (\d{1,15})\s*/),
            let free = Int(match.1).map({ $0 * 1024 }), let usable = Int(match.2).map({ $0 * 1024 }),
            let reported = Int(match.3), usable > 0, free <= usable
        else { return nil }
        let installed = max(reported, usable)
        return Memory(used: installed - free, installed: installed)
    }

    /// A line such as "vram 12000000000 17000000000 0 134217728": used and total bytes of each adapter.
    /// The one with the most memory counts. A GPU that shares the RAM reports a small part of it as its
    /// own, so under half a GB is none.
    private static func gpuMemory(_ line: String) -> Memory? {
        // Not \d, which also matches digits of other scripts that Int cannot read.
        guard line.wholeMatch(of: /vram( [0-9]{1,15} [0-9]{1,15})+\s*/) != nil else { return nil }
        return line.matches(of: /\ ([0-9]+) ([0-9]+)/)
            .compactMap { pair in
                guard let used = Int(pair.1), let total = Int(pair.2) else { return nil }
                return Memory(used: min(used, total), installed: total)
            }
            .filter { $0.installedGB > 0 }
            .max { $0.installed < $1.installed }
    }
}
