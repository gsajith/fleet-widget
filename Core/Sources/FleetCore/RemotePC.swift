import Foundation

/// Reads a remote machine over one long-lived SSH connection: a Windows PC, a Mac or a Linux machine. The collector asks for
/// its state on every sample. Nothing here waits, so a dead machine cannot delay another one. Here is also the probe for
/// Windows. `unixProbe` is the one for the other two.
struct RemotePC {
    /// Without a sample for this long, the PC is offline and its connection is replaced.
    static let offlineAfter: TimeInterval = 30
    /// The wait before a new connection. It doubles after each failure.
    static let retryDelays: ClosedRange<TimeInterval> = 5...60

    /// Runs on the PC and only reads. It first looks up the process that serves this connection, `sshd` or
    /// from OpenSSH 9.8 on `sshd-session`, and ends when that is gone: Windows does not end a command whose connection was lost.
    /// PowerShell reads its input line by line, so this has to be one line.
    ///
    /// `agentNames` and `hermes` go in as Base64, whose letters cannot end the quotes around it, so PowerShell never reads them
    /// as code. That also keeps the text of `hermes` out of the probe's own command lines. The probe and the shell that `sshd`
    /// started it from are still left out, for a text such as "powershell".
    ///
    /// PowerShell loads a cmdlet's module when it is first used, and looks in a folder of the user before the
    /// system's. So the first statement, which uses no cmdlet, leaves only the folder PowerShell came with.
    static func probe(agentNames: Set<String>, hermes: String? = nil) -> String {
        [
            "$env:PSModulePath = \"$PSHOME/Modules\"",
            "$ProgressPreference = 'SilentlyContinue'",
            "$id = $PID",
            "do { $p = Get-CimInstance Win32_Process -Filter \"ProcessId=$id\"; $id = $p.ParentProcessId } while ($p -and $p.Name -notin 'sshd.exe', 'sshd-session.exe')",
            "$installed = [long](Get-CimInstance Win32_PhysicalMemory | Measure-Object Capacity -Sum).Sum",
            "$agents = @('\(agentNames.sorted().map { Data($0.utf8).base64EncodedString() }.joined(separator: " "))' -split ' ' | ForEach-Object { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($_)) })",
            startWsl, readWsl, addName, writeAgents,
            "$hermes = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('\(Data((hermes ?? "").utf8).base64EncodedString())'))",
            "$own = $PID, (Get-CimInstance Win32_Process -Filter \"ProcessId=$PID\").ParentProcessId",
            "$turn = 0",
            "while ($p -and (Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue)) { $os = Get-CimInstance Win32_OperatingSystem; [Console]::Out.WriteLine(\"ram $($os.FreePhysicalMemory) $($os.TotalVisibleMemorySize) $installed\")",
            vramProbe,
            detailsProbe,
            "if ($turn++ % 6 -eq 0) { Write-Agents }",
            "Start-Sleep 5 }",
        ].joined(separator: "; ")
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

    /// Prints the free bytes of the disk Windows is on, and the seconds since Windows started. Both times are local,
    /// and daylight saving can begin or end between them.
    private static let detailsProbe = [
        "[Console]::Out.WriteLine(\"disk $((Get-CimInstance Win32_LogicalDisk -Filter \"DeviceID='$($os.SystemDrive)'\" -ErrorAction SilentlyContinue).FreeSpace)\")",
        "[Console]::Out.WriteLine(\"up $([long]($os.LocalDateTime.ToUniversalTime() - $os.LastBootUpTime.ToUniversalTime()).TotalSeconds)\")",
    ].joined(separator: "; ")

    // The functions of the probe that list processes. The PC sends every process and the counting is done
    // here. It needs the names of the agents' programs only to send what those are called, and nothing of others.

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

    /// Adds "<list> <process> <seconds> <name in Base64>" to `$names` for an agent: the name in Claude Code's own record of the
    /// session, else that of the folder it works in. Without either the name stays empty, and this Mac shows the program.
    /// Windows has no command that names the folder of another process, so Codex there gets none.
    /// `$record` is the text of the record. The seconds count from when the session got its name, else from its start,
    /// both in the record, else they are `$age`, those since the process started. Without any they are "-", and without a name too it adds nothing. `$now` is the
    /// clock of the system the agent runs in, in seconds since 1970.
    private static let addName = #"""
        function Test-Agent($program) { [bool]($agents | Where-Object { $program -eq $_ -or $program -eq "$_.exe" -or $program -eq $_.Substring(0, [Math]::Min(15, $_.Length)) }) }; \#
        function Add-Name($names, $list, $id, $record, $folder, $now, $age) { try { \#
        $session = if ($record) { try { $record | ConvertFrom-Json } catch { } }; \#
        if (-not $folder) { $folder = $session.cwd }; \#
        $name = if ([string]$session.name -match '\S') { [string]$session.name } else { @([string]$folder -split '[\\/]' | Where-Object { $_ })[-1] }; \#
        $since = @($session.nameSince, $session.startedAt | Where-Object { $_ -is [long] -and $_ -gt 0 })[0]; \#
        if ($since) { $age = if ($now) { $now - $since / 1000 } }; \#
        $age = if ($null -ne $age) { [long][Math]::Floor($age) } else { '-' }; $name = [string]$name; \#
        if ($name -or $age -ne '-') { $names.Add("$list $id $age $([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($name.Substring(0, [Math]::Min(200, $name.Length)))))") } } catch { } }
        """#

    /// Prints "agents", then the processes of Windows and of each running WSL distribution, such as
    /// "agents 4 0 System/90 4 claude.exe|1 0 init/70 1 claude". Prints "agents" alone when a list is missing,
    /// or when the line is so long that the unread output would be dropped, and the memory with it.
    /// Names are cut down to ASCII, so a character is a byte and none is a separator.
    ///
    /// WSL starts a stopped distribution to run a command in it, so only those that WSL lists as running
    /// get one, all at once and right after the list. Without the process of WSL's virtual machine nothing
    /// runs, and WSL is not asked. A command also keeps a distribution from stopping: WSL stops an idle one
    /// after 15 seconds. That is why the loop comes here only every sixth time, or 30 seconds.
    ///
    /// Before that line comes "names", such as "names 0 90 2520 cmVjaXBlLWJveA==,1 70 - c2hlZC1jYW0=", with the place of the
    /// list and the process of each agent, as `addName` writes them. In WSL its clock, the folders and the records come after
    /// the processes. A process there has its start in hundredths of a second since the system's. Each part starts with a zero byte, which no folder name can hold, so none can pass for another. The
    /// time limits keep a slow read from costing the count.
    ///
    /// In WSL the states Z and X mark a process that has ended, which is no session.
    /// Windows gives a used process number out again, so a parent younger than its child is not its parent.
    /// The Claude desktop app is no session, but its file is called claude.exe too.
    /// A process with the text of `hermes` in its name or command line is listed as ":hermes". The colon is cut from
    /// every other name. The command line stays on the PC.
    private static let writeAgents = #"""
        function Write-Agents { try { \#
        $all = @(Get-CimInstance Win32_Process); $names = New-Object Collections.Generic.List[string]; $made = @{}; $utc = [DateTime]::UtcNow; foreach ($one in $all) { $made[$one.ProcessId] = $one.CreationDate }; \#
        $lists = @(($all | ForEach-Object { \#
        $parent = if ($made[$_.ParentProcessId] -gt $_.CreationDate) { 0 } else { $_.ParentProcessId }; \#
        $name = if ($hermes -and $_.ProcessId -notin $own -and "$($_.Name)`n$($_.CommandLine)".IndexOf($hermes, [StringComparison]::OrdinalIgnoreCase) -ge 0) { ':hermes' } \#
        elseif ($_.ExecutablePath -match '\\AnthropicClaude\\|\\WindowsApps\\Claude_') { 'desktop app' } else { $_.Name -creplace '[^A-Za-z0-9_. -]', '_' }; \#
        if ($name -notin 'desktop app', ':hermes' -and (Test-Agent $_.Name)) { \#
        $file = Get-Item -ErrorAction SilentlyContinue -LiteralPath ([Environment]::GetFolderPath('UserProfile') + "/.claude/sessions/$($_.ProcessId).json"); \#
        Add-Name $names 0 $_.ProcessId $(if ($file -and $file.Length -lt 64KB) { Get-Content -Raw -Encoding UTF8 -LiteralPath $file.FullName }) '' ($utc - [DateTime]'1970-01-01').TotalSeconds \#
        $(if ($_.CreationDate) { ($utc - $_.CreationDate.ToUniversalTime()).TotalSeconds }) }; \#
        "$($_.ProcessId) $parent $name" }) -join '/'); \#
        if ($all.Name -match '^vmmem(WSL)?$') { \#
        $until = (Get-Date).AddSeconds(3); \#
        $running = @((Read-Wsl (Start-Wsl '--list --running --quiet') $until) -replace '\0' -split '[\r\n]+' | Where-Object { $_ }); \#
        if (@($running -notmatch '^[\w.][\w.-]*$').Count) { throw 'name' }; \#
        $started = @($running | ForEach-Object { Start-Wsl "--distribution $_ --exec sh -c `"cat /proc/[0-9]*/stat 2>/dev/null; printf '\0clock '; date +%s; cat /proc/uptime; timeout 1 find /proc/[0-9]*/cwd -maxdepth 0 -printf '\0%p %l' 2>/dev/null; timeout 1 find ~/.claude/sessions -maxdepth 1 -type f -name '[0-9]*.json' -size -64k -printf '\0%f ' -exec cat {} ';' 2>/dev/null; printf '\0end'`"" }); \#
        $texts = @($started | ForEach-Object { try { Read-Wsl $_ $until } catch { '' } }); \#
        if (@($texts -notmatch 'end\s*$').Count) { throw 'cut off' }; \#
        foreach ($text in $texts) { \#
        $text, $rest = $text -split '\0'; $folders = @{}; $records = @{}; $now = $up = $null; $list = $lists.Count; \#
        foreach ($one in $rest) { \#
        if ($one -match '^/proc/([0-9]+)/cwd (?s)(.+)') { $folders[$Matches[1]] = $Matches[2] } \#
        elseif ($one -match '^clock ([0-9]{1,12})\s+([0-9]{1,12})[.\s]') { $now = [long]$Matches[1]; $up = [long]$Matches[2] } \#
        elseif ($one -match '^([0-9]+)\.json (?s)(.+)') { $records[$Matches[1]] = $Matches[2] } }; \#
        $lists += ([regex]::Matches($text, '(?m)^([0-9]+) \((.*)\) [^\sZXx] ([0-9]+) (?:(?:\S+ ){17}([0-9]{1,15}) )?') | ForEach-Object { \#
        "$($_.Groups[1].Value) $($_.Groups[3].Value) $($_.Groups[2].Value -creplace '[^A-Za-z0-9_. -]', '_')"; \#
        if (Test-Agent $_.Groups[2].Value) { Add-Name $names $list $_.Groups[1].Value $records[$_.Groups[1].Value] $folders[$_.Groups[1].Value] $now \#
        $(if ($up -and $_.Groups[4].Success) { $up - [long]$_.Groups[4].Value / 100 }) } }) -join '/' } }; \#
        $line = 'agents ' + ($lists -join '|'); if ($line.Length -gt 32000) { throw 'long' }; \#
        $called = 'names ' + ($names -join ','); if ($called.Length -gt 20000) { $called = 'names' }; [Console]::Out.WriteLine($called); \#
        [Console]::Out.WriteLine($line) } catch { [Console]::Out.WriteLine('agents') } }
        """#

    let remote: Config.Remote
    private let agentNames: Set<String>
    private let runner: any CommandRunner
    private var connection: (any RunningCommand)?
    /// When this connection last gave a sample, or was opened.
    private var heard = Date.distantPast
    private var retryAt = Date.distantPast
    private var delay = retryDelays.lowerBound
    private var ram: Memory?
    private var agents: Int?
    /// Each session of the count, with the place of its list. Nil without a count, and after a restart of the app.
    private var sessions: [(list: Int, agent: AgentProcess)]?
    /// Name and age in seconds, by place of the list and process.
    private var names: [String: (name: String?, seconds: Int?)] = [:]
    private var ramInUse: Int?
    private var diskFreeGB: Int?
    private var uptime: Int?
    private var vram: Memory?
    private var lastSeen: Date?
    private var kind: Machine.Kind
    /// What the machine runs, from the config, Tailscale or its own answer. Nil while the next connection has to ask.
    private var system: RemoteSystem?
    /// While the open connection asks, the lines it printed.
    private var answer: [String]?
    /// Whether the open connection gave a sample. One that ends without may have had the wrong probe: a machine can hold two
    /// systems, and the config can name the wrong one.
    private var gaveSample = false
    private var problem: String?
    /// Why the last connection failed, as what to do about it.
    private var fix: String?

    /// `saved` is this PC in the last snapshot, so "last seen" survives a restart of the app.
    init(_ remote: Config.Remote, agentNames: Set<String>, runner: any CommandRunner, saved: Machine?) {
        self.remote = remote
        self.agentNames = agentNames
        self.runner = runner
        ram = saved?.ram
        agents = saved?.agents
        vram = saved?.vram
        ramInUse = saved?.ramInUse
        diskFreeGB = saved?.diskFreeGB
        uptime = saved?.uptime
        lastSeen = saved?.lastSeen
        kind = saved?.kind ?? .desktop
        system = believed
    }

    /// `connects` is whether it may open a connection.
    mutating func sample(at now: Date, connects: Bool = true) -> Machine {
        if let connection {
            var lines = connection.newLines()
            // An answer holds no sample, so a machine that prints on without an end is dropped like a silent one.
            if answer != nil {
                answer! += lines
                lines = []
            }
            if let line = lines.last(where: { $0.hasPrefix("agents") }) {
                sessions = openAgents(line)
                agents = sessions?.count
            }
            if let line = lines.last(where: { $0.hasPrefix("names") }) { names = Self.names(line) }
            // The PC prints this line with every sample. One that names no adapter removes the figure.
            if let line = lines.last(where: { $0.hasPrefix("vram") }) { vram = Self.gpuMemory(line) }
            if let memory = lines.compactMap(Self.memory).last {
                (ram, ramInUse) = memory
                // Finder counts a GB as 1000 MB. Windows and `df` on Linux count 1024.
                if let bytes = lines.compactMap({ Self.number($0, after: "disk") }).last {
                    diskFreeGB = bytes / (system == .macOS ? 1_000_000_000 : 1_073_741_824)
                }
                if let seconds = lines.compactMap({ Self.number($0, after: "up") }).last { uptime = seconds }
                lastSeen = now
                fix = nil
                heard = now
                gaveSample = true
                problem = nil
                if system == .windows { kind = .desktop }
                delay = Self.retryDelays.lowerBound
            }
            // Only the probes for a Mac and Linux print it.
            if let line = lines.last(where: { $0.hasPrefix("kind ") }) { kind = line == "kind laptop" ? .laptop : .desktop }
            if let found = answer.flatMap(RemoteSystem.init(answer:)) {
                stop()
                if let wanted = remote.system, wanted != found, !remote.detected {
                    problem = "\"os\" of \(remote.name) is \"\(wanted.rawValue)\", but it runs \(found.title)."
                    retryAt = now + Self.retryDelays.upperBound
                } else {
                    problem = nil
                    system = found
                    retryAt = now
                }
            } else if connection.ended || !isRecent(heard, at: now) {
                if remote.detected { fix = Self.fix(for: connection.errors) }
                stop()
                // The config's word stands again after a question that got no answer.
                if !gaveSample { system = answer == nil ? nil : believed }
                retryAt = now + delay
                delay = min(delay * 2, Self.retryDelays.upperBound)
            }
        }
        // The second test covers a clock set back.
        if connects, connection == nil, now >= retryAt || retryAt > now + Self.retryDelays.upperBound {
            let input = system?.probe(agentNames: agentNames, hermes: remote.hermes) ?? ""
            connection = try? runner.start(
                "/usr/bin/ssh", Self.arguments(for: remote.ssh, command: system?.command ?? RemoteSystem.question), input: input)
            answer = system == nil ? [] : nil
            gaveSample = false
            heard = now
        }
        // An answer serves only the connection right after it, also when that one may not open or `ssh` does not start.
        if connection == nil, system != .windows { system = nil }
        return Machine(
            name: remote.name, kind: kind, online: lastSeen.map { isRecent($0, at: now) } ?? false,
            ram: ram, vram: vram, agents: agents, lastSeen: lastSeen,
            diskFreeGB: diskFreeGB, ramInUse: ramInUse, uptime: uptime, fix: fix,
            agentList: sessions?.map { list, agent in
                let known = agent.pid.flatMap { names["\(list) \($0)"] }
                return Agent(name: known?.name ?? agent.program.replacing(/\.exe$/, with: ""), seconds: known?.seconds)
            },
            problem: problem)
    }

    /// Ends the connection.
    mutating func stop() {
        connection?.stop()
        connection = nil
        if system != .windows { system = nil }
    }

    /// The system that is taken from the config or Tailscale without a question. Either can be wrong, and Windows would look for
    /// the `exec` of the other command in folders that others may write to. So a Mac or Linux answers before every probe.
    private var believed: RemoteSystem? { remote.system == .windows ? .windows : nil }

    /// What a person has to do before `ssh` gets in. Nil when it is something else, such as a machine that is off.
    private static func fix(for errors: String) -> String? {
        // The same words for an unknown and for a changed key: the other side can write to this text too, and must not
        // choose between advice to trust it and a warning.
        if errors.contains("Host key verification failed") { return "Check its host key" }
        if errors.contains("Permission denied (") || errors.contains("Too many authentication failures") { return "Needs an SSH key" }
        if errors.contains("Connection refused") { return "Turn on SSH server" }
        return nil
    }

    private func isRecent(_ date: Date, at now: Date) -> Bool {
        abs(now.timeIntervalSince(date)) < Self.offlineAfter
    }

    /// Never asks a question, shares no connection and forwards nothing. A silent connection ends after
    /// about 15 seconds.
    private static func arguments(for alias: String, command: String) -> [String] {
        let options = [
            "BatchMode=yes", "StrictHostKeyChecking=yes", "ConnectTimeout=10", "ServerAliveInterval=5",
            "ServerAliveCountMax=3", "ControlMaster=no", "ControlPath=none", "ClearAllForwardings=yes",
            "PermitLocalCommand=no",
        ]
        // No agent, X11 or Kerberos forwarding, and no terminal, whatever the SSH config says.
        return ["-axkT"] + options.flatMap { ["-o", $0] }
            + ["--", alias, command]
    }

    /// The sessions in a line that `writeAgents` describes. Nil when one list is missing or unreadable, so
    /// that the count is left out rather than too low.
    private func openAgents(_ line: String) -> [(list: Int, agent: AgentProcess)]? {
        // Windows adds ".exe", and Linux keeps 15 characters of a name. The probe replaces the same characters.
        let names = Set(agentNames.flatMap { [$0, $0 + ".exe", String($0.prefix(15))] }
            .map { $0.replacing(/[^A-Za-z0-9_. -]/, with: "_") })
        let lists = line.dropFirst("agents ".count).split(separator: "|", omittingEmptySubsequences: false)
        let found = lists.compactMap { list in
            let text = String(list.replacing("/", with: "\n"))
            let hermes = Set(processList(text).filter { $0.command == ":hermes" }.map(\.pid))
            return FleetCore.openAgents(inProcessList: text, names: names, hermes: hermes)
        }
        guard found.count == lists.count else { return nil }
        return found.enumerated().flatMap { list, agents in agents.map { (list, $0) } }
    }

    /// The names in a line that `writeAgents` describes.
    private static func names(_ line: String) -> [String: (name: String?, seconds: Int?)] {
        let pairs = line.matches(of: /[ ,]([0-9]+ [0-9]+) (-|-?[0-9]{1,12}) ([A-Za-z0-9+\/=]*)/).map { match in
            let name = Data(base64Encoded: String(match.3)).flatMap { oneLine(String(decoding: $0, as: UTF8.self)) }
            return (String(match.1), (name: name, seconds: Int(match.2)))
        }
        return Dictionary(pairs) { _, last in last }
    }

    /// The number in a line such as "up 73420".
    private static func number(_ line: String, after label: String) -> Int? {
        line.wholeMatch(of: /([a-z]+) ([0-9]{1,18})\s*/).flatMap { $0.1 == label ? Int($0.2) : nil }
    }

    /// A line such as "ram 4000000 33000000 34359738368": free and usable KB, then installed bytes.
    /// Like on the Mac, what the hardware reserves counts as used. A PC that does not report what is
    /// installed gives 0, and then the usable memory stands in.
    private static func memory(_ line: String) -> (ram: Memory, inUse: Int)? {
        guard let match = line.wholeMatch(of: /ram ([0-9]{1,12}) ([0-9]{1,12}) ([0-9]{1,15})\s*/),
            let free = Int(match.1).map({ $0 * 1024 }), let usable = Int(match.2).map({ $0 * 1024 }),
            let reported = Int(match.3), usable > 0, free <= usable
        else { return nil }
        let installed = max(reported, usable)
        return Memory(used: installed - free, installed: installed).map { ($0, usable - free) }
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
