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

    /// Asks a machine what it runs, in words that every login shell there takes. A Unix shell prints three lines, with the
    /// system between the marks. PowerShell knows no `uname` and prints the marks alone. `cmd.exe` prints the whole text after
    /// the first `echo` as one line.
    static let question = "echo fleet-system; uname; echo fleet-end"

    /// Nil until the answer is complete, so that a connection that breaks off is not taken for a PC.
    init?(answer lines: [String]) {
        let lines = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if lines.contains("fleet-system; uname; echo fleet-end") {
            self = .windows
            return
        }
        guard let start = lines.firstIndex(of: "fleet-system"), let end = lines[start...].firstIndex(of: "fleet-end") else { return nil }
        let names = lines[start..<end]
        self = names.contains("Darwin") ? .macOS : names.contains("Linux") ? .linux : .windows
    }
}
