import Foundation

/// What the app writes and the widget draws.
struct Sample: Codable {
    var counter: Int
    var written: Date
}

/// Files in the app group container, shared by the app and the widget extension.
enum Store {
    static let directory: URL = {
        let group = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as! String
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)!
    }()
    static let sampleURL = directory.appending(path: "sample.json")

    static func read() -> Sample? {
        guard let data = try? Data(contentsOf: sampleURL) else { return nil }
        return try? JSONDecoder().decode(Sample.self, from: data)
    }

    static func write(_ sample: Sample) throws {
        try JSONEncoder().encode(sample).write(to: sampleURL, options: .atomic)
    }

    /// Appends one tab-separated line, starting with the time in seconds since 1970.
    static func log(_ fields: [String], to name: String) {
        let line = ([String(format: "%.3f", Date.now.timeIntervalSince1970)] + fields)
            .joined(separator: "\t") + "\n"
        let fd = open(directory.appending(path: name).path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard fd >= 0 else { return }
        defer { close(fd) }
        _ = line.withCString { Darwin.write(fd, $0, strlen($0)) }
    }
}
