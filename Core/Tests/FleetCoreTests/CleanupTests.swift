import Foundation
import Testing

// `scripts/cleanup.sh` runs here from a copy in a made-up worktree, with a made-up home folder and a
// stand-in for lsregister, so it sees nothing of this Mac.

private let script = URL(filePath: #filePath).deletingLastPathComponent()
    .appending(path: "../../../scripts/cleanup.sh").standardized.path

private struct Mac {
    let top: String, tree: String, home: String
    private let files = FileManager.default

    init() throws {
        let made = FileManager.default.temporaryDirectory.appending(path: "cleanup-\(UUID())")
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        // The script sees the folder behind the /var link.
        guard let real = realpath(made.path, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(real) }
        top = String(cString: real)
        tree = top + "/tree"
        home = top + "/home"
        try files.createDirectory(atPath: tree + "/scripts", withIntermediateDirectories: true)
        try files.copyItem(atPath: script, toPath: tree + "/scripts/cleanup.sh")
        // It dumps the registrations that are left and forgets one on -u.
        try write(
            top + "/lsregister",
            """
            #!/bin/bash
            cd "$(dirname "$0")"
            touch registered
            if [ "$1" = -u ]; then
              grep -vF -- "$2|" registered > left; mv left registered
            else
              while IFS='|' read -r path id; do
                printf -- '-----\\npath:        %s (0x1a2b)\\nidentifier:  %s\\n' "$path" "$id"
              done < registered
            fi

            """)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: top + "/lsregister")
    }

    func write(_ path: String, _ text: String) throws {
        try files.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: path, atomically: true, encoding: .utf8)
    }

    func app(_ path: String, id: String, group: String, stamp: String = "") throws {
        let plist = ["CFBundleIdentifier": id, "AppGroup": group, "PreviewStamp": stamp]
        try write(
            path + "/Contents/Info.plist",
            String(
                decoding: PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0),
                as: UTF8.self))
    }

    func register(_ path: String, id: String) throws {
        let file = top + "/registered"
        let before = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
        try write(file, before + "\(path)|\(id)\n")
    }

    func container(_ group: String) throws -> String {
        let path = home + "/Library/Group Containers/" + group
        try write(path + "/snapshot.json", "{}")
        return path
    }

    func has(_ path: String) -> Bool { files.fileExists(atPath: path) }

    func cleanUp(_ arguments: String...) throws -> (status: Int32, said: String) {
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: "/bin/bash")
        process.arguments = [tree + "/scripts/cleanup.sh"] + arguments
        process.environment = ["HOME": home, "PATH": "/usr/bin:/bin", "LSREGISTER": top + "/lsregister"]
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let said = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, said)
    }
}

private let realGroup = "FAKETEAM00.dev.fleetwidget.shared"

@Test func listsWhatTheWorktreeLeftAndRemovesIt() throws {
    let mac = try Mac()
    defer { try? FileManager.default.removeItem(atPath: mac.top) }
    let built = mac.tree + "/build/live/Build/Products/Release/FleetWidget.app"
    try mac.app(built, id: "dev.fleetwidget.live9", group: realGroup + ".live9")
    try mac.register(built, id: "dev.fleetwidget.live9")
    let live = try mac.container(realGroup + ".live9")
    let widget = mac.home + "/Library/Containers/dev.fleetwidget.live9.widget"
    try mac.write(widget + "/Data/file", "")
    let installed = mac.home + "/Applications/Fleet Widget Preview 9.app"
    try mac.app(installed, id: "dev.fleetwidget.preview9", group: realGroup + ".preview9", stamp: "111")
    try mac.write(mac.tree + "/build/preview9.stamps", "111\n")
    let preview = try mac.container(realGroup + ".preview9")

    let running = Process()
    let binary = mac.tree + "/build/live/sleeper"
    try FileManager.default.createSymbolicLink(atPath: binary, withDestinationPath: "/bin/sleep")
    running.executableURL = URL(filePath: "/bin/bash")
    running.arguments = ["-c", "exec \"$0\" 60", binary]
    try running.run()
    defer { running.terminate() }
    Thread.sleep(forTimeInterval: 0.5)

    let listed = try mac.cleanUp()
    #expect(listed.status == 1)
    for left in [built, installed, live, preview, widget, binary] { #expect(listed.said.contains(left)) }
    #expect(mac.has(live) && mac.has(installed))

    let removed = try mac.cleanUp("--remove")
    #expect(removed.status == 0, "\(removed.said)")
    // macOS would register a built app again while it is on disk.
    for gone in [installed, live, preview, widget, built] { #expect(!mac.has(gone)) }
    running.waitUntilExit()
    #expect(running.terminationReason == .uncaughtSignal)

    let again = try mac.cleanUp()
    #expect(again.status == 0)
    #expect(again.said == "Nothing of this worktree is left.\n")
}

@Test func theRealAppAndItsContainerAreRefused() throws {
    let mac = try Mac()
    defer { try? FileManager.default.removeItem(atPath: mac.top) }
    // A plain ./run.sh build, and a copy that was given its own identifier but not its own group.
    let plain = mac.tree + "/build/dd/Build/Products/Release/FleetWidget.app"
    try mac.app(plain, id: "dev.fleetwidget.app", group: realGroup)
    try mac.register(plain, id: "dev.fleetwidget.app")
    try mac.app(mac.tree + "/build/half/FleetWidget.app", id: "dev.fleetwidget.half", group: realGroup)
    let installed = mac.home + "/Applications/FleetWidget.app"
    try mac.app(installed, id: "dev.fleetwidget.app", group: realGroup)
    try mac.register(installed, id: "dev.fleetwidget.app")
    let container = try mac.container(realGroup)
    let widget = mac.home + "/Library/Containers/dev.fleetwidget.app.widget"
    try mac.write(widget + "/Data/file", "")
    let preferences = mac.home + "/Library/Preferences/dev.fleetwidget.app.plist"
    try mac.write(preferences, "")

    let removed = try mac.cleanUp("--remove")
    #expect(removed.status == 0, "\(removed.said)")
    #expect(removed.said.contains("Refused: dev.fleetwidget.app is the real app"))
    // The output gets pasted in public, so the signing team is masked.
    #expect(removed.said.contains("Refused: <team>.dev.fleetwidget.shared is the real app"))
    #expect(!removed.said.contains("FAKETEAM00"))
    for kept in [installed, container + "/snapshot.json", widget, preferences] { #expect(mac.has(kept)) }
    #expect(try String(contentsOfFile: mac.top + "/registered", encoding: .utf8).contains(installed))
}

@Test func dataAnotherWorktreesCopyUsesIsLeft() throws {
    let mac = try Mac()
    defer { try? FileManager.default.removeItem(atPath: mac.top) }
    try mac.app(mac.tree + "/build/preview/FleetWidget.app", id: "dev.fleetwidget.preview", group: realGroup + ".preview")
    let theirs = mac.home + "/Applications/Fleet Widget Preview.app"
    try mac.app(theirs, id: "dev.fleetwidget.preview", group: realGroup + ".preview", stamp: "222")
    let container = try mac.container(realGroup + ".preview")

    let removed = try mac.cleanUp("--remove")
    #expect(removed.status == 0, "\(removed.said)")
    #expect(mac.has(theirs) && mac.has(container))
}

@Test func valuesThatWouldReachOtherFoldersAreIgnored() throws {
    let mac = try Mac()
    defer { try? FileManager.default.removeItem(atPath: mac.top) }
    let documents = mac.home + "/Documents/file"
    try mac.write(documents, "")
    let escape = realGroup + ".x/../../../Documents"
    _ = try mac.container(realGroup + ".x")
    try mac.app(mac.tree + "/build/a/A.app", id: "dev.fleetwidget.a", group: escape)
    try mac.app(mac.tree + "/build/b/B.app", id: "dev.fleetwidget.b", group: "x\ndata\t\(mac.home)/Documents\ny.dev.fleetwidget.shared")
    try mac.app(mac.tree + "/build/c/C.app", id: "dev.fleetwidget.x/../../../Documents", group: realGroup + ".c")
    // The same folder as the real app's, on a file system that ignores case.
    try mac.app(mac.tree + "/build/d/D.app", id: "dev.fleetwidget.App", group: realGroup)
    let widget = mac.home + "/Library/Containers/dev.fleetwidget.app.widget/Data/file"
    try mac.write(widget, "")

    let removed = try mac.cleanUp("--remove")
    #expect(removed.status == 0, "\(removed.said)")
    #expect(mac.has(documents) && mac.has(widget))
    #expect(removed.said.contains("Refused: dev.fleetwidget.app is the real app"))
}

@Test func anotherCopyIsNotClaimed() throws {
    let mac = try Mac()
    defer { try? FileManager.default.removeItem(atPath: mac.top) }
    // It has a group of its own choosing, which a live copy here was given too.
    let theirs = mac.home + "/Applications/Theirs.app"
    try mac.app(theirs, id: "dev.fleetwidget.other", group: realGroup + ".live", stamp: "222")
    let shared = try mac.container(realGroup + ".live")
    try mac.app(mac.tree + "/build/live/L.app", id: "dev.fleetwidget.mine", group: realGroup + ".live")
    // A stamp that names the other copy, and a folder name that reads as its path.
    try mac.app(
        mac.tree + "/build/s/S.app", id: "dev.fleetwidget.s", group: realGroup + ".s",
        stamp: "1 dev.fleetwidget.other:222")
    try mac.app(mac.tree + "/build/x\n" + theirs, id: "dev.fleetwidget.x", group: realGroup + ".x")

    let removed = try mac.cleanUp("--remove")
    #expect(removed.status == 0, "\(removed.said)")
    #expect(mac.has(theirs) && mac.has(shared))
}

@Test func aCopyOfAnyShapeKeepsItsData() throws {
    let mac = try Mac()
    defer { try? FileManager.default.removeItem(atPath: mac.top) }
    let shared = try mac.container(realGroup + ".live")
    try mac.app(mac.tree + "/build/live/L.app", id: "dev.fleetwidget.mine", group: realGroup + ".live")
    // In a subfolder, and with an identifier that no build here could have.
    let filed = mac.home + "/Applications/Kept/Filed.app"
    try mac.app(filed, id: "dev.fleetwidget.odd_name", group: realGroup + ".live")
    try mac.register(filed, id: "dev.fleetwidget.odd_name")
    let widget = mac.home + "/Library/Containers/dev.fleetwidget.x.widget/Data/file"
    try mac.write(widget, "")
    try mac.app(mac.tree + "/build/x/X.app", id: "dev.fleetwidget.x", group: realGroup + ".x")
    try mac.app(mac.home + "/Applications/X.app", id: "dev.fleetwidget.x.widget", group: realGroup + ".other")

    let removed = try mac.cleanUp("--remove")
    #expect(removed.status == 0, "\(removed.said)")
    #expect(mac.has(shared) && mac.has(widget))
}

@Test func staleListsOnlyBuildsThatAreGone() throws {
    let mac = try Mac()
    defer { try? FileManager.default.removeItem(atPath: mac.top) }
    let gone = mac.top + "/removed-worktree/build/FleetWidget.app"
    try mac.register(gone, id: "dev.fleetwidget.live9")
    let there = mac.top + "/other/FleetWidget.app"
    try mac.app(there, id: "dev.fleetwidget.live8", group: realGroup + ".live8")
    try mac.register(there, id: "dev.fleetwidget.live8")
    let real = mac.home + "/Applications/FleetWidget.app"
    try mac.register(real, id: "dev.fleetwidget.app")
    let container = try mac.container(realGroup + ".live9")

    let listed = try mac.cleanUp("--stale")
    #expect(listed.status == 1)
    #expect(listed.said == "stale: \(gone)\n")

    let removed = try mac.cleanUp("--stale", "--remove")
    #expect(removed.status == 0, "\(removed.said)")
    let registered = try String(contentsOfFile: mac.top + "/registered", encoding: .utf8)
    #expect(!registered.contains(gone) && registered.contains(there) && registered.contains(real))
    #expect(mac.has(container))
}

@Test func theRealAppIsRefusedByItsPathToo() throws {
    let mac = try Mac()
    defer { try? FileManager.default.removeItem(atPath: mac.top) }
    // A preview that someone put where the real app goes, and built in this worktree.
    let installed = mac.home + "/Applications/FleetWidget.app"
    try mac.app(installed, id: "dev.fleetwidget.preview9", group: realGroup + ".preview9", stamp: "111")
    try mac.write(mac.tree + "/build/preview9.stamps", "111\n")
    let config = mac.home + "/Library/Application Support/FleetWidget/config.json"
    try mac.write(config, "{}")

    let removed = try mac.cleanUp("--remove")
    #expect(removed.status == 0, "\(removed.said)")
    #expect(mac.has(installed) && mac.has(config))
}

@Test func aRemovedCopyGivesUpItsLoginItem() throws {
    let mac = try Mac()
    defer { try? FileManager.default.removeItem(atPath: mac.top) }
    let installed = mac.home + "/Applications/Fleet Widget Preview 9.app"
    try mac.app(installed, id: "dev.fleetwidget.preview9", group: realGroup + ".preview9", stamp: "111")
    try mac.write(mac.tree + "/build/preview9.stamps", "111\n")
    let binary = installed + "/Contents/MacOS/FleetWidgetPreview9"
    let asked = mac.top + "/asked"
    try mac.write(binary, "#!/bin/bash\necho \"$@\" > '\(asked)'\n")
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary)

    let removed = try mac.cleanUp("--remove")
    #expect(removed.status == 0, "\(removed.said)")
    #expect((try? String(contentsOfFile: asked, encoding: .utf8)) == "-removeLoginItem YES\n")
}

@Test func dataIsFoundAfterTheCopyAndItsBuildAreGone() throws {
    let mac = try Mac()
    defer { try? FileManager.default.removeItem(atPath: mac.top) }
    try mac.write(mac.tree + "/build/preview9.stamps", "111\n")
    let container = try mac.container(realGroup + ".preview9")

    let removed = try mac.cleanUp("--remove")
    #expect(removed.status == 0, "\(removed.said)")
    #expect(!mac.has(container))
}

@Test(arguments: [true, false])
func dataWrittenDuringTheCleanUpIsReported(hadData: Bool) throws {
    let mac = try Mac()
    defer { try? FileManager.default.removeItem(atPath: mac.top) }
    let built = mac.tree + "/build/live/FleetWidget.app"
    try mac.app(built, id: "dev.fleetwidget.live9", group: realGroup + ".live9")
    try mac.register(built, id: "dev.fleetwidget.live9")
    let live = mac.home + "/Library/Group Containers/" + realGroup + ".live9"
    if hadData { _ = try mac.container(realGroup + ".live9") }
    // The copy writes as it is unregistered.
    let stub = mac.top + "/lsregister"
    let text = try String(contentsOfFile: stub, encoding: .utf8).replacingOccurrences(
        of: "if [ \"$1\" = -u ]; then\n",
        with: "if [ \"$1\" = -u ]; then\n  mkdir -p '\(live)'; echo '{}' > '\(live)/snapshot.json'\n")
    try text.write(toFile: stub, atomically: false, encoding: .utf8)

    let removed = try mac.cleanUp("--remove")
    #expect(removed.status == 1, "\(removed.said)")
    #expect(removed.said.contains("data: "))
    // Its built app is gone by now, and a later run still knows the copy.
    let again = try mac.cleanUp()
    #expect(again.said.contains("data: "), "\(again.said)")
}

@Test(arguments: [true, false])
func dataThatWillNotGoIsStillKnownTheNextTime(onDisk: Bool) throws {
    let mac = try Mac()
    let locked = mac.home + "/Library/Group Containers/" + realGroup + ".live9/locked"
    defer {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked)
        try? FileManager.default.removeItem(atPath: mac.top)
    }
    // Only the built app, or only its registration, names this copy.
    let built = mac.tree + "/build/live/FleetWidget.app"
    if onDisk { try mac.app(built, id: "dev.fleetwidget.live9", group: realGroup + ".live9") }
    try mac.register(built, id: "dev.fleetwidget.live9")
    try mac.write(locked + "/file", "")
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked)

    for _ in 1...2 {
        let removed = try mac.cleanUp("--remove")
        #expect(removed.status == 1, "\(removed.said)")
        #expect(removed.said.contains("data: "))
        #expect(mac.has(built) == onDisk)
    }
}
