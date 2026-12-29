import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The user's own pictures of machines, each a file named after its machine. The widget may not read
/// them, so it gets small copies in the app group folder.
public struct MachinePictures: Sendable {
    static let types: Set = ["png", "jpg", "jpeg", "heic"]
    /// The most bytes a copy may have.
    static let copyLimit = 200_000
    /// The longer side of a copy in pixels. The next smaller one is for a picture that compresses badly.
    private static let sides = [640, 480, 320, 160]

    private let folder: URL
    private let copies: URL
    /// The copy names of files that are no readable picture. A changed file gets another name.
    private var unreadable: Set<String> = []

    /// `folder` holds the user's pictures, and `copies` is a folder for nothing but the copies.
    public init(folder: URL, copies: URL) {
        self.folder = folder
        self.copies = copies
    }

    /// Brings the copies in line with the folder and returns their file names by machine. A machine
    /// without a readable picture is left out. Only a new or changed picture is read.
    mutating func update(for machines: [String]) async -> [String: String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var found: [String: String] = [:]
        for machine in machines {
            let matches = files.filter {
                Self.types.contains($0.pathExtension.lowercased())
                    && Self.key($0.deletingPathExtension().lastPathComponent) == Self.key(machine)
            }
            // Of two pictures, such as a PNG beside an older JPEG, the newer one counts.
            guard let newest = matches.compactMap(Source.init).max(by: { $0.changed < $1.changed }) else { continue }
            if await copy(newest) { found[machine] = newest.copyName }
        }
        // No other file can go, whatever the folder turns out to be.
        for old in (try? FileManager.default.contentsOfDirectory(atPath: copies.path)) ?? []
        where Self.isCopy(old) && !found.values.contains(old) {
            try? FileManager.default.removeItem(at: copies.appending(path: old))
        }
        return found
    }

    /// Whether this type gives such a name to a copy.
    static func isCopy(_ name: String) -> Bool { name.wholeMatch(of: /[0-9a-f]{64}\.heic/) != nil }

    /// Whether there is a copy of this picture now.
    private mutating func copy(_ source: Source) async -> Bool {
        let copy = copies.appending(path: source.copyName)
        if FileManager.default.fileExists(atPath: copy.path) { return true }
        guard !unreadable.contains(source.copyName) else { return false }
        guard let small = await Self.small(source.file) else {
            unreadable.insert(source.copyName)
            return false
        }
        do {
            try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
            try small.write(to: copy, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// The same for a name in the config and in the Finder, which keeps "/" as ":". Upper and lower case
    /// are the same, and so are the two apostrophes: macOS puts the curly one in a computer name.
    private static func key(_ name: String) -> String {
        name.replacing("/", with: ":").replacing("\u{2019}", with: "'").lowercased()
    }

    /// The picture as a HEIC below the limit, which keeps its transparency and none of its metadata.
    /// Nil for anything that is not a picture.
    @concurrent private static func small(_ picture: URL) async -> Data? {
        guard let source = CGImageSourceCreateWithURL(picture as CFURL, nil) else { return nil }
        for side in sides {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: side,
            ]
            let data = NSMutableData()
            guard
                let image = CGImageSourceCreateThumbnailAtIndex(
                    source, CGImageSourceGetPrimaryImageIndex(source), options as CFDictionary),
                let file = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
            guard CGImageDestinationFinalize(file) else { return nil }
            if data.count < copyLimit { return data as Data }
        }
        return nil
    }

    /// A picture file as it is now.
    private struct Source {
        let file: URL
        /// When the file or its name, date or permissions last changed. A new picture under the old name
        /// can bring an old modification date, but not an old one of these.
        let changed: TimeInterval
        /// Names this state of the file, so a widget never shows an older picture under it.
        let copyName: String

        /// Nil for anything but a file or a link to one.
        init?(_ file: URL) {
            var info = stat()
            guard stat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            self.file = file
            changed = TimeInterval(info.st_ctimespec.tv_sec) + TimeInterval(info.st_ctimespec.tv_nsec) / 1e9
            let state = "\(file.path) \(info.st_ino) \(info.st_size) \(info.st_ctimespec.tv_sec) \(info.st_ctimespec.tv_nsec)"
            copyName = SHA256.hash(data: Data(state.utf8)).map { String(format: "%02x", $0) }.joined() + ".heic"
        }
    }
}

extension Machine {
    /// The copy of the user's picture in the folder of the copies. Nil without one, and for any other
    /// name: a snapshot can come from a file, and its name must not lead out of the folder.
    public func pictureFile(in copies: URL) -> URL? {
        picture.flatMap { MachinePictures.isCopy($0) ? copies.appending(path: $0) : nil }
    }
}
