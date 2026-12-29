import AppKit
import FleetCore
import ServiceManagement

/// What the panel's gear opens: Open at login and Quit.
@MainActor final class GearMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu()
    /// Called before System Settings opens, because the panel would float above it.
    var onLeave = {}
    private let openAtLogin: OpenAtLogin

    init(openAtLogin: OpenAtLogin) {
        self.openAtLogin = openAtLogin
        super.init()
        menu.delegate = self
        let login = menu.addItem(withTitle: "", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        menu.addItem(.separator())
        // The display name tells a preview copy from the real app.
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Fleet Widget"
        menu.addItem(withTitle: "Quit \(name)", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        menuNeedsUpdate(menu)
    }

    /// Reads the system's status each time the menu opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let status = openAtLogin.status
        menu.items[0].title = status == .needsApproval ? "Allow Open at login in System Settings…" : "Open at login"
        menu.items[0].state = status == .on ? .on : .off
    }

    @objc private func toggleLogin() {
        do {
            guard try openAtLogin.toggle() == .needsApproval else { return }
            onLeave()
            SMAppService.openSystemSettingsLoginItems()
        } catch {
            log.error("Could not change Open at login: \(error)")
        }
    }
}
