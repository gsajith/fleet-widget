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
        let writeAgents = writeAgents(marksHermes: hermes != nil)
        let hermes = hermes.map(hermesProbe)
        return [
        "$ProgressPreference = 'SilentlyContinue'",
        "$id = $PID",
        "do { $p = Get-CimInstance Win32_Process -Filter \"ProcessId=$id\"; $id = $p.ParentProcessId } while ($p -and $p.Name -notin 'sshd.exe', 'sshd-session.exe')",
        "$installed = [long](Get-CimInstance Win32_PhysicalMemory | Measure-Object Capacity -Sum).Sum",
        startWsl, readWsl, writeAgents,
        hermes?.setup,
        "$turn = 0",
        "while ($p -and (Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue)) { $os = Get-CimInstance Win32_OperatingSystem; [Console]::Out.WriteLine(\"ram $($os.FreePhysicalMemory) $($os.TotalVisibleMemorySize) $installed\")",
        vramProbe,
        hermes?.sample,
        "if ($turn++ % 6 -eq 0) { Write-Agents }",
        "Start-Sleep 4 }",
        ].compactMap { $0 }.joined(separator: "; ")
    }

    /// Prints "hermes 1" while the name or command line of a process holds the text, and else "hermes 0". The command
    /// lines stay on the PC. The text goes in as Base64, whose letters cannot end the quotes around it, so
    /// PowerShell never reads it as code. It also keeps the text out of the probe's own command lines. The probe
    /// and the shell that `sshd` started it from are still left out, for a text such as "powershell".
    private static func hermesProbe(_ text: String) -> (setup: String, sample: String) {
        (
            "$hermes = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('\(Data(text.utf8).base64EncodedString())')); $own = $PID, (Get-CimInstance Win32_Process -Filter \"ProcessId=$PID\").ParentProcessId; function Test-Hermes($one) { $one.ProcessId -notin $own -and \"$($one.Name)`n$($one.CommandLine)\".IndexOf($hermes, [StringComparison]::OrdinalIgnoreCase) -ge 0 }",
            "$all = Get-CimInstance Win32_Process -Property ProcessId, Name, CommandLine; if ($all) { $up = @($all | Where-Object { Test-Hermes $_ }).Count -gt 0; [Console]::Out.WriteLine(\"hermes $([int]$up)\") }"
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

    // The functions of the probe that list processes. The PC sends every process and the counting is done
    // here, so the names to match never leave this Mac.

    /// Starts `wsl.exe` with nothing on its input. The one in System32 only starts this one, and a stop
    /// would miss it. Windows names the folders, because a user can change the variables that hold them.
    /// WSL_UTF8 makes it print UTF-8.
    private static let startWsl = #"""
        function Start-Wsl($arguments) { \#
        $exe = [Environment]::GetFolderPath('ProgramFiles') + '/WSL/wsl.exe'; if (-not (Test-Path $exe)) { $exe = [Environment]::SystemDirectory + '/wsl.exe' }; \#
        $info = New-Object Diagnostics.ProcessStartInfo $exe, $arguments; \#
        $info.UseShellExecute = $false; $info.CreateNoWindow = $true; \#
        $info.RedirectStandardInput = $true; $info.RedirectStandardOutput = $true; \#
        $info.StandardOutputEncoding = [Text.Encoding]::UTF8; $info.EnvironmentVariables['WSL_UTF8'] = '1'; \#
        $process = [Diagnostics.Process]::Start($info); $process.StandardInput.Close(); \#
        @{ process = $process; output = $process.StandardOutput.ReadToEndAsync() } }
        """#

    /// What it printed. Throws when it failed, or was not done in time and was stopped.
    private static let readWsl = #"""
        function Read-Wsl($started, $until) { \#
        $left = [Math]::Max(0, [int]($until - (Get-Date)).TotalMilliseconds); \#
        if (-not ($started.output.Wait($left) -and $started.process.WaitForExit(500))) { $started.process.Kill(); throw 'late' }; \#
        if ($started.process.ExitCode -ne 0) { throw 'failed' }; \#
        $started.output.Result }
        """#

    /// Prints "agents", then the processes of Windows and of each running WSL distribution, such as
    /// "agents 4 0 System/90 4 claude.exe|1 0 init/70 1 claude". Prints "agents" alone when a list is missing,
    /// or when the line is so long that the unread output would be dropped, and the memory with it.
    /// Names are cut down to ASCII, so a character is a byte and none is a separator.
    ///
    /// WSL starts a stopped distribution to run a command in it, so only those that WSL lists as running
    /// get one, all at once and right after the list. Without the process of WSL's virtual machine nothing
    /// runs, and WSL is not asked. A command also keeps a distribution from stopping: WSL stops an idle one
    /// after 15 seconds. That is why the loop comes here only every sixth time, or about 25 seconds.
    ///
    /// In WSL the states Z and X mark a process that has ended, which is no session.
    /// Windows gives a used process number out again, so a parent younger than its child is not its parent.
    /// The Claude desktop app is no session, but its file is called claude.exe too.
    /// Hermes gets the name ":hermes", which no other process can have here.
    private static func writeAgents(marksHermes: Bool) -> String {
        let mark = marksHermes ? "if (Test-Hermes $_) { ':hermes' } else" : ""
        return #"""
        function Write-Agents { try { \#
        $all = @(Get-CimInstance Win32_Process); $made = @{}; foreach ($one in $all) { $made[$one.ProcessId] = $one.CreationDate }; \#
        $lists = @(($all | ForEach-Object { \#
        $parent = if ($made[$_.ParentProcessId] -gt $_.CreationDate) { 0 } else { $_.ParentProcessId }; \#
        $name = \#(mark)if ($_.ExecutablePath -match '\\AnthropicClaude\\|\\WindowsApps\\Claude_') { 'desktop app' } else { $_.Name -creplace '[^A-Za-z0-9_. -]', '_' }; \#
        "$($_.ProcessId) $parent $name" }) -join '/'); \#
        if ($all.Name -match '^vmmem(WSL)?$') { \#
        $until = (Get-Date).AddSeconds(3); \#
        $running = @((Read-Wsl (Start-Wsl '--list --running --quiet') $until) -replace '\0' -split '[\r\n]+' | Where-Object { $_ }); \#
        if (@($running -notmatch '^[\w.][\w.-]*$').Count) { throw 'name' }; \#
        $started = @($running | ForEach-Object { Start-Wsl "--distribution $_ --exec sh -c `"cat /proc/[0-9]*/stat 2>/dev/null; echo end`"" }); \#
        $texts = @($started | ForEach-Object { try { Read-Wsl $_ $until } catch { '' } }); \#
        if (@($texts -notmatch 'end\s*$').Count) { throw 'cut off' }; \#
        foreach ($text in $texts) { \#
        $lists += ([regex]::Matches($text, '(?m)^([0-9]+) \((.*)\) [^\sZXx] ([0-9]+) ') | ForEach-Object { \#
        "$($_.Groups[1].Value) $($_.Groups[3].Value) $($_.Groups[2].Value -creplace '[^A-Za-z0-9_. -]', '_')" }) -join '/' } }; \#
        $line = 'agents ' + ($lists -join '|'); if ($line.Length -gt 32000) { throw 'long' }; \#
        [Console]::Out.WriteLine($line) } catch { [Console]::Out.WriteLine('agents') } }
        """#
    }

    private let remote: Config.Remote
    private let agentNames: Set<String>
    private let runner: any CommandRunner
    private var connection: (any RunningCommand)?
    /// When this connection last gave a sample, or was opened.
    private var heard = Date.distantPast
    private var retryAt = Date.distantPast
    private var delay = retryDelays.lowerBound
    private var ram: Memory?
    private var agents: Int?
    private var vram: Memory?
    private var lastSeen: Date?
    private var hermes: Bool?

    /// `saved` is this PC in the last snapshot, so "last seen" survives a restart of the app.
    init(_ remote: Config.Remote, agentNames: Set<String>, runner: any CommandRunner, saved: Machine?) {
        self.remote = remote
        self.agentNames = agentNames
        self.runner = runner
        ram = saved?.ram
        agents = saved?.agents
        vram = saved?.vram
        lastSeen = saved?.lastSeen
        // Without the setting, a saved state is from an older config.
        hermes = remote.hermes == nil ? nil : saved?.hermes
    }

    mutating func sample(at now: Date) -> Machine {
        if let connection {
            let lines = connection.newLines()
            if let up = lines.compactMap(Self.hermesIsUp).last { hermes = up }
            if let line = lines.last(where: { $0.hasPrefix("agents") }) { agents = openAgents(line) }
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
            ram: ram, vram: vram, agents: agents, hermes: hermes, lastSeen: lastSeen)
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

    /// The sessions in a line that `writeAgents` describes. Nil when one list is missing or unreadable, so
    /// that the count is left out rather than too low.
    private func openAgents(_ line: String) -> Int? {
        // Windows adds ".exe", and Linux keeps 15 characters of a name. The probe replaces the same characters.
        let names = Set(agentNames.flatMap { [$0, $0 + ".exe", String($0.prefix(15))] }
            .map { $0.replacing(/[^A-Za-z0-9_. -]/, with: "_") })
        let lists = line.dropFirst("agents ".count).split(separator: "|", omittingEmptySubsequences: false)
        let counts = lists.compactMap { list in
            let text = String(list.replacing("/", with: "\n"))
            let hermes = Set(processList(text).filter { $0.command == ":hermes" }.map(\.pid))
            return FleetCore.openAgents(inProcessList: text, names: names, hermes: hermes)
        }
        return counts.count == lists.count ? counts.reduce(0, +) : nil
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
