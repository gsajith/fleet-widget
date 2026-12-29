import FleetCore
import SwiftUI
import WidgetKit

/// The system's glass only exists on the desktop, so the screenshots get a made-up wallpaper behind a
/// flat tint.
private struct StandInGlass: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LinearGradient(colors: [.indigo, .purple, .orange], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(scheme == .dark ? .black.opacity(0.66) : .white.opacity(0.7))
            .clipShape(.rect(cornerRadius: 28, style: .continuous))
    }
}

/// Draws widgets side by side and the panel, all at their real size, without opening anything. With a
/// snapshot it draws that one, and otherwise every state with made-up machines.
@MainActor
func saveScreenshots(to folder: URL, of given: Snapshot? = nil) throws {
    // While the exact GPU shader for a shape compiles in the background, SwiftUI draws with a general one that
    // rounds colors differently, so the bytes depended on timing. This makes it wait for the exact one. It is a
    // private setting of RenderBox, the library under SwiftUI, so it has to be set before the first drawing.
    setenv("RB_UBER_SHADER", "0", 1)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    if let given {
        let readings = given.problem.map { [Reading.problem($0)] } ?? given.machines.map(Reading.machine)
        for scheme in [ColorScheme.light, .dark] {
            try save(widgets(readings, .fresh), as: "snapshot", scheme, to: folder)
            if given.problem == nil {
                try save(panel(given.machines), as: "panel", scheme, to: folder)
            }
        }
        return
    }
    let machines = Snapshot.demo().machines
    let laptop = machines[0], pc = machines[1]
    var offline = pc
    offline.online = false
    // Fixed times, so that the same build draws the same pictures. The future one always counts as this week.
    offline.lastSeen = Date(timeIntervalSince1970: 4_000_000_000)
    // A remote PC without its own GPU memory, whose agents could not be counted.
    var remoteOffline = machines[2]
    remoteOffline.lastSeen = offline.lastSeen
    var remote = remoteOffline
    remote.online = true
    var hermesStopped = pc
    hermesStopped.name = "Shed PC"
    hermesStopped.hermes = false
    var longAgo = remoteOffline
    longAgo.lastSeen = Date(timeIntervalSince1970: 1_780_000_000)
    var neverReached = remoteOffline
    neverReached.ram = nil
    neverReached.lastSeen = nil
    var unread = remote
    unread.ram = nil
    var longName = laptop
    longName.name = "Somebody's Extra Long Laptop Name"
    // The app started five minutes ago, and on the other machine was off for a while.
    var started = laptop, restarted = pc
    started.ram?.history?.removeFirst(55)
    restarted.ram?.history?.replaceSubrange(20..<32, with: Array(repeating: nil, count: 12))
    // The app stopped, first a moment ago and then for longer. The numbers are from these times.
    let old = Age.old(since: .now - 75), lost = Age.lost(since: Date(timeIntervalSince1970: 1_800_000_000))
    let states: [(name: String, readings: [Reading], age: Age)] = [
        ("two-machines", [.machine(laptop), .machine(pc)], .fresh),
        ("hermes", [.machine(pc), .machine(hermesStopped)], .fresh),
        ("short-and-broken-line", [.machine(started), .machine(restarted)], .fresh),
        ("old", [.machine(laptop), .machine(pc)], old),
        ("lost", [.machine(laptop), .machine(pc)], lost),
        ("one-offline", [.machine(laptop), .machine(offline)], .fresh),
        // The clear and tinted appearances of macOS.
        ("one-color", [.machine(laptop), .machine(offline), .machine(pc), .machine(hermesStopped)], .fresh),
        ("remote-pc", [.machine(remote), .machine(remoteOffline), .machine(longAgo), .machine(neverReached)], .fresh),
        ("no-ram", [.machine(laptop), .machine(unread)], .fresh),
        ("long-name", [.machine(longName)], .fresh),
        ("config-problem", [.problem("\"ssh\" in machine 2 is missing.")], .fresh),
        ("messages", [.none, .removed(name: pc.name)], .fresh),
    ]
    for (name, readings, age) in states {
        for scheme in [ColorScheme.light, .dark] {
            try save(
                widgets(readings, age).environment(\.widgetRenderingMode, name == "one-color" ? .accented : .fullColor),
                as: name, scheme, to: folder)
        }
    }
    for scheme in [ColorScheme.light, .dark] {
        for (name, machines) in [
            ("panel", [laptop, pc]), ("panel-hermes", [pc, hermesStopped]), ("panel-pc", [remote, laptop]), ("panel-pc-offline", [remoteOffline, laptop, offline]),
        ] {
            try save(panel(machines), as: name, scheme, to: folder)
        }
    }
}

@MainActor private func widgets(_ readings: [Reading], _ age: Age) -> some View {
    HStack(spacing: 16) {
        ForEach(readings.indices, id: \.self) { index in
            FleetView(reading: readings[index], age: age)
                .frame(width: 164, height: 164)
                .background { StandInGlass() }
        }
    }
}

@MainActor private func panel(_ machines: [Machine]) -> some View {
    PanelCards(machines: machines, layout: PanelLayout(machines: machines.count)) { StandInGlass() }
}

@MainActor private func save(_ view: some View, as name: String, _ scheme: ColorScheme, to folder: URL) throws {
    let renderer = ImageRenderer(content: view.environment(\.colorScheme, scheme))
    renderer.scale = 2
    guard let image = renderer.cgImage,
        let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw CocoaError(.fileWriteUnknown) }
    try png.write(to: folder.appending(path: "\(name)-\(scheme == .light ? "light" : "dark").png"))
}
