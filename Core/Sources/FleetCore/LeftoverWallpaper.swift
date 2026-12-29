import Foundation

/// Deletes the picture of the desktop that an earlier version kept in the app group folder.
public func removeLeftoverWallpaper(in groupFolder: URL) throws {
    do {
        try FileManager.default.removeItem(at: groupFolder.appending(path: "wallpaper.jpg"))
    } catch CocoaError.fileNoSuchFile {
        // Nothing was left behind.
    }
}
