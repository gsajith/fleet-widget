import Foundation
import Testing

// `scripts/placed.swift --drew` decides here from simulated reads, so no widget has to be placed.

private let script = URL(filePath: #filePath).deletingLastPathComponent()
    .appending(path: "../../../scripts/placed.swift").standardized.path

private func check(placed: String, shown: String) throws -> (status: Int32, said: String) {
    let file = FileManager.default.temporaryDirectory.appending(path: "reads-\(UUID()).json")
    try Data(#"{"placed": \#(placed), "shown": \#(shown)}"#.utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let process = Process(), output = Pipe()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = ["swift", script, "--drew", "dev.example", "123", file.path]
    process.standardOutput = output
    process.standardError = output
    try process.run()
    let said = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    return (process.terminationStatus, said)
}

@Test func aPlacedWidgetThatShowsTheBuildDrew() throws {
    let result = try check(
        placed: #"{"desktop": 1}"#, shown: #"[{"place": "desktop", "texts": ["Studio Laptop, preview 123"]}]"#)
    #expect(result.status == 0)
    #expect(result.said.contains("Drawn"))
}

@Test func anOlderOrBlankWidgetDidNotDraw() throws {
    let older = try check(
        placed: #"{"desktop": 2}"#,
        shown: #"[{"place": "desktop", "texts": ["preview 123"]}, {"place": "desktop", "texts": ["preview 99"]}]"#)
    #expect(older.status == 1)
    #expect(older.said.contains("Not drawn: A placed widget does not show this build."))

    let blank = try check(
        placed: #"{"notification-center": 1}"#, shown: #"[{"place": "notification-center", "texts": []}]"#)
    #expect(blank.status == 1)
    #expect(blank.said.contains("Not drawn: The placed widget has nothing to read."))
}
