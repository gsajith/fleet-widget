import Foundation
import Testing

// `scripts/open-app.sh` runs here with stand-ins for open, pgrep and sleep, so it starts nothing.

private let script = URL(filePath: #filePath).deletingLastPathComponent()
    .appending(path: "../../../scripts/open-app.sh").standardized.path

/// Runs the script against an app that runs from the nth `open` on. Earlier ones fail like error -600.
/// With `quietFailure` they report success and start nothing.
private func openApp(runsFrom: Int, quietFailure: Bool = false) throws -> (status: Int32, opens: [String], said: String) {
    let files = FileManager.default
    let top = files.temporaryDirectory.appending(path: "open-app-\(UUID())")
    try files.createDirectory(at: top, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: top) }
    let count = "$(wc -l < '\(top.path)/opens' 2> /dev/null || echo 0)"
    let stubs = [
        "open": "echo \"$*\" >> '\(top.path)/opens'\n"
            + "[ \(count) -ge \(runsFrom) ] || exit \(quietFailure ? 0 : 1)",
        "pgrep": "[ \(count) -ge \(runsFrom) ]",
        "sleep": ":",
    ]
    for (name, body) in stubs {
        let stub = top.appending(path: name)
        try "#!/bin/bash\n\(body)\n".write(to: stub, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
    }

    let process = Process(), output = Pipe()
    process.executableURL = URL(filePath: "/bin/bash")
    process.arguments = [script, "/made-up/Widget.app", "--args", "-demo", "YES"]
    process.environment = ["PATH": "\(top.path):/usr/bin:/bin"]
    process.standardOutput = output
    process.standardError = output
    try process.run()
    let said = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    let opens = (try? String(contentsOf: top.appending(path: "opens"), encoding: .utf8)) ?? ""
    return (process.terminationStatus, opens.split(separator: "\n").map(String.init), said)
}

@Test func opensTheAppOnceWhenItRuns() throws {
    let result = try openApp(runsFrom: 1)
    #expect(result.status == 0)
    #expect(result.opens == ["-g /made-up/Widget.app --args -demo YES"])
}

@Test(arguments: [false, true])
func opensTheAppAgainUntilItRuns(quietFailure: Bool) throws {
    let result = try openApp(runsFrom: 3, quietFailure: quietFailure)
    #expect(result.status == 0)
    #expect(result.opens.count == 3)
}

@Test func failsWhenTheAppNeverRuns() throws {
    let result = try openApp(runsFrom: 100)
    #expect(result.status == 1)
    #expect(result.opens.count == 5)
    #expect(result.said.contains("is not running"))
}
