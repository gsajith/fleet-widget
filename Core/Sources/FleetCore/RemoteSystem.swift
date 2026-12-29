import Foundation

/// What a remote machine runs, which decides the probe it gets.
enum RemoteSystem: String, CaseIterable, Sendable {
    case windows, macOS = "macos", linux

    var title: String {
        switch self {
        case .windows: "Windows"
        case .macOS: "macOS"
        case .linux: "Linux"
        }
    }

    /// The remote command that takes the probe on its input. `exec` leaves no login shell waiting, whichever it is.
    var command: String {
        self == .windows ? "powershell -NoProfile -NonInteractive -Command -" : "exec /bin/sh"
    }

    func probe(agentNames: Set<String>, hermes: String?) -> String {
        self == .windows
            ? RemotePC.probe(agentNames: agentNames, hermes: hermes)
            : unixProbe(for: self, agentNames: agentNames, hermes: hermes)
    }

    /// Asks a machine what it runs, in words that every login shell there takes. It starts no program, because the login's
    /// PATH can name a folder that others write to. A Unix shell puts the folders at the top of the disk in place of `/*`.
    /// PowerShell and `cmd.exe` print it as it is.
    static let question = "echo \(mark) /*"
    private static let mark = "fleet-system"

    /// Nil without an answer, so that a connection that breaks off is not taken for a PC. The Unix shells of Windows have
    /// "/proc" too, and no "/sys".
    init?(answer lines: [String]) {
        let words = lines.flatMap { $0.split(whereSeparator: \.isWhitespace) }
        guard let start = words.firstIndex(where: { $0 == Self.mark }) else { return nil }
        let folders = words[(start + 1)...]
        guard folders.first?.hasPrefix("/") == true else { return nil }
        self = folders.contains("/System") ? .macOS : folders.contains("/proc") && folders.contains("/sys") ? .linux : .windows
    }
}
