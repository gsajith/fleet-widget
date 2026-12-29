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

/// Draws the widget's view at the size of a medium widget, without placing one on the desktop.
@MainActor
func saveScreenshots(to folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let demo = Snapshot.demo()
    var offline = demo
    offline.machines[1].online = false
    var unrecorded = demo
    for index in unrecorded.machines.indices {
        unrecorded.machines[index].ram?.history = nil
        unrecorded.machines[index].vram?.history = nil
    }
    let states: [(name: String, snapshot: Snapshot?)] = [
        ("two-machines", demo),
        ("one-machine", Snapshot(takenAt: demo.takenAt, machines: [demo.machines[0]])),
        ("one-offline", offline),
        ("no-history", unrecorded),
        // The clear and tinted appearances of macOS.
        ("one-color", offline),
        ("no-snapshot", nil),
    ]
    for (name, snapshot) in states {
        for scheme in [ColorScheme.light, .dark] {
            let renderer = ImageRenderer(
                content: FleetView(snapshot: snapshot)
                    .frame(width: 344, height: 164)
                    .background { StandInGlass() }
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
