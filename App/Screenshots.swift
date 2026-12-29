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

/// Draws widgets side by side at their real size, without placing one on the desktop.
@MainActor
func saveScreenshots(to folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let machines = Snapshot.demo().machines
    let laptop = machines[0], pc = machines[1]
    var offline = pc
    offline.online = false
    offline.lastSeen = .now - 3 * 60 * 60
    // What a remote PC shows so far: no agents and no VRAM.
    let remoteOffline = machines[2]
    var remote = remoteOffline
    remote.online = true
    var yesterday = remoteOffline
    yesterday.lastSeen = .now - 30 * 60 * 60
    var neverReached = remoteOffline
    neverReached.ram = nil
    neverReached.lastSeen = nil
    var longName = laptop
    longName.name = "Somebody's Extra Long Laptop Name"
    // What a machine shows outside demo mode.
    var unrecorded = laptop
    unrecorded.ram?.history = nil
    let states: [(name: String, readings: [Reading])] = [
        ("two-machines", [.machine(laptop), .machine(pc)]),
        ("one-offline", [.machine(laptop), .machine(offline)]),
        ("no-history", [.machine(unrecorded)]),
        // The clear and tinted appearances of macOS.
        ("one-color", [.machine(laptop), .machine(offline)]),
        ("remote-pc", [.machine(remote), .machine(remoteOffline), .machine(yesterday), .machine(neverReached)]),
        ("long-name", [.machine(longName)]),
        ("config-problem", [.problem("\"ssh\" in machine 2 is missing.")]),
        ("messages", [.none, .removed(name: pc.name)]),
    ]
    for (name, readings) in states {
        for scheme in [ColorScheme.light, .dark] {
            let renderer = ImageRenderer(
                content: HStack(spacing: 16) {
                    ForEach(readings.indices, id: \.self) { index in
                        FleetView(reading: readings[index])
                            .frame(width: 164, height: 164)
                            .background { StandInGlass() }
                    }
                }
                .environment(\.widgetRenderingMode, name == "one-color" ? .accented : .fullColor)
                .environment(\.colorScheme, scheme))
            renderer.scale = 2
            guard let image = renderer.cgImage,
                let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { throw CocoaError(.fileWriteUnknown) }
            try png.write(to: folder.appending(path: "\(name)-\(scheme == .light ? "light" : "dark").png"))
        }
    }
}
