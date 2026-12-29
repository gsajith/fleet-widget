import AppKit
import FleetCore
import OSLog
import WidgetKit

// The background process: it samples the machines and saves each snapshot for the widget.
// Launch arguments, passed after `open FleetWidget.app --args`:
//   -demo YES              show made-up machines instead of this Mac
//   -screenshots <folder>  draw demo widgets to PNG files, then quit
// The preview copy always shows the made-up machines, however it is started.

let log = Logger(subsystem: "dev.fleetwidget.app", category: "app")
let app = NSApplication.shared

var wallpaperCopy = WallpaperCopy(at: WallpaperFile.url)

/// The wallpaper of the Mac's own display, or of the main one while the lid is closed.
@MainActor func currentWallpaper() -> URL? {
    let screen = NSScreen.screens.first { screen in
        let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        return id.map { CGDisplayIsBuiltin($0) != 0 } ?? false
    }
    return (screen ?? NSScreen.main).flatMap(NSWorkspace.shared.desktopImageURL)
}

/// Saves the picture for the drawn laptop's screen. When that fails the card still gets its numbers.
@MainActor func save(wallpaper: URL?) {
    do {
        try wallpaperCopy.follow(wallpaper)
    } catch {
        log.error("Could not save the wallpaper: \(error)")
    }
}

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
} else if UserDefaults.standard.bool(forKey: "demo") || previewStamp != nil {
    // Demo mode shows nothing of the real Mac.
    save(wallpaper: nil)
    // Saved again and again, as real readings are, or the widget would turn grey.
    Task {
        repeat { save(.demo()) } while (try? await SystemClock().sleep(for: Collector.sampleInterval)) != nil
    }
} else {
    Task {
        await Collector(runner: SystemCommandRunner(), clock: SystemClock())
            .run(after: Snapshot(contentsOf: SnapshotFile.url)) {
                save(wallpaper: currentWallpaper())
                save($0)
            }
    }
}
app.run()
