import FleetCore
import Foundation
import Testing

@Test func theLeftoverWallpaperCopyIsDeletedAndNothingElse() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    for name in ["wallpaper.jpg", "snapshot.json"] {
        try Data("made up".utf8).write(to: folder.appending(path: name))
    }

    try removeLeftoverWallpaper(in: folder)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["snapshot.json"])

    // Every later start finds no copy.
    try removeLeftoverWallpaper(in: folder)
}
