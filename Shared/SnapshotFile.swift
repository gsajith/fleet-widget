import Foundation

/// The snapshot in the app group container, written by the app and read by the widget.
enum SnapshotFile {
    static let url: URL = {
        // macOS returns a URL even for a group the app may not use, so only a write proves it works.
        let group = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as! String
        return FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: group)!
            .appending(path: "snapshot.json")
    }()
}
