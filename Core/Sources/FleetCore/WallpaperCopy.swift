import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A small copy of the desktop wallpaper, for the widget, which may not read the original.
public struct WallpaperCopy {
    /// The longer side in pixels. The laptop's screen on the card is about 170 pixels wide.
    private static let size = 480

    private let copy: URL
    /// What the copy was made from. The date tells a new picture at the same path.
    private var last: Source?

    private struct Source: Equatable {
        let picture: URL
        let changed: Date
    }

    public init(at copy: URL) {
        self.copy = copy
    }

    /// Brings the copy in line with the wallpaper, or removes it when there is none that can be read.
    /// A picture that was copied is read again only after a change, so this can run with every sample.
    public mutating func follow(_ wallpaper: URL?) throws {
        let source = wallpaper.flatMap { picture in
            (try? FileManager.default.attributesOfItem(atPath: picture.path)[.modificationDate] as? Date)
                .map { Source(picture: picture, changed: $0) }
        }
        if let source, source == last { return }
        if let source, let small = Self.shrunk(source.picture) {
            try small.write(to: copy, options: .atomic)
            last = source
            return
        }
        // Forgotten, so the next call tries again: a permission can come later.
        last = nil
        if FileManager.default.fileExists(atPath: copy.path) { try FileManager.default.removeItem(at: copy) }
    }

    /// The picture as a small JPEG. Nil for anything that is not a picture.
    private static func shrunk(_ picture: URL) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
        ]
        let data = NSMutableData()
        guard let source = CGImageSourceCreateWithURL(picture as CFURL, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, CGImageSourceGetPrimaryImageIndex(source), options as CFDictionary),
            let file = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }
}
