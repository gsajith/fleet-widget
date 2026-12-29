import Foundation

/// Set in the copy that `./run.sh preview` installs, and different on every run. Nil in the real app.
let previewStamp: String? = (Bundle.main.object(forInfoDictionaryKey: "PreviewStamp") as? String)
    .flatMap { $0.isEmpty ? nil : $0 }

/// The preview copy's suffix, shown on its squares to tell two copies apart. Nil without one.
let previewSuffix: String? = (Bundle.main.object(forInfoDictionaryKey: "PreviewSuffix") as? String)
    .flatMap { $0.isEmpty ? nil : $0 }

/// The snapshot in the app group container, written by the app and read by the widget.
enum SnapshotFile {
    static let url = groupFolder.appending(path: "snapshot.json")
}

/// The small copies of the user's own pictures, written by the app and read by the widget.
let picturesFolder = groupFolder.appending(path: "pictures")

let groupFolder: URL = {
    // macOS returns a URL even for a group the app may not use, so only a write proves it works.
    let group = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as! String
    return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)!
}()
