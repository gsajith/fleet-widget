import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A small copy of the desktop wallpaper, for the widget, which may not read the original.
public struct WallpaperCopy {
    /// The longer side in pixels. The laptop's screen on the card is about 170 pixels wide.
    private static let size = 480

    /// Seconds until a picture that could not be read is tried again. A permission can come later,
    /// and it changes neither the path nor the date.
    private static let retryInterval: TimeInterval = 60

    private let copy: URL
    /// What was last read. The date tells a new picture at the same path.
    private var last: Source?
    /// When reading it failed. Nil when it was copied.
    private var failed: Date?

    private struct Source: Equatable {
        let picture: URL
        let changed: Date
    }

    public init(at copy: URL) {
        self.copy = copy
    }

    /// Brings the copy in line with the wallpaper, or removes it when there is none that can be read.
    /// It reads a picture only after a change, and an unreadable one once a minute, so it can be called
    /// with every sample.
    public mutating func follow(_ wallpaper: URL?, at now: Date = .now) throws {
        let source = wallpaper.flatMap { picture in
            (try? FileManager.default.attributesOfItem(atPath: picture.path)[.modificationDate] as? Date)
                .map { Source(picture: picture, changed: $0) }
        }
        if let source, source == last {
            // The absolute value covers a clock set back.
            guard let failed, abs(now.timeIntervalSince(failed)) >= Self.retryInterval else { return }
        }
        let small = source.flatMap { Self.shrunk($0.picture) }
        if let small {
            try small.write(to: copy, options: .atomic)
        } else if FileManager.default.fileExists(atPath: copy.path) {
            try FileManager.default.removeItem(at: copy)
        }
        last = source
        failed = small == nil ? now : nil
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
