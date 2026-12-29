import FleetCore
import SwiftUI

/// Draws the widget's view at the size of a medium widget, without placing one on the desktop.
@MainActor
func saveScreenshots(to folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let demo = Snapshot.demo()
    var offline = demo
    offline.machines[1].online = false
    let states: [(name: String, snapshot: Snapshot?)] = [
        ("two-machines", demo),
        ("one-machine", Snapshot(takenAt: demo.takenAt, machines: [demo.machines[0]])),
        ("one-offline", offline),
        ("no-snapshot", nil),
    ]
    for (name, snapshot) in states {
        for scheme in [ColorScheme.light, .dark] {
            let renderer = ImageRenderer(
                content: FleetView(snapshot: snapshot)
                    .padding(16)
                    .frame(width: 344, height: 164)
                    .background(.background, in: .rect(cornerRadius: 24))
                    .environment(\.colorScheme, scheme))
            renderer.scale = 2
            guard let image = renderer.cgImage,
                let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { throw CocoaError(.fileWriteUnknown) }
            try png.write(to: folder.appending(path: "\(name)-\(scheme == .light ? "light" : "dark").png"))
        }
    }
}
