import AppKit
import FleetCore
import OSLog
import WidgetKit

// The background process: it samples the machines and saves each snapshot for the widget.
// Launch arguments, passed after `open FleetWidget.app --args`:
//   -demo YES              show made-up machines instead of this Mac
//   -screenshots <folder>  draw demo widgets to PNG files, then quit

let log = Logger(subsystem: "dev.fleetwidget.app", category: "app")
let app = NSApplication.shared

/// Saves the snapshot, then asks the widget to reload. A failed save asks for nothing, and the
/// next sample tries again.
func save(_ snapshot: Snapshot) {
    do {
        try snapshot.write(to: SnapshotFile.url)
    } catch {
        log.error("Could not save the snapshot: \(error)")
        return
    }
    WidgetCenter.shared.reloadAllTimelines()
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
    // Saved again and again, as real readings are, or the widget would turn grey.
    Task {
        repeat { save(.demo()) } while (try? await SystemClock().sleep(for: Collector.sampleInterval)) != nil
    }
} else {
    Task {
        await Collector(runner: SystemCommandRunner(), clock: SystemClock())
            .run(after: Snapshot(contentsOf: SnapshotFile.url)) { save($0) }
    }
}
app.run()
