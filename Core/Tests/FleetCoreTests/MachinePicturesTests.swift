import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import FleetCore

/// A pictures folder and a folder for the copies, both empty at first.
private final class Album {
    let root = FileManager.default.temporaryDirectory.appending(path: "\(UUID())")
    var folder: URL { root.appending(path: "Pictures") }
    var copies: URL { root.appending(path: "copies") }

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: root) }

    /// Saves a square of one grey whose left half is clear, or of noise, which compresses worst.
    func draw(_ grey: UInt8?, as name: String, _ type: UTType = .png, side: Int = 64) throws {
        var pixels = [UInt8](repeating: grey ?? 0, count: side * side * 4)
        if grey == nil { arc4random_buf(&pixels, pixels.count) }
        for index in stride(from: 3, to: pixels.count, by: 4) { pixels[index] = 255 }
        if grey != nil {
            for index in 0..<side * side where index % side < side / 2 {
                pixels.replaceSubrange(index * 4..<index * 4 + 4, with: [0, 0, 0, 0])
            }
        }
        let image = CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let file = try #require(
            CGImageDestinationCreateWithURL(folder.appending(path: name) as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, image, nil)
        #expect(CGImageDestinationFinalize(file))
    }

    /// The first machine's picture in every snapshot. `change` runs after the snapshot at each second.
    func pictures(
        until end: TimeInterval = 0, name: String = "Studio Laptop", _ change: (TimeInterval) throws -> Void = { _ in }
    ) async throws -> [String?] {
        var answers = healthy
        answers["scutil"] = name
        let clock = FakeClock(until: end)
        var found: [String?] = []
        await Collector(
            runner: ScriptedRunner(answers: answers), clock: clock, pictures: MachinePictures(folder: folder, copies: copies)
        ).run { snapshot in
            found.append(snapshot.machines[0].picture)
            do { try change(clock.now.timeIntervalSince(FakeClock.start)) } catch { Issue.record(error) }
        }
        return found
    }

    var copyNames: [String] { (try? FileManager.default.contentsOfDirectory(atPath: copies.path)) ?? [] }

    func image(_ name: String) -> CGImage? {
        CGImageSourceCreateWithURL(copies.appending(path: name) as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// Red and alpha in the middle of the left and of the right half.
    func halves(_ name: String) throws -> [[UInt8]] {
        let image = try #require(image(name)), side = image.width
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let context = try #require(
            CGContext(
                data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return [side / 4, side * 3 / 4].map { column in
            let pixel = (side / 2 * side + column) * 4
            return [pixels[pixel], pixels[pixel + 3]]
        }
    }
}

@Test(arguments: [("Studio Laptop.png", UTType.png), ("Studio Laptop.jpg", .jpeg), ("studio laptop.JPEG", .jpeg), ("Studio Laptop.heic", .heic)])
func aPictureNamedAfterAMachineIsInTheSnapshotWithinTenSeconds(file: String, type: UTType) async throws {
    let album = try Album()
    let found = try await album.pictures(until: 10) { if $0 == 0 { try album.draw(120, as: file, type) } }
    #expect(found[0] == nil)
    let name = try #require(found[2])
    #expect(album.image(name) != nil)
    // The widget may only read the app group folder.
    #expect(!name.contains("/"))
}

@Test func aRemovedPictureLeavesNothingBehind() async throws {
    let album = try Album()
    try album.draw(120, as: "Studio Laptop.png")
    let found = try await album.pictures(until: 5) { _ in
        try? FileManager.default.removeItem(at: album.folder.appending(path: "Studio Laptop.png"))
    }
    #expect(found[0] != nil)
    #expect(found[1] == nil)
    #expect(album.copyNames.isEmpty)
}

@Test func onlyCopiesAreCleanedUp() async throws {
    let album = try Album()
    try FileManager.default.createDirectory(at: album.copies.appending(path: "a folder"), withIntermediateDirectories: true)
    try Data("not ours".utf8).write(to: album.copies.appending(path: "holiday.heic"))
    _ = try await album.pictures()
    #expect(Set(album.copyNames) == ["a folder", "holiday.heic"])
}

@Test func aReplacedPictureGetsANewCopy() async throws {
    let album = try Album()
    try album.draw(40, as: "Studio Laptop.png")
    let found = try await album.pictures(until: 5) { if $0 == 0 { try album.draw(200, as: "Studio Laptop.png") } }
    #expect(found[0] != found[1])
    let copy = try #require(found[1])
    #expect(album.copyNames == [copy])
    #expect(try abs(Int(album.halves(copy)[1][0]) - 200) < 6)
}

@Test func anUnchangedPictureIsCopiedOnce() async throws {
    let album = try Album()
    try album.draw(120, as: "Studio Laptop.png")
    let copy = try #require(try await album.pictures()[0])
    try Data("untouched".utf8).write(to: album.copies.appending(path: copy))
    // Also after a restart of the app.
    #expect(try await album.pictures(until: 5) == [copy, copy])
    #expect(try Data(contentsOf: album.copies.appending(path: copy)) == Data("untouched".utf8))
}

@Test func aPictureOf20MBBecomesACopyUnder200KB() async throws {
    let album = try Album()
    try album.draw(nil, as: "Studio Laptop.png", side: 2700)
    #expect(try Data(contentsOf: album.folder.appending(path: "Studio Laptop.png")).count > 20_000_000)
    let copy = try #require(try await album.pictures()[0])
    #expect(try Data(contentsOf: album.copies.appending(path: copy)).count < 200_000)
}

@Test func clearPartsStayClear() async throws {
    let album = try Album()
    try album.draw(120, as: "Studio Laptop.png")
    let copy = try #require(try await album.pictures()[0])
    let halves = try album.halves(copy)
    #expect(halves[0][1] == 0)
    #expect(halves[1][1] == 255)
}

@Test(arguments: ["text", "a folder", "another type", "another name"])
func aFileThatIsNoPictureOfTheMachineIsPassedOver(kind: String) async throws {
    let album = try Album()
    let file = album.folder.appending(path: "Studio Laptop.png")
    switch kind {
    case "text": try Data("not a picture".utf8).write(to: file)
    case "a folder": try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
    case "another type": try album.draw(120, as: "Studio Laptop.gif", .gif)
    default: try album.draw(120, as: "Attic PC.png")
    }
    // A readable one in its place is picked up.
    let found = try await album.pictures(until: 5) { if $0 == 0, kind == "text" { try album.draw(120, as: "Studio Laptop.png") } }
    #expect(found[0] == nil)
    #expect((found[1] != nil) == (kind == "text"))
}

@Test(arguments: [("Somebody\u{2019}s Laptop", "Somebody's Laptop.png"), ("Desk/Attic", "Desk:Attic.png")])
func aNameThatTheKeyboardOrTheFinderWritesDifferentlyStillMatches(machine: String, file: String) async throws {
    let album = try Album()
    try album.draw(120, as: file)
    #expect(try await album.pictures(name: machine)[0] != nil)
}

@Test func aSnapshotCannotNameAPictureOutsideTheCopies() {
    let copies = URL(filePath: "/copies"), copy = String(repeating: "0a", count: 32) + ".heic"
    var machine = Snapshot.demo().machines[0]
    machine.picture = copy
    #expect(machine.pictureFile(in: copies)?.path == "/copies/\(copy)")
    for name in ["../\(copy)", "../../Desktop/private.png", "/private.png", "private.png", ""] {
        machine.picture = name
        #expect(machine.pictureFile(in: copies) == nil)
    }
}
