import AppKit
import FleetCore
import OSLog
import Synchronization
import WidgetKit

// The background process: it samples the machines and saves each snapshot for the widget.
// Launch arguments, passed after `open FleetWidget.app --args`:
//   -demo YES              show made-up machines instead of the real ones
//   -panel YES             open the panel at the pointer
//   -firstRun YES          turn on Open at login in a preview copy too, as the real app's first run does
//   -removeLoginItem YES   turn off Open at login, then quit
//   -screenshots <folder>  draw demo widgets to PNG files, then quit
//   -picture <file>        in screenshots without a snapshot: the own picture of a made-up machine
//   -snapshot <file>       in demo, preview and screenshots: show this saved snapshot
//   -once YES              in demo and preview: save one time, then quit
// The preview copy always shows the made-up machines, however it is started.

let log = Logger(subsystem: "dev.fleetwidget.app", category: "app")
let app = NSApplication.shared

/// Whether the first run turns on Open at login. After that the panel's menu decides.
let opensAtLoginByDefault = true
let openAtLogin = OpenAtLogin(item: SystemLoginItem(), defaults: .standard)
let fleetPanel = Panel(menu: PanelMenu(openAtLogin: openAtLogin))

/// Opens the panel for a click on a widget. The click starts the app when it was not running.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        if let link = urls.lazy.compactMap(PanelLink.init(url:)).first { fleetPanel.open(machine: link.machine) }
    }
}
/// The machines that placed widgets have picked. Nil until macOS has answered once.
let picks = Mutex<Set<String>?>(nil)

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

/// The saved snapshot to show in place of real or demo machines.
var givenSnapshot: Snapshot?
if let path = UserDefaults.standard.string(forKey: "snapshot") {
    givenSnapshot = Snapshot(contentsOf: URL(filePath: path))
    if givenSnapshot == nil {
        log.error("Could not read the snapshot file")
        exit(1)
    }
}

if let folder = UserDefaults.standard.string(forKey: "screenshots") {
    do {
        let picture = UserDefaults.standard.string(forKey: "picture").map { URL(filePath: $0) }
        try saveScreenshots(to: URL(filePath: folder), of: givenSnapshot, picture: picture)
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
    let once = UserDefaults.standard.bool(forKey: "once")
    Task {
        await saveAsNew(givenSnapshot ?? .demo(), once: once, clock: SystemClock(), save: save)
        guard once else { return }
        // Time for the reload request to reach the system.
        try? await Task.sleep(for: .seconds(2))
        exit(0)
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
        runner: SystemCommandRunner(), clock: SystemClock(), config: config, problem: problem,
        pictures: MachinePictures(
            folder: .applicationSupportDirectory.appending(path: "FleetWidget/Pictures"), copies: picturesFolder),
        picks: { picks.withLock { $0 ?? [] } })
    Task {
        while true {
            // Without an answer nothing counts as picked.
            let widgets = (try? await WidgetCenter.shared.currentConfigurations()) ?? []
            let names = widgets.compactMap { $0.widgetConfigurationIntent(of: ChooseMachine.self)?.machine?.id }
            picks.withLock { $0 = Set(names) }
            try? await Task.sleep(for: .seconds(Collector.sampleInterval))
        }
    }
    Task {
        // A picked machine then keeps its saved figures from the first sample on. macOS may not answer at all.
        for _ in 0..<20 where picks.withLock({ $0 == nil }) { try? await Task.sleep(for: .milliseconds(100)) }
        await collector.run(after: Snapshot(contentsOf: SnapshotFile.url)) { save($0) }
    }
}
if UserDefaults.standard.bool(forKey: "panel") { fleetPanel.open(machine: nil) }
app.run()
