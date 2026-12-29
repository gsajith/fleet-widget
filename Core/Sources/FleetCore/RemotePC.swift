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

    private let remote: Config.Remote
    private let runner: any CommandRunner
    private var connection: (any RunningCommand)?
    /// When this connection last gave a sample, or was opened.
    private var heard = Date.distantPast
    private var retryAt = Date.distantPast
    private var delay = retryDelays.lowerBound
    private var ram: Memory?
    private var lastSeen: Date?
    private var hermes: Bool?

    /// `saved` is this PC in the last snapshot, so "last seen" survives a restart of the app.
    init(_ remote: Config.Remote, runner: any CommandRunner, saved: Machine?) {
        self.remote = remote
        self.runner = runner
        ram = saved?.ram
        lastSeen = saved?.lastSeen
        // Without the setting, a saved state is from an older config.
        hermes = remote.hermes == nil ? nil : saved?.hermes
    }

    mutating func sample(at now: Date) -> Machine {
        if let connection {
            let lines = connection.newLines()
            if let up = lines.compactMap(Self.hermesIsUp).last { hermes = up }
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
            ram: ram, hermes: hermes, lastSeen: lastSeen)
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
}
