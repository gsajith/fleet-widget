import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import FleetCore

/// A folder with one picture in it, a made-up wallpaper, and the place for the copy.
private final class Desk {
    let folder = FileManager.default.temporaryDirectory.appending(path: "\(UUID())")
    var picture: URL { folder.appending(path: "picture.png") }
    var copy: URL { folder.appending(path: "copy.jpg") }

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Saves a picture of one grey, or of noise, which compresses worst.
    func draw(_ grey: UInt8?, width: Int = 640, height: Int = 400, at url: URL? = nil, changed: Date = .now) throws {
        let url = url ?? picture
        var pixels = [UInt8](repeating: grey ?? 0, count: width * height * 4)
        if grey == nil { arc4random_buf(&pixels, pixels.count) }
        let image = CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(file, image, nil)
        #expect(CGImageDestinationFinalize(file))
        try FileManager.default.setAttributes([.modificationDate: changed], ofItemAtPath: url.path)
    }

    var copiedImage: CGImage? {
        CGImageSourceCreateWithURL(copy as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// The grey in the middle of the copy, or nil without a copy.
    var copiedGrey: Int? {
        guard let image = copiedImage else { return nil }
        var pixel: UInt8 = 0
        CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1, space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!,
            bitmapInfo: CGImageAlphaInfo.none.rawValue)!.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Int(pixel)
    }

    func copyIsNear(_ grey: Int) -> Bool { copiedGrey.map { abs($0 - grey) < 6 } ?? false }
}

@Test func theCopyIsSmallWhateverThePicture() throws {
    let desk = try Desk()
    try desk.draw(nil, width: 2400, height: 2400)
    var copy = WallpaperCopy(at: desk.copy)
    try copy.follow(desk.picture)
    #expect(try Data(contentsOf: desk.copy).count < 200_000)

    try desk.draw(90, width: 1600, height: 1000, changed: .now + 5)
    try copy.follow(desk.picture)
    #expect(desk.copiedImage?.width == 480)
    #expect(desk.copiedImage?.height == 300)
}

@Test func theCopyFollowsTheWallpaper() throws {
    let desk = try Desk()
    try desk.draw(40)
    var copy = WallpaperCopy(at: desk.copy)
    try copy.follow(desk.picture)
    #expect(desk.copyIsNear(40))

    let another = desk.folder.appending(path: "another.png")
    try desk.draw(200, at: another)
    try copy.follow(another)
    #expect(desk.copyIsNear(200))

    // A new picture saved over the old one, at the same path.
    try desk.draw(120, at: another, changed: .now + 5)
    try copy.follow(another)
    #expect(desk.copyIsNear(120))
}

@Test func anUnchangedWallpaperIsNotCopiedAgain() throws {
    let desk = try Desk()
    try desk.draw(40)
    var copy = WallpaperCopy(at: desk.copy)
    try copy.follow(desk.picture)
    try Data("untouched".utf8).write(to: desk.copy)
    try copy.follow(desk.picture)
    #expect(try Data(contentsOf: desk.copy) == Data("untouched".utf8))
}

/// Without a copy the card draws its gradient.
@Test(arguments: ["no wallpaper", "a missing file", "a video", "a folder"])
func aWallpaperThatCannotBeReadLeavesNoCopy(_ kind: String) throws {
    let desk = try Desk()
    try desk.draw(40)
    var copy = WallpaperCopy(at: desk.copy)
    try copy.follow(desk.picture)
    #expect(desk.copiedGrey != nil)

    var unreadable: URL? = desk.folder.appending(path: "wallpaper.mov")
    switch kind {
    case "no wallpaper": unreadable = nil
    case "a video": try Data("not a picture".utf8).write(to: unreadable!)
    case "a folder": try FileManager.default.createDirectory(at: unreadable!, withIntermediateDirectories: true)
    default: break
    }
    try copy.follow(unreadable)
    #expect(!FileManager.default.fileExists(atPath: desk.copy.path))

    try copy.follow(desk.picture)
    #expect(desk.copyIsNear(40))
}

/// Demo mode starts like this, after a run that saved the real wallpaper.
@Test func aCopyFromAnEarlierRunIsRemoved() throws {
    let desk = try Desk()
    try desk.draw(40, at: desk.copy)
    var copy = WallpaperCopy(at: desk.copy)
    try copy.follow(nil)
    #expect(desk.copiedGrey == nil)
}
