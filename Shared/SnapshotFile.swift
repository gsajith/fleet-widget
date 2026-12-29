import Foundation

/// The snapshot in the app group container, written by the app and read by the widget.
enum SnapshotFile {
    static let url = groupFolder.appending(path: "snapshot.json")
}

/// The small copy of this Mac's wallpaper beside it. Missing when the wallpaper cannot be read.
enum WallpaperFile {
    static let url = groupFolder.appending(path: "wallpaper.jpg")
}

private let groupFolder: URL = {
    // macOS returns a URL even for a group the app may not use, so only a write proves it works.
    let group = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as! String
    return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)!
}()
