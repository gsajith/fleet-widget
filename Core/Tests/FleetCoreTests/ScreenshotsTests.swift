import AppKit
import Testing

@MainActor struct ScreenshotsTests {
    /// The names of the pictures drawn with this own picture that have a pure red pixel.
    private func namesWithRed(picture: URL?) throws -> Set<String> {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try saveScreenshots(to: folder, picture: picture)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        #expect(files.count > 20)
        return Set(try files.filter { try hasRed($0) }.map(\.lastPathComponent))
    }

    private func hasRed(_ file: URL) throws -> Bool {
        let image = try #require(NSBitmapImageRep(data: Data(contentsOf: file))?.cgImage)
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = CGContext(
            data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: image.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        try #require(context).draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return stride(from: 0, to: pixels.count, by: 4).contains {
            pixels[$0] > 220 && pixels[$0 + 1] < 60 && pixels[$0 + 2] < 60
        }
    }

    @Test func aGivenPictureShowsOnlyOnTheMachineWithItsOwnPicture() throws {
        let red = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: red) }
        let image = NSImage(size: NSSize(width: 100, height: 100), flipped: false) { box in
            NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1).setFill()
            box.fill()
            return true
        }
        try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]))
            .write(to: red)

        #expect(try namesWithRed(picture: nil).isEmpty)
        #expect(
            try namesWithRed(picture: red) == [
                "own-picture-light.png", "own-picture-dark.png", "panel-own-picture-light.png", "panel-own-picture-dark.png",
            ])
    }
}
