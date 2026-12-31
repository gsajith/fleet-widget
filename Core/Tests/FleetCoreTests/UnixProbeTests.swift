import Darwin
import Foundation
import Testing

@testable import FleetCore

// What the probe for a Mac and for Linux prints, run by shells of this Mac. Linux itself is made up here.

private let shells = ["/bin/sh", "/bin/dash"]

/// Runs the script for some turns without the waits, and returns its lines. With `files`, programs in "bin/" come before
/// the system's, and "proc/" and "sys/" stand for the folders of Linux. The home folder is the same folder.
private func probe(
    _ system: RemoteSystem, shell: String = "/bin/sh", turns: Int = 1, agents: Set<String> = ["claude", "codex"],
    hermes: String? = nil, files: [String: String]? = nil, links: [String: String] = [:]
) throws -> [String] {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    func place(_ path: String) throws -> URL {
        let url = folder.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return url
    }
    for (path, text) in files ?? [:] {
        try text.write(to: place(path), atomically: true, encoding: .utf8)
        if path.hasPrefix("bin/") { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appending(path: path).path) }
    }
    for (path, target) in links { try FileManager.default.createSymbolicLink(atPath: place(path).path, withDestinationPath: target) }
    var script = unixProbe(for: system, agentNames: agents, hermes: hermes)
    var changes = ["sleep 5": "[ $turn -lt \(turns) ] || exit"]
    if files != nil {
        changes["PATH=/usr/bin"] = "PATH=\(folder.path)/bin:/usr/bin"
        if system == .linux {
            changes["/proc/"] = "\(folder.path)/proc/"
            changes["/sys/"] = "\(folder.path)/sys/"
        }
    }
    for (old, new) in changes {
        try #require(script.contains(old))
        script = script.replacing(old, with: new)
    }
    let process = Process(), input = Pipe(), output = Pipe()
    process.executableURL = URL(filePath: shell)
    process.environment = ["HOME": files == nil ? NSHomeDirectory() : folder.path, "PATH": "/usr/bin:/bin"]
    (process.standardInput, process.standardOutput, process.standardError) = (input, output, FileHandle.nullDevice)
    try process.run()
    let limit = DispatchWorkItem { kill(process.processIdentifier, SIGKILL) }
    DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: limit)
    defer { limit.cancel() }
    input.fileHandleForWriting.write(Data((script + "\n").utf8))
    try input.fileHandleForWriting.close()
    let data = try output.fileHandleForReading.readToEnd() ?? Data()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
}

/// The machine a card shows after these lines.
private func machine(_ lines: [String], _ system: RemoteSystem, agents: Set<String> = ["claude", "codex"]) async throws -> Machine {
    struct Lines: CommandRunner {
        let lines: [String]
        let system: RemoteSystem
        func run(_ executable: String, _ arguments: [String]) async throws -> String {
            try await ScriptedRunner(answers: healthy).run(executable, arguments)
        }
        func start(_ executable: String, _ arguments: [String], input: String) throws -> any RunningCommand {
            Printed(lines: arguments.last == RemoteSystem.question ? answers[system]! : lines)
        }
        struct Printed: RunningCommand {
            let lines: [String]
            var ended: Bool { false }
            var errors: String { "" }
            func newLines() -> [String] { lines }
            func stop() {}
        }
    }
    var config = Config()
    config.agentNames = agents
    config.remotes = [Config.Remote(name: "Shed Box", ssh: "secret-alias")]
    var result: Machine?
    await Collector(runner: Lines(lines: lines, system: system), clock: FakeClock(until: 10), config: config).run { result = $0.machines[1] }
    return try #require(result)
}

@Test(arguments: shells)
func theMacProbeReadsWhatTheAppReadsOfThisMac(shell: String) async throws {
    func here() async -> Machine {
        await ThisMac(runner: SystemCommandRunner(), files: .real, agentNames: ["claude", "codex"]).sample(at: .now)
    }
    let before = await here()
    let there = try await machine(try probe(.macOS, shell: shell), .macOS)
    let after = await here()
    #expect(there.online && there.vram == nil)
    // Builds and other programs can move the memory in between.
    let own = try [#require(before.ram?.percent), #require(after.ram?.percent)].sorted()
    #expect(try (own[0] - 3...own[1] + 3).contains(#require(there.ram?.percent)))
    #expect(there.ram?.installed == after.ram?.installed)
    #expect(abs(try #require(there.uptime) - #require(after.uptime)) <= 60)
    #expect(try #require(there.diskFreeGB) > 0)
    // A session can open or close in between. The counts alone are compared, so a failure prints no name.
    #expect([before.agents, after.agents].contains(there.agents))
    #expect(there.agentNames?.count == there.agents)
}

/// The same answer of `vm_stat` for both, so nothing moves in between.
@Test(arguments: shells)
func theMacProbeCountsTheMemoryAsTheAppDoes(shell: String) async throws {
    let mac = await ThisMac(runner: ScriptedRunner(answers: healthy), files: .real, agentNames: []).sample(at: .now)
    let files = ["bin/vm_stat": "#!/bin/sh\ncat \"$HOME/pages\"", "pages": healthy["vm_stat"]!, "bin/sysctl": "#!/bin/sh\necho 17179869184"]
    let there = try await machine(try probe(.macOS, shell: shell, files: files), .macOS)
    #expect(there.ram?.used == mac.ram?.used && there.ram?.installed == mac.ram?.installed)
    #expect(there.ram?.percent == 60)
}

private let meminfo = "MemTotal:       16384000 kB\nMemFree:         1000000 kB\nMemAvailable:    4096000 kB\n"
private let df = "#!/bin/sh\nprintf 'Filesystem 1024-blocks Used Available Capacity Mounted on\\n/dev/made-up 1000000000 1 402653184 1%% /\\n'"

/// The list with the user of each process in front, this one without another.
private func owned(_ processes: String, by user: uid_t = getuid()) -> String {
    processes.split(separator: "\n").map { "\(user) \($0)" }.joined(separator: "\n")
}

/// Prints the process list, or the command lines when those are asked for.
private func ps(_ processes: String, arguments: String = "") -> String {
    "#!/bin/sh\ncase \"$*\" in *comm=*) printf '%s\\n' '\(owned(processes))';; *) printf '%s\\n' \"\(arguments)\";; esac"
}

private let processes = """
        1     0 Ss   systemd
        2     0 S    kthreadd
       20     1 Sl   claude
       21    20 S    sh
       22    21 Sl   codex
       30     1 Sl   codex
       40     1 Z    claude <defunct>
       50     1 S    secret-program
    """

private func linux(_ more: [String: String] = [:], ps list: String = ps(processes)) -> [String: String] {
    [
        "bin/uname": "#!/bin/sh\necho Linux", "bin/df": df, "bin/ps": list, "bin/timeout": "#!/bin/sh\nshift\nexec \"$@\"",
        "proc/meminfo": meminfo, "proc/uptime": "93784.52 1000.00\n",
    ].merging(more) { $1 }
}

@Test(arguments: shells)
func theLinuxProbePrintsItsLines(shell: String) async throws {
    let lines = try probe(.linux, shell: shell, files: linux(), links: ["proc/20/cwd": "/home/me/recipe box", "proc/30/cwd": "/home/me/shed-cam"])
    #expect(lines == [
        "kind desktop", "ram 4096000 16384000 0", "vram", "disk 412316860416", "up 93784",
        "names 0 20 - cmVjaXBlIGJveA==,0 30 - c2hlZC1jYW0=", "agents 1 0 systemd/20 1 claude/21 20 sh/22 21 codex/30 1 codex",
    ])
    let machine = try await machine(lines, .linux)
    // What `free` calls used.
    #expect(machine.ram?.percent == 75 && machine.vram == nil && machine.kind == .desktop)
    #expect([machine.ramText, machine.diskText, machine.uptimeText] == ["11.7 of 16 GB", "384 GB", "1d 2h 3m"])
    #expect(machine.agents == 2 && machine.agentNames == ["recipe box", "shed-cam"])
}

@Test func theLinuxProbeReadsTheGPUOnlyWhereItsToolIs() async throws {
    func vram(_ output: String) async throws -> Memory? {
        let files = linux(["bin/nvidia-smi": "#!/bin/sh\nprintf '\(output)'"])
        return try await machine(try probe(.linux, files: files), .linux).vram
    }
    #expect(try await vram("6144, 24576\\n") == Memory(used: 6_442_450_944, installed: 25_769_803_776, history: [0.25]))
    #expect(try await vram("1, 8192\\n12288, 24576\\n")?.percent == 50)
    #expect(try await vram("[N/A], [N/A]\\n") == nil)
    #expect(try await vram("NVIDIA-SMI has failed\\n") == nil)
}

@Test(arguments: [("10", "kind laptop"), ("31", "kind laptop"), ("3", "kind desktop"), ("1", "kind desktop"), ("2", "kind desktop")])
func linuxIsALaptopOnlyWhenItsCaseSaysSo(chassis: String, line: String) throws {
    #expect(try probe(.linux, files: linux(["sys/class/dmi/id/chassis_type": chassis + "\n"])).first == line)
}

@Test(arguments: [("-InternalBattery-0 (id=1)", "kind laptop"), ("-Made-Up UPS (id=1)", "kind desktop"), ("Now drawing from AC Power", "kind desktop")])
func aMacIsALaptopWhenItHasABatteryInside(battery: String, line: String) throws {
    #expect(try probe(.macOS, files: ["bin/pmset": "#!/bin/sh\necho '\(battery)'"]).first == line)
}

private let macProcesses = """
        1     0 Ss   /sbin/launchd
       20     1 S+   /Users/me/My Tools/claude
       30     1 S+   codex
       31     1 S+   claude
       32     1 S+   claude
       33     1 S+   claude
       34     1 S+   claude
       35     1 S    /Applications/Claude.app/Contents/MacOS/Claude
    """

@Test(arguments: shells)
func eachAgentOnAMacIsNamedByItsRecordAndElseItsFolder(shell: String) async throws {
    let lsof = "#!/bin/sh\ncase $3 in 30) printf 'p30\\nfcwd\\nn/Users/me/shed-cam\\n';; 34) printf 'p34\\nfcwd\\nn/Users/me/now\\n';; esac"
    let records = [
        // The first "name" belongs to something else. The backslashes are those of the file.
        20: #"{"pid":20,"made":{"name":"Not this"},"list":["name"],"name":"Fix \"ö\" \\ \u00e9 \ud83d\udc69\tnow","cwd":"/Users/me/one"}"#,
        31: #"{"name":" ","cwd":"/Users/me/bird-feeder"}"#,
        32: #"{"name":"Broken"#,
        33: "{\"name\":\"" + String(repeating: "x", count: 70000) + "\"}",
        34: #"{"cwd":"/Users/me/before"}"#,
        35: #"{"name":"The desktop app"}"#,
    ]
    var files = ["bin/ps": ps(macProcesses), "bin/lsof": lsof]
    for (pid, record) in records { files[".claude/sessions/\(pid).json"] = record }
    let lines = try probe(.macOS, shell: shell, files: files)
    let result = try await machine(lines, .macOS)
    #expect(result.agentNames == ["Fix \"ö\" \\ é 👩 now", "shed-cam", "bird-feeder", "claude", "claude", "now"])
    #expect(!lines.joined().contains("Claude.app"))
}

/// By the machine's own clock, which is years behind here. The records and `ps` hold what that machine wrote.
@Test(arguments: shells, [RemoteSystem.macOS, .linux])
func theTimeOnATaskIsReadByTheClockOfItsMachine(shell: String, system: RemoteSystem) async throws {
    let list = """
        #!/bin/sh
        case "$*" in
        *comm=*) printf '%s\\n' '\(owned((["1 0 S init"] + (20...29).map { "\($0) 1 S claude" }).joined(separator: "\n")))';;
        *etime=*21) echo '      07:08';; *etime=*22) echo '02:46:40';; *etime=*23) echo ' 1-22:12:09';; *etime=*24) echo 'made up';; *etime=*2[0-9]) echo '   59:59';;
        esac
        """
    let records = [
        20: #"{"startedAt":1000000000000,"nameSince":1000009000500,"name":"a","list":[1],"nested":{"nameSince":5}}"#,
        25: #"{"name":"b","startedAt" : 1000004960000 }"#, 26: #"{"nameSince":"1000004960000","startedAt":1000004960000}"#,
        27: #"{"nameSince":1000004960000"#, 28: #"{"nameSince":null,"startedAt":-5,"name":"c"}"#, 29: #"{"nameSince":1000099999000}"#,
    ]
    var files = ["bin/ps": list, "bin/date": "#!/bin/sh\necho 1000010000"]
    if system == .linux { files = linux(files, ps: list) } else { files["bin/lsof"] = "#!/bin/sh" }
    for (pid, record) in records { files[".claude/sessions/\(pid).json"] = record }
    let result = try await machine(try probe(system, shell: shell, files: files), system)
    // The name's start, then four without a record: minutes, hours, days and no reading.
    #expect(result.agentList?.map(\.timeText) == ["16m", "7m", "2.7h", "46.2h", nil, "1.4h", "1.4h", "59m", "59m", nil])
    #expect(result.agentNames?.first == "a" && result.agentNames?[5] == "b")
}

/// Its folder comes from `lsof`, which this runs for real.
@Test func theFolderOfARealProcessIsFound() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "bird feeder ö \(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sleep")
    process.arguments = ["60"]
    process.currentDirectoryURL = folder
    try process.run()
    defer { process.terminate() }
    let list = ps("1 0 Ss /sbin/launchd\n\(process.processIdentifier) 1 S claude")
    #expect(try await machine(try probe(.macOS, files: ["bin/ps": list]), .macOS).agentNames == [folder.lastPathComponent])
    let real = ps("1 0 Ss /sbin/launchd\n\(process.processIdentifier) 1 S claude").replacing("*) printf '%s\\n' \"\"", with: "*) /bin/ps \"$@\"")
    #expect(try await machine(try probe(.macOS, files: ["bin/ps": real]), .macOS).agentList?.map(\.timeText) == ["0m"])
}

@Test func hermesIsFoundByItsCommandLineAndTheProbeIsNot() async throws {
    // The stand-in knows the probe's own number from its environment.
    let arguments = "    1 /sbin/init\n   20 claude\n   30 codex run Hermes-Courier\n   50 python3 hermes-courier worker\n $own sh hermes-courier only-the-probe\n 99 ps only-the-probe"
    let list = "#!/bin/sh\ncase \"$*\" in *comm=*) printf '%s\\n' '\(owned(processes))' \"0 $own 1 S sh\" \"0 99 $own R ps\";; *) printf '%s\\n' \"\(arguments)\";; esac"
    let up = try probe(.linux, hermes: "hermes-courier", files: linux(ps: list))
    #expect(try await machine(up, .linux).agentNames == ["claude", "Hermes"])
    // Neither a command line nor a program that is no agent leaves the machine.
    #expect(!up.joined().lowercased().contains("courier") && !up.joined().contains("secret-program"))
    let down = try probe(.linux, hermes: "only-the-probe", files: linux(ps: list))
    #expect(try await machine(down, .linux).agentNames == ["claude", "codex"])
}

/// Otherwise any account there could keep the probe busy with names until the app takes the machine for offline.
@Test func onlyTheLoginsOwnAgentsAreNamedAndOnlyForAWhile() async throws {
    let links = ["proc/20/cwd": "/home/me/shed-cam", "proc/21/cwd": "/home/other/not-this"]
    let list = "#!/bin/sh\nprintf '%s\\n' '\(owned("1 0 S init\n20 1 S claude"))' '\(owned("21 1 S claude", by: getuid() + 1))'"
    let lines = try probe(.linux, files: linux(ps: list), links: links)
    #expect(lines.suffix(2) == ["names 0 20 - c2hlZC1jYW0=", "agents 1 0 init/20 1 claude/21 1 claude"])
    // Each look at this clock is 6 seconds later than the last one.
    let clock = "#!/bin/sh\necho x >> \"$HOME/looks\"\necho $(($(wc -l < \"$HOME/looks\") * 6))"
    let three = ["proc/20/cwd": "/a/one", "proc/21/cwd": "/a/two", "proc/22/cwd": "/a/three"]
    let late = try probe(.linux, files: linux(["bin/date": clock], ps: ps("1 0 S init\n20 1 S claude\n21 1 S claude\n22 1 S claude")), links: three)
    #expect(late.suffix(2) == ["names 0 20 - b25l", "agents 1 0 init/20 1 claude/21 1 claude/22 1 claude"])
}

/// The colon marks only what the probe itself found.
@Test func aProgramCalledLikeTheMarkIsNotHermes() async throws {
    let list = ps("1 0 S init\n20 1 S :hermes\n21 20 S claude")
    #expect(try await machine(try probe(.linux, files: linux(ps: list)), .linux).agentNames == ["claude"])
}

/// Rather than a count that is too low.
@Test func aListThatCannotBeReadLeavesTheCountOutAndKeepsTheMemory() async throws {
    let none = "#!/bin/sh\nexit 1", noArguments = "#!/bin/sh\ncase \"$*\" in *comm=*) printf '%s\\n' '\(owned(processes))';; *) exit 1;; esac"
    for (list, hermes) in [(none, nil), (noArguments, "hermes-courier")] {
        let result = try await machine(try probe(.linux, hermes: hermes, files: linux(ps: list)), .linux)
        #expect(result.agents == nil && result.ram?.percent == 75)
    }
    #expect(try await machine(try probe(.linux, files: linux(ps: noArguments)), .linux).agents == 2)
}

/// Such as a Linux with `hidepid`, where the list starts with the login's own processes.
@Test func withoutTheProcessesOfOthersTheCountStays() async throws {
    let list = "#!/bin/sh\necho \"0 $own 5 S sh\"; echo \"0 99 $own R ps\""
    #expect(try await machine(try probe(.linux, files: linux(ps: list)), .linux).agents == 0)
    #expect(try await machine(try probe(.linux, files: linux(ps: list + "; echo '0 20 5 S claude'")), .linux).agents == 1)
}

/// The config's texts reach the real shell. None of them runs, and each still finds its process.
@Test(arguments: shells)
func theConfigIsOnlyData(shell: String) async throws {
    let mark = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let names: Set = ["it's); touch \(mark.lastPathComponent)", "$(touch x)", "`x`", "%s\\n\"é", "claude"]
    let hermes = "'; touch '\(mark.path)'; $(touch \(mark.path)) %d \\ \""
    let script = unixProbe(for: .linux, agentNames: names, hermes: hermes)
    #expect(!script.contains("touch"))
    let list = "1 0 S init\n20 1 S $(touch x)\n21 1 S `x`\n22 1 S %s\\n\"é\n23 1 S it"
    let arguments = "    1 init\n   23 x \(hermes) y"
    let stand = "#!/bin/sh\ncase \"$*\" in *comm=*) cat \"$HOME/list\";; *) cat \"$HOME/arguments\";; esac"
    let lines = try probe(.linux, shell: shell, agents: names, hermes: hermes, files: linux(["list": owned(list) + "\n", "arguments": arguments + "\n"], ps: stand))
    #expect(try await machine(lines, .linux, agents: names).agents == 4)
    #expect(!FileManager.default.fileExists(atPath: mark.path))
    #expect(!lines.joined().contains("touch \(mark.path)"))
}

/// Another account must not have its own program run by putting it in a folder of the login.
@Test func theProbeUsesOnlyToolsOfTheSystem() {
    for system in [RemoteSystem.macOS, .linux] {
        let path = unixProbe(for: system, agentNames: [], hermes: nil).matches(of: /PATH=(.*)/).map { String($0.1) }
        #expect(path == ["/usr/bin:/bin:/usr/sbin:/sbin:/run/current-system/sw/bin"])
    }
}

@Test func theProcessesAreReadOnceInSixTurns() throws {
    let lines = try probe(.linux, turns: 7, files: linux())
    #expect(lines.count { $0.hasPrefix("ram") } == 7)
    #expect(lines.count { $0.hasPrefix("agents") } == 2)
    #expect(unixProbe(for: .linux, agentNames: [], hermes: nil).contains("sleep 5"))
}

@Test func eachProbeEndsAtOnceOnTheOtherSystem() throws {
    #expect(try probe(.linux) == [])
    #expect(try probe(.macOS, files: linux()) == [])
}

/// `sshd` closes the output when the connection is gone, and ends nothing. A shell that ignores the signal for that has to
/// notice by itself.
@Test(.timeLimit(.minutes(1)), arguments: shells, ["", "trap '' PIPE; "])
func theProbeEndsAfterItsConnection(shell: String, before: String) async throws {
    let process = Process(), input = Pipe(), output = Pipe()
    process.executableURL = URL(filePath: shell)
    process.arguments = ["-c", before + "exec \(shell)"]
    (process.standardInput, process.standardOutput, process.standardError) = (input, output, FileHandle.nullDevice)
    try process.run()
    defer { kill(process.processIdentifier, SIGKILL) }
    input.fileHandleForWriting.write(Data((unixProbe(for: .macOS, agentNames: ["claude"], hermes: nil) + "\n").utf8))
    try input.fileHandleForWriting.close()
    #expect(!output.fileHandleForReading.availableData.isEmpty)
    #expect(process.isRunning)
    try output.fileHandleForReading.close()
    let closed = Date.now
    while process.isRunning, Date.now.timeIntervalSince(closed) < 40 { try await Task.sleep(for: .milliseconds(100)) }
    #expect(!process.isRunning)
}
