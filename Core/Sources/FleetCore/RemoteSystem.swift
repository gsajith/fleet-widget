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
    /// PowerShell gets its full path, because `cmd.exe` looks for a bare name in the folder of the user first. The other command
    /// goes only to a machine that has just answered as a Mac or Linux.
    var command: String {
        self == .windows
            ? #"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -NonInteractive -Command -"# : "exec /bin/sh"
    }

    func probe(agentNames: Set<String>, hermes: String?) -> String {
        self == .windows
            ? RemotePC.probe(agentNames: agentNames, hermes: hermes)
            : unixProbe(for: self, agentNames: agentNames, hermes: hermes)
    }

    /// Asks a machine what it runs, in words that every login shell there takes. It starts no program, because the login's
    /// PATH can name a folder that others write to. A Unix shell puts the home folder in place of `~`, and the folders at
    /// the top of the disk in place of `/*`. PowerShell and `cmd.exe` print both as they are.
    static let question = "echo \(mark) ~ /*"
    private static let mark = "fleet-system"

    /// Nil for an answer that breaks off and for any other system, which then gets no probe. So does Windows
    /// with a Unix shell, where PowerShell could not be started this way.
    init?(answer lines: [String]) {
        let words = lines.flatMap { $0.split(whereSeparator: \.isWhitespace) }
        guard let start = words.firstIndex(where: { $0 == Self.mark }) else { return nil }
        let found = words[(start + 1)...]
        if found.starts(with: ["~", "/*"]) {
            self = .windows
        } else if found.contains("/System") {
            self = .macOS
        } else if found.contains("/proc"), found.contains("/sys") {
            self = .linux
        } else {
            return nil
        }
    }
}
