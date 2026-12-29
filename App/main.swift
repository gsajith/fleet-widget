import AppKit
import FleetCore
import OSLog
import WidgetKit

// The background process: it samples the machines and saves each snapshot for the widget.
// Launch arguments, passed after `open FleetWidget.app --args`:
//   -demo YES              show made-up machines instead of the real ones
//   -panel YES             open the panel at the pointer
//   -firstRun YES          turn on Open at login in a preview copy too, as the real app's first run does
//   -removeLoginItem YES   turn off Open at login, then quit
//   -screenshots <folder>  draw demo widgets to PNG files, then quit
// The preview copy always shows the made-up machines, however it is started.

let log = Logger(subsystem: "dev.fleetwidget.app", category: "app")
let app = NSApplication.shared

/// Whether the first run turns on Open at login. After that the gear decides.
let opensAtLoginByDefault = true
let openAtLogin = OpenAtLogin(item: SystemLoginItem(), defaults: .standard)
let fleetPanel = Panel(gear: GearMenu(openAtLogin: openAtLogin))

/// Opens the panel for a click on a widget. The click starts the app when it was not running.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        if let link = urls.lazy.compactMap(PanelLink.init(url:)).first { fleetPanel.open(machine: link.machine) }
    }
}
let appDelegate = AppDelegate()
app.delegate = appDelegate

/// Shows the snapshot in the panel and saves it, then asks the widget to reload. A failed save asks
/// for nothing, and the next sample tries again.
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
}

if UserDefaults.standard.bool(forKey: "removeLoginItem") {
    do {
        if openAtLogin.status != .off { try SystemLoginItem().unregister() }
        exit(0)
    } catch {
        log.error("Could not remove the login item: \(error)")
        exit(1)
    }
}

// A preview copy is a trial, so it adds itself only when asked.
if opensAtLoginByDefault && (previewStamp == nil || UserDefaults.standard.bool(forKey: "firstRun")) {
    do {
        try openAtLogin.turnOnAtFirstRun()
    } catch {
        log.error("Could not turn on Open at login: \(error)")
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
if UserDefaults.standard.bool(forKey: "panel") { fleetPanel.open(machine: nil) }
app.run()
