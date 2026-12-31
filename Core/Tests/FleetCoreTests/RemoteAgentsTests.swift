import Foundation
import Synchronization
import Testing

@testable import FleetCore

// How the PC's agents are counted from what the probe prints, and what the probe does on the PC.

/// A PC that prints the next of these on each sample. The last one repeats.
private final class Printer: CommandRunner {
    let answers: Mutex<[[String]]>
    init(_ answers: [[String]]) { self.answers = Mutex(answers) }

    func run(_ executable: String, _ arguments: [String]) async throws -> String {
        try await ScriptedRunner(answers: healthy).run(executable, arguments)
    }
    func start(_ executable: String, _ arguments: [String], input: String) throws -> any RunningCommand { Connection(printer: self) }

    private struct Connection: RunningCommand {
        let printer: Printer
        func newLines() -> [String] { printer.answers.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] } }
        var errors: String { "" }
        var ended: Bool { false }
        func stop() {}
    }
}

private let ram = "ram 4194304 33000000 34359738368"

/// The PC on each sample after the first, which only connects.
private func machines(_ answers: [[String]], agents: String = "") async throws -> [Machine] {
    let config = try Config(json: Data(#"{\#(agents) "machines": [{"name": "Attic PC", "ssh": "secret-alias", "os": "windows"}]}"#.utf8))
    var result: [Machine] = []
    await Collector(
        runner: Printer(answers), clock: FakeClock(until: Double(answers.count) * Collector.sampleInterval), config: config
    ).run { result.append($0.machines[1]) }
    return Array(result.dropFirst())
}

private func count(_ line: String, agents: String = "") async throws -> Int? {
    let machine = try #require(try await machines([[ram, line]], agents: agents).last)
    #expect(machine.online)
    #expect(machine.ram?.percent == 88)
    return machine.agents
}

@Test func theCountIsWindowsAndEveryRunningDistributionTogether() async throws {
    // Process 20 is an agent in all three lists. Each list has its own process numbers.
    let line = "agents 4 0 System/20 4 claude.exe/21 4 codex.exe|1 0 init/20 1 claude|1 0 init/20 1 codex"
    #expect(try await count(line) == 4)
}

@Test func aWrapperOnThePCAndTheAgentItStartsAreOne() async throws {
    let line = "agents 4 0 System/20 4 claude.exe/21 20 cmd.exe/22 21 claude.exe|1 0 init/30 1 claude/31 30 bash/32 31 codex"
    #expect(try await count(line) == 2)
}

@Test func onlyTheWholeNameIsAnAgent() async throws {
    let line = "agents 4 0 System/20 4 claude-helper.exe/21 4 desktop app/22 4 node.exe|1 0 init/30 1 claude code"
    #expect(try await count(line) == 0)
}

@Test func hermesIsOneAgentAndOnlyInACount() async throws {
    let windows = "agents 4 0 System/20 4 claude.exe"
    #expect(try await count(windows) == 1)
    #expect(try await count(windows + "/21 4 :hermes") == 2)
    #expect(try await count(windows + "/21 4 :hermes/22 4 :hermes/23 22 claude.exe") == 2)
    #expect(try await count(windows + "/21 4 :hermes|") == nil)
}

@Test(arguments: [
    // WSL did not answer, the lists are missing, and one of two lists cannot be read.
    "agents", "agents ", "agents 4 0 System/20 4 claude.exe|", "agents 4 0 System/20 4 claude.exe|Zugriff verweigert",
])
func aMissingListLeavesTheCountOutAndKeepsTheMemory(line: String) async throws {
    #expect(try await count(line) == nil)
}

@Test func theCountStaysUntilTheNextListAndGoesWhenThatFails() async throws {
    let list = "agents 4 0 System/20 4 claude.exe"
    let all = try await machines([[ram, list], [ram], [ram, "agents"], [ram]])
    #expect(all.map(\.agents) == [1, 1, nil, nil])
}

@Test func theConfigNamesTheAgentsOnEveryMachine() async throws {
    let line = "agents 4 0 System/20 4 claude.exe/21 4 made-up-agent-cli.exe|1 0 init/30 1 made-up-agent-c"
    // Linux cuts the name off after 15 characters.
    #expect(try await count(line, agents: #""agents": ["made-up-agent-cli"],"#) == 2)

    // The probe has replaced the plus sign.
    #expect(try await count("agents 4 0 System/20 4 my_agent.exe|1 0 init/30 1 my_agent", agents: #""agents": ["my+agent"],"#) == 2)

    var answers = healthy
    answers["ps"] = "1 0 /sbin/launchd\n20 1 claude\n21 1 /opt/tools/made-up-agent-cli\n22 1 made-up-agent-c\n"
    var mac: Machine?
    let config = try Config(json: Data(#"{"agents": ["made-up-agent-cli"]}"#.utf8))
    await Collector(runner: ScriptedRunner(answers: answers), clock: FakeClock(), config: config).run { mac = $0.machines[0] }
    #expect(mac?.agents == 1)
}

@Test func anOfflinePCKeepsItsLastCountThroughARestart() async throws {
    var saved = Snapshot(takenAt: FakeClock.start, machines: [])
    saved.machines = [
        Machine(name: "Studio Laptop", kind: .laptop, online: true),
        Machine(name: "Attic PC", kind: .desktop, online: true, agents: 3, lastSeen: FakeClock.start - 60),
    ]
    var pc: Machine?
    let config = try Config(json: Data(#"{"machines": [{"name": "Attic PC", "ssh": "secret-alias", "os": "windows"}]}"#.utf8))
    await Collector(runner: ScriptedRunner(answers: healthy), clock: FakeClock(), config: config)
        .run(after: saved) { pc = $0.machines[1] }
    #expect(pc?.online == false)
    #expect(pc?.agents == 3)
}

// MARK: - The probe itself

/// Without it the tests of the probe are skipped, and the last line of the test output says so.
private let powerShell: String? = {
    let found = ([URL(filePath: #filePath).appending(path: "../../../../build/pwsh").standardized.path]
        + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init))
        .map { $0 + "/pwsh" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    if found == nil {
        atexit { fputs("\n!!! SKIPPED: the PC probe was NOT tested, because PowerShell 7 is not installed. See docs/development.md.\n", stderr) }
    }
    return found
}()

/// Runs the probe in PowerShell on this Mac for some loops, with made-up processes and a `wsl.exe` that
/// answers with `list` and `processes`, shell commands. Returns the lines with the seconds since the start,
/// and what `wsl.exe` was asked. With a `hermes` text there are two processes of Hermes, one named like an agent
/// that started another agent through a shell, and the probe itself holds the text too.
private func probe(
    loops: Int = 1, agents: Set<String> = ["claude", "codex"], records: [Int: String] = [:], keepDetails: Bool = false, keepNames: Bool = false, daysUp: Int = 2, startedAgo minutes: Int? = nil, virtualMachine: Bool = true, list: String = "echo Attic", processes: String = "echo '1 (init) S 0 0'; echo '7 (claude) S 1 0'; echo end", hermes: String? = nil
) throws -> (lines: [(at: TimeInterval, text: String)], asked: [String]) {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let home = folder.appending(path: ".claude/sessions")
    for made in [folder.appending(path: "WSL"), home] { try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true) }
    for (pid, record) in records { try record.write(to: home.appending(path: "\(pid).json"), atomically: true, encoding: .utf8) }
    let wsl = folder.appending(path: "WSL/wsl.exe"), log = folder.appending(path: "asked")
    try """
        #!/bin/sh
        printf '%s\\n' "$*" >> '\(log.path)'
        case "$1" in --list) \(list);; *) \(processes);; esac
        """.write(to: wsl, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wsl.path)
    // The stand-ins replace what reads Windows. The wait is short, and `Get-Process` ends the loop.
    let windows = """
        $script:left = \(loops); $day = Get-Date '2026-01-01'; $first = \(minutes.map { "(Get-Date).AddMinutes(-\($0))" } ?? "$day"); \
        function Row($id, $parent, $name, $path, $age, $line) { [pscustomobject]@{ ProcessId = [uint32]$id; ParentProcessId = [uint32]$parent; Name = $name; ExecutablePath = $path; CreationDate = $first.AddMinutes($age); CommandLine = $line } }; \
        function Get-CimInstance($class, $Filter) { \
        if ($class -eq 'Win32_OperatingSystem') { [pscustomobject]@{ FreePhysicalMemory = 4194304; TotalVisibleMemorySize = 33000000; SystemDrive = 'D:'; LastBootUpTime = $day; LocalDateTime = $day.AddDays(\(daysUp)).AddSeconds(5.7) } } \
        elseif ($class -eq 'Win32_LogicalDisk') { if ($Filter -eq "DeviceID='D:'") { [pscustomobject]@{ FreeSpace = [uint64]784000000000 } } } \
        elseif ($class -eq 'Win32_PhysicalMemory') { [pscustomobject]@{ Capacity = 34359738368 } } \
        elseif ($Filter) { Row 9 4 'sshd.exe' '' 0 } \
        else { Row 4 0 'System' '' 0; Row 20 4 'claude.exe' 'C:\\tools\\claude.exe' 9; Row 21 20 'codex.exe' '' 5; \
        Row 22 4 'claude.exe' 'C:\\Apps\\AnthropicClaude\\app-1\\claude.exe' 1; Row 23 4 ('odd/na|me' + [char]0xF6 + '.exe') '' 1; \
        if (\(virtualMachine ? "$true" : "$false")) { Row 24 4 'vmmemWSL' '' 1 }; \
        if (\(hermes == nil ? "$false" : "$true")) { Row 30 4 'codex.exe' '' 2 'codex.exe run Hermes-Courier'; Row 31 30 'cmd.exe' '' 3; Row 32 31 'claude.exe' '' 4; \
        Row 33 4 'python.exe' '' 2 'python.exe hermes-courier worker'; Row $PID 4 'pwsh.exe' '' 1 'hermes-courier only-the-probe' } } }; \
        function Get-Process { $script:left-- -gt 0 }; function Start-Sleep { };
        """
    let programFiles = "[Environment]::GetFolderPath('ProgramFiles')"
    let real = RemotePC.probe(agentNames: agents, hermes: hermes)
    try #require(real.contains(programFiles))
    let script = real.replacing(programFiles, with: "'\(folder.path)'")
    let process = Process(), input = Pipe(), output = Pipe()
    process.executableURL = URL(filePath: try #require(powerShell))
    process.arguments = ["-NoProfile", "-NonInteractive", "-Command", "-"]
    process.environment = ["PATH": "/usr/bin:/bin", "HOME": folder.path, "TERM": "dumb", "TZ": "America/New_York"]
    (process.standardInput, process.standardOutput) = (input, output)
    try process.run()
    input.fileHandleForWriting.write(Data((windows + "\n" + script + "\n").utf8))
    try input.fileHandleForWriting.close()
    let started = Date.now
    var lines: [(TimeInterval, String)] = [], unread = Data()
    while case let data = output.fileHandleForReading.availableData, !data.isEmpty {
        unread += data
        while let end = unread.firstIndex(of: UInt8(ascii: "\n")) {
            lines.append((Date.now.timeIntervalSince(started), String(decoding: unread[unread.startIndex..<end], as: UTF8.self)))
            unread = Data(unread[(end + 1)...])
        }
    }
    let asked = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
    // RemotePCTests covers the vram line, which is empty here.
    lines.removeAll { $0.1.hasPrefix("vram") || !keepDetails && details.contains($0.1) || !keepNames && $0.1.hasPrefix("names") }
    return (lines, asked.split(separator: "\n").map(String.init))
}

/// What the probe prints of the made-up disk and start with every sample.
private let details = ["disk 784000000000", "up 172806"]

private let windowsList = "agents 4 0 System/20 4 claude.exe/21 0 codex.exe/22 4 desktop app/23 4 odd_na_me_.exe"

@Suite(.enabled(if: powerShell != nil, "PowerShell 7 is not installed"))
struct ProbeTests {
    @Test func printsTheMemoryThenTheProcessesOfWindowsAndWSL() async throws {
        let result = try probe(processes: "echo '1 (init) S 0 0'; echo '7 (claude) S 1 0'; echo '8 (ö/d|d) S 1 0'; echo '9 (claude) Z 1 0'; echo end")
        #expect(result.lines.map(\.text) == [ram, windowsList + "/24 4 vmmemWSL|1 0 init/7 1 claude/8 1 __d_d"])
        // 20, 21, whose parent's number was given out again, and 7 in WSL. Not the desktop app.
        #expect(try await count(result.lines[1].text) == 3)
    }

    /// "Attic" and "Shed" run, and "Garage" is stopped. WSL would start it to run a command in it.
    @Test func sendsNoCommandIntoAStoppedDistribution() throws {
        let list = #"case "$*" in *--running*) printf 'Attic\r\nShed\r\n';; *) printf 'Attic\r\nShed\r\nGarage\r\n';; esac"#
        let result = try probe(list: list)
        #expect(result.asked.first == "--list --running --quiet")
        let inside = #"--exec sh -c cat /proc/[0-9]*/stat 2>/dev/null; printf '\0clock '; date +%s; cat /proc/uptime; timeout 1 find /proc/[0-9]*/cwd -maxdepth 0 -printf '\0%p %l' 2>/dev/null; timeout 1 find ~/.claude/sessions -maxdepth 1 -type f -name '[0-9]*.json' -size -64k -printf '\0%f ' -exec cat {} ';' 2>/dev/null; printf '\0end'"#
        #expect(Set(result.asked.dropFirst()) == ["--distribution Attic \(inside)", "--distribution Shed \(inside)"])
        #expect(result.asked.count == 3)
    }

    /// The names in the last "names" line, as the panel gets them.
    private func listed(_ result: (lines: [(at: TimeInterval, text: String)], asked: [String])) async throws -> [String]? {
        try await machines([result.lines.map(\.text)]).last?.agentNames
    }

    @Test func namesEachAgentByItsRecordAndElseItsFolder() async throws {
        // 20 is Claude Code on Windows, 21 Codex. The records of 4 and 23 belong to no agent.
        let records = [20: #"{"pid":20,"cwd":"C:\\work\\shed-cam","name":"Fix the \"ö\" / login"}"#, 23: #"{"name":"not an agent"}"#]
        let inWSL = #"""
            echo '7 (claude) S 1 0'; echo '8 (codex) S 1 0'; echo '9 (bash) S 1 0'; echo '10 (claude) S 1 0'; \
            printf '\0/proc/7/cwd /home/me/one\0/proc/8/cwd /home/me/recipe box\0/proc/9/cwd /home/me/private'; \
            printf '\0%s' '7.json {"name":"Label the photos","cwd":"/home/me/one"}' '10.json {"cwd":"/home/me/bird-feeder"}'; printf '\0end'
            """#
        let result = try probe(records: records, keepNames: true, processes: inWSL)
        let names = try await listed(result)
        #expect(names == ["Fix the \"ö\" / login", "codex", "Label the photos", "recipe box", "bird-feeder"])
        // Nothing of a process that is no agent.
        #expect(result.lines.first { $0.text.hasPrefix("names") }?.text.split(separator: ",").count == 5)
    }

    /// Windows and WSL each count by their own clock. That of WSL is years behind here. In its list of processes
    /// 8 started 420 seconds before the 93,784 since the start, and the line of 11 is cut short.
    @Test func theTimeOnATaskIsReadByTheClockOfItsSystem() async throws {
        let hour = Int(Date.now.timeIntervalSince1970 * 1000) - 5_070_000
        func stat(_ pid: Int, _ name: String) -> String { "echo '\(pid) (\(name)) S 1 \(Array(repeating: "7", count: 17).joined(separator: " ")) 9336400 8 9'; " }
        let inWSL = stat(7, "claude") + stat(8, "codex") + stat(9, "claude") + stat(10, "claude") + #"""
            echo '11 (codex) S 1 0'; printf '\0clock 1000010000\n93784.52 1000.00\n'; \
            printf '\0%s' '7.json {"nameSince":1000009000500,"startedAt":1000000000000}' '9.json {"nameSince":"x","startedAt":1000004960000}' '10.json {"nameSince":1000099999000}'; printf '\0end'
            """#
        func times(_ record: String, _ processes: String) async throws -> [String?]? {
            try await machines([try probe(records: [20: record], keepNames: true, processes: processes).lines.map(\.text)]).last?.agentList?.map(\.timeText)
        }
        let all = try await times(#"{"nameSince":\#(hour),"startedAt":1000}"#, inWSL)
        #expect(all?.first == "1.4h")
        #expect(all?.suffix(5) == ["16m", "7m", "1.4h", nil, nil])
        #expect(try await times(#"{"nameSince":null,"startedAt":\#(hour)}"#, inWSL)?.first == "1.4h")
        // Without a clock only the time of the process is left out, and the name and the count stay.
        for clock in ["", "99999999999999999999"] {
            #expect(try await times("{}", inWSL.replacing("1000010000", with: clock))?.suffix(5) == [nil, nil, nil, nil, nil])
        }
    }

    /// Process 21, Codex on Windows, has no record.
    @Test func anAgentWithoutARecordCountsFromTheStartOfItsProcess() async throws {
        let result = try probe(keepNames: true, startedAgo: 95, virtualMachine: false)
        #expect(try await machines([result.lines.map(\.text)]).last?.agentList?.map(\.timeText) == ["1.4h", "1.5h"])
    }

    /// What is wrong with a record or the reads after the processes costs a name and not the count.
    @Test func aBrokenRecordCostsTheNameAndNotTheCount() async throws {
        let result = try probe(records: [20: "{\"name\":"], keepNames: true, processes: #"echo '7 (claude) S 1 0'; printf '\0%s\n' '7.json [1,' 'x' '99 (claude) S 1 0' end"#)
        #expect(try await listed(result) == ["claude", "codex", "claude"])
    }

    @Test func aFolderAtTheTopHasItsNameToo() async throws {
        let inWSL = #"echo '7 (codex) S 1 0'; printf '\0/proc/7/cwd /workspace\0end'"#
        #expect(try await listed(try probe(records: [20: #"{"cwd":"D:"}"#], keepNames: true, processes: inWSL)) == ["D:", "codex", "workspace"])
    }

    /// A line break in a folder's name starts no record or folder of another process.
    @Test func aFolderNameCannotNameAnotherAgent() async throws {
        let inWSL = #"""
            echo '7 (codex) S 1 0'; echo '8 (codex) S 1 0'; \
            printf '\0/proc/7/cwd /home/me/x\n8.json {"name":"forged"}\n/proc/8/cwd /home/me/forged\0/proc/8/cwd /home/me/recipe-box\0end'
            """#
        #expect(try await listed(try probe(keepNames: true, processes: inWSL))?.last == "recipe-box")
        #expect(try await listed(try probe(keepNames: true, processes: inWSL.replacing(#"\0/proc/8/cwd /home/me/recipe-box"#, with: "")))?.last == "codex")
    }

    /// The program names go in as data. A curly quote ends a string in PowerShell too.
    @Test func theProgramNamesAreNeverCode() async throws {
        let names: Set = ["it's ’); [Console]::Out.WriteLine(1); $(\"x\") `n", "claude"]
        #expect(!RemotePC.probe(agentNames: names).contains("WriteLine(1)"))
        #expect(try probe(agents: names, virtualMachine: false).lines.map(\.text) == [ram, windowsList])
    }

    @Test func printsTheDiskAndTheTimeSinceTheStart() async throws {
        let result = try probe(keepDetails: true)
        let machine = try await machines([result.lines.map(\.text)]).last
        #expect(machine?.diskText == "730 GB")
        #expect(machine?.uptimeText == "2d")
        // From January to July. The clock was set forward, and an hour of the 200 days never was.
        #expect(try probe(keepDetails: true, daysUp: 200).lines.contains { $0.text == "up \(200 * 86400 - 3600 + 6)" })
    }

    @Test func findsHermesOnThePCAndNeverItself() async throws {
        let up = try #require(try probe(hermes: "hermes-courier").lines.last?.text)
        #expect(up.contains("/30 4 :hermes/31 30 cmd.exe/32 31 claude.exe/33 4 :hermes/"))
        #expect(try await count(up) == 4)
        #expect(try await machines([[ram, up]]).last?.agentNames == ["claude", "codex", "Hermes", "claude"])
        // The command line stays on the PC.
        #expect(!up.lowercased().contains("courier"))

        let down = try #require(try probe(hermes: "only-the-probe").lines.last?.text)
        #expect(!down.contains(":hermes"))
        #expect(try await count(down) == 4)
    }

    @Test func asksWSLNothingWhileItsVirtualMachineIsStopped() throws {
        let result = try probe(virtualMachine: false)
        #expect(result.asked.isEmpty)
        #expect(result.lines.last?.text == windowsList)
    }

    @Test func noRunningDistributionLeavesTheWindowsList() throws {
        let result = try probe(list: ":")
        #expect(result.asked == ["--list --running --quiet"])
        #expect(result.lines.last?.text == windowsList + "/24 4 vmmemWSL")
    }

    /// WSL stops a distribution 15 seconds after its last process. A command more often than that would
    /// keep it running.
    @Test func looksIntoWSLOnceInSixLoops() throws {
        let result = try probe(loops: 7)
        #expect(result.lines.count { $0.text == ram } == 7)
        #expect(result.asked.count { $0.hasPrefix("--list") } == 2)
        #expect(RemotePC.probe(agentNames: []).contains("Start-Sleep 5"))
    }

    @Test(arguments: [
        ("exec sleep 60", "echo end"), ("echo Attic", "exec sleep 60"), ("exit 1", "echo end"),
        ("echo Attic", "exit 1"), ("echo Attic", "echo '1 (init) S 0 0'"), ("echo 'Two words'", "echo end"),
        // More processes than fit in what the app keeps unread.
        ("echo Attic", #"awk 'BEGIN { for (i = 1; i < 4000; i++) print i " (made-up) S 0 0" }'; echo end"#),
    ])
    func aWSLThatDoesNotAnswerCostsTheCountAndNotTheMemory(list: String, processes: String) throws {
        let result = try probe(loops: 2, list: list, processes: processes)
        #expect(result.lines.map(\.text) == [ram, "agents", ram])
        // Far from the 30 seconds that make a PC offline.
        #expect(result.lines[2].at - result.lines[0].at < 10)
    }
}
