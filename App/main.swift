import AppKit
import FleetCore
import OSLog
import WidgetKit

// The background process: it samples the machines and saves each snapshot for the widget.
// Launch arguments, passed after `open FleetWidget.app --args`:
//   -demo YES              show made-up machines instead of this Mac
//   -panel YES             open the panel at the pointer
//   -screenshots <folder>  draw demo widgets to PNG files, then quit
// The preview copy always shows the made-up machines, however it is started.

let log = Logger(subsystem: "dev.fleetwidget.app", category: "app")
let app = NSApplication.shared

let fleetPanel = Panel()

/// Opens the panel for a click on a widget. The click starts the app when it was not running.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        if let link = urls.lazy.compactMap(PanelLink.init(url:)).first { fleetPanel.open(machine: link.machine) }
    }
}
let appDelegate = AppDelegate()
app.delegate = appDelegate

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

/// Shows the snapshot in the panel and saves it, then asks the widget to reload. A failed save asks for nothing, and the
/// next sample tries again.
@MainActor func save(_ snapshot: Snapshot) {
    fleetPanel.snapshot = snapshot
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
    save(.demo())
} else {
    Task {
        await Collector(runner: SystemCommandRunner(), clock: SystemClock())
            .run {
                save(wallpaper: currentWallpaper())
                save($0)
            }
    }
}
if UserDefaults.standard.bool(forKey: "panel") { fleetPanel.open(machine: nil) }
app.run()
