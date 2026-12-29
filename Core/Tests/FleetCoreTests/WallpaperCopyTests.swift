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
@Test(arguments: ["no wallpaper", "a missing file", "a file that is no picture", "a folder"])
func aWallpaperThatCannotBeReadLeavesNoCopy(_ kind: String) throws {
    let desk = try Desk()
    try desk.draw(40)
    var copy = WallpaperCopy(at: desk.copy)
    try copy.follow(desk.picture)
    #expect(desk.copiedGrey != nil)

    var unreadable: URL? = desk.folder.appending(path: "wallpaper.bin")
    switch kind {
    case "no wallpaper": unreadable = nil
    case "a file that is no picture": try Data("not a picture".utf8).write(to: unreadable!)
    case "a folder": try FileManager.default.createDirectory(at: unreadable!, withIntermediateDirectories: true)
    default: break
    }
    try copy.follow(unreadable)
    #expect(!FileManager.default.fileExists(atPath: desk.copy.path))

    try copy.follow(desk.picture)
    #expect(desk.copyIsNear(40))
}

/// Such as after a permission was granted. Until then it costs one failed read a minute.
@Test func anUnreadableWallpaperIsTriedAgainOnceAMinute() throws {
    let desk = try Desk()
    try desk.draw(40)
    func allowReading(_ allowed: Bool) throws {
        try FileManager.default.setAttributes([.posixPermissions: allowed ? 0o644 : 0], ofItemAtPath: desk.picture.path)
    }
    var copy = WallpaperCopy(at: desk.copy)
    try allowReading(false)
    try copy.follow(desk.picture, at: FakeClock.start)
    try allowReading(true)
    try copy.follow(desk.picture, at: FakeClock.start + 55)
    #expect(desk.copiedGrey == nil)
    try copy.follow(desk.picture, at: FakeClock.start + 60)
    #expect(desk.copyIsNear(40))

    // A failed try starts the minute again.
    var other = WallpaperCopy(at: desk.copy)
    try allowReading(false)
    try other.follow(desk.picture, at: FakeClock.start)
    try other.follow(desk.picture, at: FakeClock.start + 60)
    try allowReading(true)
    try other.follow(desk.picture, at: FakeClock.start + 115)
    #expect(desk.copiedGrey == nil)
}

/// Demo mode starts like this, after a run that saved the real wallpaper.
@Test func aCopyFromAnEarlierRunIsRemoved() throws {
    let desk = try Desk()
    try desk.draw(40, at: desk.copy)
    var copy = WallpaperCopy(at: desk.copy)
    try copy.follow(nil)
    #expect(desk.copiedGrey == nil)
}

/// The way of a wallpaper to the card: a sample, the copy, then the widget's own provider. The
/// stand-in Mac changes its wallpaper after 20 seconds, and to one that cannot be read after 80.
@Test func aNewWallpaperReachesTheCardWithinAMinute() async throws {
    let desk = try Desk()
    let another = desk.folder.appending(path: "another.png")
    let unreadable = desk.folder.appending(path: "wallpaper.bin")
    try desk.draw(40)
    try desk.draw(200, at: another)
    try Data("not a picture".utf8).write(to: unreadable)

    let clock = FakeClock(until: 140)
    let copy = desk.copy
    let provider = Provider(load: { .demo() }, loadWallpaper: { try? Data(contentsOf: copy) })
    var follower = WallpaperCopy(at: copy)
    var pictures: [(second: TimeInterval, onCard: Data?)] = []
    await Collector(runner: ScriptedRunner(answers: [:]), clock: clock).run { _ in
        let second = clock.now.timeIntervalSince(FakeClock.start)
        try? follower.follow(second < 20 ? desk.picture : second < 80 ? another : unreadable, at: clock.now)
        pictures.append((second, provider.entries(for: ChooseMachine())[0].wallpaper))
    }

    let first = try #require(pictures.first?.onCard)
    let changed = try #require(pictures.first { $0.second >= 20 && $0.onCard != first })
    #expect(changed.onCard != nil)
    #expect(changed.second - 20 <= 60)
    // Nothing on the card's screen means it draws the gradient.
    let gone = try #require(pictures.first { $0.second >= 80 && $0.onCard == nil })
    #expect(gone.second - 80 <= 60)
}
