import Foundation

/// A computer that Tailscale on this Mac knows, such as "attic-pc". The picker lists it.
public struct Detected: Codable, Equatable, Sendable {
    /// Its name in the tailnet, which is also what `ssh` gets.
    public let name: String
    /// As a person reads it, such as "Windows".
    public let system: String

    /// Nil for a name `ssh` could take for anything but a host. The names come from the other machines.
    init?(name: String, system: String) {
        guard name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]*/) != nil else { return nil }
        self.name = name
        self.system = system
    }

    /// Whether the config already names it, by its alias, or uses its name for another machine.
    func isNamed(by remote: Config.Remote) -> Bool {
        let host = remote.ssh.split(separator: "@").last?.lowercased() ?? ""
        let name = name.lowercased()
        return host == name || host.hasPrefix(name + ".") || remote.name.lowercased() == name
    }
}

/// The machines of this Mac's tailnet, from the `tailscale` command. It only reads what is on this Mac.
enum Tailnet {
    /// An app gets no `PATH` from the shell. The last one is the Mac app itself, for those without its command.
    static let commands = [
        "/usr/local/bin/tailscale", "/opt/homebrew/bin/tailscale", "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
    ]
    private static let systems = ["windows": "Windows", "macOS": "macOS", "linux": "Linux"]

    /// Nil without Tailscale, and while it is signed out or off.
    static func computers(runner: any CommandRunner) async -> [Detected]? {
        for command in commands {
            do {
                return computers(in: try await runner.run(command, ["status", "--json"]))
            } catch is SystemCommandRunner.Failed {
                // It is there and gave no answer. Asking again could take longer than a sample may.
                return nil
            } catch {}
        }
        return nil
    }

    /// Leaves out phones, tablets and other devices without a known system, and everything outside this
    /// tailnet: machines that other people share, and the exit nodes of a VPN service. This Mac is not a peer.
    static func computers(in status: String) -> [Detected]? {
        guard let status = try? JSONDecoder().decode(Status.self, from: Data(status.utf8)), status.BackendState == "Running",
            let tailnet = status.MagicDNSSuffix, !tailnet.isEmpty
        else { return nil }
        return (status.Peer ?? [:]).values
            .compactMap { peer in
                guard let system = systems[peer.OS ?? ""], let name = peer.DNSName, let dot = name.firstIndex(of: "."),
                    name[dot...] == ".\(tailnet)."
                else { return nil }
                return Detected(name: String(name[..<dot]), system: system)
            }
            .sorted { $0.name < $1.name }
    }

    /// The fields as Tailscale names them.
    private struct Status: Decodable {
        struct Peer: Decodable {
            var DNSName: String?
            var OS: String?
        }
        var BackendState: String
        var MagicDNSSuffix: String?
        var Peer: [String: Peer]?
    }
}
