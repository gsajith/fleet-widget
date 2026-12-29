import Foundation
import Testing

// The build scripts run here from a copy in a made-up checkout. A stand-in for xcodebuild notes its
// arguments and fails, so nothing is built, installed or registered.

private let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../..").standardized

private func build(_ script: String, _ arguments: String...) throws -> (status: Int32, asked: [String], unregistered: String) {
    let files = FileManager.default
    let top = files.temporaryDirectory.appending(path: "build-\(UUID())")
    defer { try? files.removeItem(at: top) }
    for folder in ["tree/scripts", "tree/.github", "home"] {
        try files.createDirectory(at: top.appending(path: folder), withIntermediateDirectories: true)
    }
    try files.copyItem(at: root.appending(path: script), to: top.appending(path: "tree/\(script)"))
    try Data().write(to: top.appending(path: "tree/Local.xcconfig"))
    let stubs = [
        "xcodebuild": "printf '%s\\n' \"$@\" > '\(top.path)/asked'\nexit 65",
        "lsregister": "echo \"$*\" >> '\(top.path)/unregistered'",
    ]
    for (name, body) in stubs {
        let stub = top.appending(path: name)
        try "#!/bin/bash\n\(body)\n".write(to: stub, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
    }

    let process = Process()
    process.executableURL = URL(filePath: "/bin/bash")
    process.arguments = [script] + arguments
    process.currentDirectoryURL = top.appending(path: "tree")
    process.environment = [
        "HOME": top.appending(path: "home").path, "PATH": "\(top.path):/usr/bin:/bin",
        "LSREGISTER": top.appending(path: "lsregister").path, "LOOK_OUT": top.appending(path: "look").path,
    ]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    let read = { (name: String) in (try? String(contentsOf: top.appending(path: name), encoding: .utf8)) ?? "" }
    return (process.terminationStatus, read("asked").split(separator: "\n").map(String.init), read("unregistered"))
}

/// macOS reads the widget's sizes again only when the build number changes.
@Test(arguments: ["run.sh", "scripts/preview.sh"])
func everyBuildIsNumberedByTheTime(script: String) throws {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "yyMMddHHmm"
    let before = format.string(from: Date())
    let asked = try build(script).asked
    let number = try #require(asked.first { $0.hasPrefix("CURRENT_PROJECT_VERSION=") }?.split(separator: "=").last)
    #expect(number.count == 10)
    #expect((before...format.string(from: Date())).contains(String(number)))
}

@Test func theScreenshotBuildNeverCarriesTheRealIdentifier() throws {
    let result = try build(".github/look-shots")
    #expect(result.asked.contains("APP_ID=dev.fleetwidget.shots"))
    // Also when the build fails.
    #expect(result.status != 0)
    #expect(result.unregistered.hasPrefix("-u "))
}
