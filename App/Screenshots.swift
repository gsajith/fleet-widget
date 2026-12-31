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

/// A made-up machine: a round body on a foot, with clear space around it.
private struct PlaceholderShape: View {
    var body: some View {
        VStack(spacing: 0) {
            Circle().fill(.linearGradient(colors: [.teal, .indigo], startPoint: .top, endPoint: .bottom))
                .overlay { Circle().strokeBorder(.white.opacity(0.7), lineWidth: 8).padding(60) }
                .frame(width: 280, height: 280)
            UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30).fill(.indigo).frame(width: 180, height: 40)
        }
    }
}

/// Draws widgets side by side and the panel, all at their real size, without opening anything. With a
/// snapshot it draws that one, and otherwise every state with made-up machines. `picture` is the image file
/// of the machine with its own picture, a made-up shape without it.
@MainActor
func saveScreenshots(to folder: URL, of given: Snapshot? = nil, picture: URL? = nil) throws {
    // While the exact GPU shader for a shape compiles in the background, SwiftUI draws with a general one that
    // rounds colors differently, so the bytes depended on timing. This makes it wait for the exact one. It is a
    // private setting of RenderBox, the library under SwiftUI, so it has to be set before the first drawing.
    setenv("RB_UBER_SHADER", "0", 1)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    if let given {
        let readings = given.problem.map { [Reading.problem($0)] } ?? given.machines.map { Reading(of: $0.name, in: given) }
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
    offline.agents = 2
    offline.agentList = [Agent(name: "shed-cam", seconds: 2772 * 60), Agent(name: "Label the photos", seconds: 18 * 60)]
    // Fixed times, so that the same build draws the same pictures. The future one always counts as this week.
    offline.lastSeen = Date(timeIntervalSince1970: 4_000_000_000)
    // A remote PC without its own GPU memory, whose agents could not be counted.
    var remoteOffline = machines[2]
    remoteOffline.lastSeen = offline.lastSeen
    var remote = remoteOffline
    remote.online = true
    var longAgo = remoteOffline
    longAgo.lastSeen = Date(timeIntervalSince1970: 1_780_000_000)
    var neverReached = remoteOffline
    neverReached.ram = nil
    neverReached.lastSeen = nil
    var unread = remote
    unread.ram = nil
    var many = laptop, none = laptop
    many.agents = 30
    many.agentList = (0..<30).map { laptop.agentList![$0 % 4] }
    none.agents = 0
    none.agentList = []
    // The app was started while the PC was off.
    var nameless = offline
    nameless.agentList = nil
    var longName = laptop
    longName.name = "Somebody's Extra Long Laptop Name"
    // The user's own picture, as the app keeps it: a file with clear parts.
    let pictures = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: pictures) }
    var pictured = pc
    pictured.picture = String(repeating: "0", count: 64) + ".heic"
    try (picture.map { try Data(contentsOf: $0) } ?? png(PlaceholderShape(), scale: 1)).write(to: pictured.pictureFile(in: pictures)!)
    var picturedOffline = remoteOffline
    picturedOffline.picture = pictured.picture
    // The app started five minutes ago, and on the other machine was off for a while.
    var started = laptop, restarted = pc
    started.ram?.history?.removeFirst(55)
    restarted.ram?.history?.replaceSubrange(20..<32, with: Array(repeating: nil, count: 12))
    // The app stopped, first a moment ago and then for longer. The numbers are from these times.
    let old = Age.old(since: .now - 75), lost = Age.lost(since: Date(timeIntervalSince1970: 1_800_000_000))
    let states: [(name: String, readings: [Reading], age: Age)] = [
        ("two-machines", [.machine(laptop), .machine(pc)], .fresh),
        ("short-and-broken-line", [.machine(started), .machine(restarted)], .fresh),
        ("old", [.machine(laptop), .machine(pc)], old),
        ("lost", [.machine(laptop), .machine(pc)], lost),
        ("one-offline", [.machine(laptop), .machine(offline)], .fresh),
        // The clear and tinted appearances of macOS.
        ("one-color", [.machine(laptop), .machine(offline)], .fresh),
        ("remote-pc", [.machine(remote), .machine(remoteOffline), .machine(longAgo), .machine(neverReached)], .fresh),
        ("own-picture", [.machine(laptop), .machine(pictured), .machine(picturedOffline)], .fresh),
        ("no-ram", [.machine(laptop), .machine(unread)], .fresh),
        ("long-name", [.machine(longName)], .fresh),
        ("config-problem", [.problem("\"ssh\" in machine 2 is missing.")], .fresh),
        ("messages", [.none, .removed(name: pc.name)], .fresh),
    ]
    for (name, readings, age) in states {
        for scheme in [ColorScheme.light, .dark] {
            try save(
                widgets(readings, age).environment(\.widgetRenderingMode, name == "one-color" ? .accented : .fullColor)
                    .environment(\.pictures, pictures),
                as: name, scheme, to: folder)
        }
    }
    for scheme in [ColorScheme.light, .dark] {
        for (name, machines) in [
            ("panel", [laptop, pc]), ("panel-pc", [remote, laptop]), ("panel-pc-offline", [remoteOffline, laptop, offline]),
            ("panel-own-picture", [pictured, laptop]),
            ("panel-many-agents", [many, pc]), ("panel-no-agents", [none, pc]), ("panel-agents-offline", [offline, laptop]), ("panel-names-not-known", [nameless, laptop]),
        ] {
            try save(panel(machines).environment(\.pictures, pictures), as: name, scheme, to: folder)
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
    PanelCards(machines: machines, layout: PanelLayout(machines: machines), scrolls: false) { StandInGlass() }
}

@MainActor private func save(_ view: some View, as name: String, _ scheme: ColorScheme, to folder: URL) throws {
    try png(view.environment(\.colorScheme, scheme), scale: 2)
        .write(to: folder.appending(path: "\(name)-\(scheme == .light ? "light" : "dark").png"))
}

@MainActor private func png(_ view: some View, scale: CGFloat) throws -> Data {
    let renderer = ImageRenderer(content: view)
    renderer.scale = scale
    guard let image = renderer.cgImage,
        let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw CocoaError(.fileWriteUnknown) }
    return png
}
