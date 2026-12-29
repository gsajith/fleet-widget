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
        var ended: Bool { false }
        func stop() {}
    }
}

private let ram = "ram 4194304 33000000 34359738368"

/// The PC on each sample after the first, which only connects.
private func machines(_ answers: [[String]], agents: String = "") async throws -> [Machine] {
    let config = try Config(json: Data(#"{\#(agents) "machines": [{"name": "Attic PC", "ssh": "secret-alias"}]}"#.utf8))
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
    let config = try Config(json: Data(#"{"machines": [{"name": "Attic PC", "ssh": "secret-alias"}]}"#.utf8))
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
        atexit { fputs("\n!!! SKIPPED: the PC probe was NOT tested, because PowerShell 7 is not installed. See \"Work on it\" in the README.\n", stderr) }
    }
    return found
}()

/// Runs the probe in PowerShell on this Mac for some loops, with made-up processes and a `wsl.exe` that
/// answers with `list` and `processes`, shell commands. Returns the lines with the seconds since the start,
/// and what `wsl.exe` was asked. With a `hermes` text there are two processes of Hermes, one named like an agent
/// that started another agent through a shell, and the probe itself holds the text too.
private func probe(
    loops: Int = 1, virtualMachine: Bool = true, list: String = "echo Attic", processes: String = "echo '1 (init) S 0 0'; echo '7 (claude) S 1 0'; echo end", hermes: String? = nil
) throws -> (lines: [(at: TimeInterval, text: String)], asked: [String]) {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder.appending(path: "WSL"), withIntermediateDirectories: true)
    let wsl = folder.appending(path: "WSL/wsl.exe"), log = folder.appending(path: "asked")
    try """
        #!/bin/sh
        echo "$*" >> '\(log.path)'
        case "$1" in --list) \(list);; *) \(processes);; esac
        """.write(to: wsl, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wsl.path)
    // The stand-ins replace what reads Windows. The wait is short, and `Get-Process` ends the loop.
    let windows = """
        $script:left = \(loops); $day = Get-Date '2026-01-01'; \
        function Row($id, $parent, $name, $path, $age, $line) { [pscustomobject]@{ ProcessId = [uint32]$id; ParentProcessId = [uint32]$parent; Name = $name; ExecutablePath = $path; CreationDate = $day.AddMinutes($age); CommandLine = $line } }; \
        function Get-CimInstance($class, $Filter) { \
        if ($class -eq 'Win32_OperatingSystem') { [pscustomobject]@{ FreePhysicalMemory = 4194304; TotalVisibleMemorySize = 33000000 } } \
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
    let probe = RemotePC.probe(hermes: hermes)
    try #require(probe.contains(programFiles))
    let script = probe.replacing(programFiles, with: "'\(folder.path)'")
    let process = Process(), input = Pipe(), output = Pipe()
    process.executableURL = URL(filePath: try #require(powerShell))
    process.arguments = ["-NoProfile", "-NonInteractive", "-Command", "-"]
    process.environment = ["PATH": "/usr/bin:/bin", "HOME": folder.path, "TERM": "dumb"]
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
    lines.removeAll { $0.1.hasPrefix("vram") }
    return (lines, asked.split(separator: "\n").map(String.init))
}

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
        let inside = "--exec sh -c cat /proc/[0-9]*/stat 2>/dev/null; echo end"
        #expect(Set(result.asked.dropFirst()) == ["--distribution Attic \(inside)", "--distribution Shed \(inside)"])
        #expect(result.asked.count == 3)
    }

    @Test func findsHermesOnThePCAndNeverItself() async throws {
        let up = try #require(try probe(hermes: "hermes-courier").lines.last?.text)
        #expect(up.contains("/30 4 :hermes/31 30 cmd.exe/32 31 claude.exe/33 4 :hermes/"))
        #expect(try await count(up) == 4)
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
        #expect(RemotePC.probe().contains("Start-Sleep 5"))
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
