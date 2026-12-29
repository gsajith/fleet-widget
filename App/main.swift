import AppKit
import FleetCore
import OSLog
import WidgetKit

// The background process: it samples the machines and saves each snapshot for the widget.
// Launch arguments, passed after `open FleetWidget.app --args`:
//   -demo YES              show made-up machines instead of this Mac
//   -screenshots <folder>  draw the demo widget to PNG files, then quit

let log = Logger(subsystem: "dev.fleetwidget.app", category: "app")
let app = NSApplication.shared

func save(_ snapshot: Snapshot, reloadWidget: Bool) throws {
    do {
        try snapshot.write(to: SnapshotFile.url)
    } catch {
        log.error("Could not save the snapshot: \(error)")
        throw error
    }
    if reloadWidget { WidgetCenter.shared.reloadAllTimelines() }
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
} else if UserDefaults.standard.bool(forKey: "demo") {
    try? save(.demo(), reloadWidget: true)
} else {
    Task {
        await Collector(runner: SystemCommandRunner(), clock: SystemClock())
            .run { try save($0, reloadWidget: $1) }
    }
}
app.run()
