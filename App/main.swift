import AppKit
import FleetCore
import OSLog
import WidgetKit

// The background process: it samples the machines and saves each snapshot for the widget.
// Launch arguments, passed after `open FleetWidget.app --args`:
//   -demo YES              show made-up machines instead of the real ones
//   -screenshots <folder>  draw demo widgets to PNG files, then quit
// The preview copy always shows the made-up machines, however it is started.

let log = Logger(subsystem: "dev.fleetwidget.app", category: "app")
let app = NSApplication.shared

/// Saves the snapshot, then asks the widget to reload. A failed save asks for nothing, and the
/// next sample tries again.
func save(_ snapshot: Snapshot) {
    do {
        try writeThenReload {
            try snapshot.write(to: SnapshotFile.url)
        } reload: {
            WidgetCenter.shared.reloadAllTimelines()
        }
    } catch {
        log.error("Could not save the snapshot: \(error)")
    }
}

// Keeps App Nap from slowing the collector, and still lets the Mac sleep.
let activity = ProcessInfo.processInfo.beginActivity(
    options: .userInitiatedAllowingIdleSystemSleep, reason: "Reading the machines")

if let folder = UserDefaults.standard.string(forKey: "screenshots") {
    do {
        try saveScreenshots(to: URL(filePath: folder))
        exit(0)
    } catch {
        log.error("Could not save the screenshots: \(error)")
        exit(1)
    }
}

do {
    try removeLeftoverWallpaper(in: groupFolder)
} catch {
    log.error("Could not delete the old wallpaper copy: \(error)")
}

if UserDefaults.standard.bool(forKey: "demo") || previewStamp != nil {
    // Demo mode shows nothing of the real Mac.
    // Saved again and again, as real readings are, or the widget would turn grey.
    Task {
        repeat { save(.demo()) } while (try? await SystemClock().sleep(for: Collector.sampleInterval)) != nil
    }
} else {
    var config = Config()
    var problem: Config.Problem?
    do {
        config = try Config(contentsOf: .applicationSupportDirectory.appending(path: "FleetWidget/config.json"))
    } catch {
        problem = error
    }
    let collector = Collector(
        runner: SystemCommandRunner(), clock: SystemClock(), config: config, problem: problem)
    Task {
        await collector.run(after: Snapshot(contentsOf: SnapshotFile.url)) { save($0) }
    }
}
app.run()
