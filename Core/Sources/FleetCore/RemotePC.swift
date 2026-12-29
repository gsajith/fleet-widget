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
    /// PowerShell reads its input line by line, so this has to be one line.
    static let probe = [
        "$ProgressPreference = 'SilentlyContinue'",
        "$id = $PID",
        "do { $p = Get-CimInstance Win32_Process -Filter \"ProcessId=$id\"; $id = $p.ParentProcessId } while ($p -and $p.Name -notin 'sshd.exe', 'sshd-session.exe')",
        "$installed = [long](Get-CimInstance Win32_PhysicalMemory | Measure-Object Capacity -Sum).Sum",
        "while ($p -and (Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue)) { $os = Get-CimInstance Win32_OperatingSystem; [Console]::Out.WriteLine(\"ram $($os.FreePhysicalMemory) $($os.TotalVisibleMemorySize) $installed\"); Start-Sleep 5 }",
    ].joined(separator: "; ")

    private let remote: Config.Remote
    private let runner: any CommandRunner
    private var connection: (any RunningCommand)?
    /// When this connection last gave a sample, or was opened.
    private var heard = Date.distantPast
    private var retryAt = Date.distantPast
    private var delay = retryDelays.lowerBound
    private var ram: Memory?
    private var lastSeen: Date?

    /// `saved` is this PC in the last snapshot, so "last seen" survives a restart of the app.
    init(_ remote: Config.Remote, runner: any CommandRunner, saved: Machine?) {
        self.remote = remote
        self.runner = runner
        ram = saved?.ram
        lastSeen = saved?.lastSeen
    }

    mutating func sample(at now: Date) -> Machine {
        if let connection {
            if let memory = connection.newLines().compactMap(Self.memory).last {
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
            connection = try? runner.start("/usr/bin/ssh", Self.arguments(for: remote.ssh), input: Self.probe)
            heard = now
        }
        return Machine(
            name: remote.name, kind: .desktop, online: lastSeen.map { isRecent($0, at: now) } ?? false,
            ram: ram, lastSeen: lastSeen)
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
