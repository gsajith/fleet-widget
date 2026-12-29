import Foundation

/// Set in the copy that `./run.sh preview` installs, and different on every run. Nil in the real app.
let previewStamp: String? = (Bundle.main.object(forInfoDictionaryKey: "PreviewStamp") as? String)
    .flatMap { $0.isEmpty ? nil : $0 }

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
