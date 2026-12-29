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

/// Draws widgets side by side and the panel, all at their real size, without opening anything.
@MainActor
func saveScreenshots(to folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let machines = Snapshot.demo().machines
    let laptop = machines[0], pc = machines[1]
    var offline = pc
    offline.online = false
    // What a machine shows outside demo mode.
    var unrecorded = laptop
    unrecorded.ram?.history = nil
    let states: [(name: String, readings: [Reading])] = [
        ("two-machines", [.machine(laptop), .machine(pc)]),
        ("one-offline", [.machine(laptop), .machine(offline)]),
        ("no-history", [.machine(unrecorded)]),
        // The clear and tinted appearances of macOS.
        ("one-color", [.machine(laptop), .machine(offline)]),
        ("messages", [.none, .removed(name: pc.name)]),
    ]
    for (name, readings) in states {
        for scheme in [ColorScheme.light, .dark] {
            try save(
                HStack(spacing: 16) {
                    ForEach(readings.indices, id: \.self) { index in
                        FleetView(reading: readings[index])
                            .frame(width: 164, height: 164)
                            .background { StandInGlass() }
                    }
                }
                .environment(\.widgetRenderingMode, name == "one-color" ? .accented : .fullColor),
                as: name, scheme, to: folder)
        }
    }
    for scheme in [ColorScheme.light, .dark] {
        try save(PanelCards(machines: machines, columns: machines.count) { StandInGlass() }, as: "panel", scheme, to: folder)
    }
}

@MainActor private func save(_ view: some View, as name: String, _ scheme: ColorScheme, to folder: URL) throws {
    let renderer = ImageRenderer(content: view.environment(\.colorScheme, scheme))
    renderer.scale = 2
    guard let image = renderer.cgImage,
        let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw CocoaError(.fileWriteUnknown) }
    try png.write(to: folder.appending(path: "\(name)-\(scheme == .light ? "light" : "dark").png"))
}
