import AppKit
import FleetCore
import ServiceManagement

/// What a right-click on the panel opens: Open at login and Quit.
@MainActor final class PanelMenu: NSObject, NSMenuDelegate {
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

    /// The entries by name, for VoiceOver's list of actions. That list has no checkmark, so the name says it.
    var actions: [String] {
        menuNeedsUpdate(menu)
        return menu.items.filter { !$0.isSeparatorItem }.map(Self.action)
    }

    func perform(action: String) {
        guard let index = menu.items.firstIndex(where: { Self.action($0) == action }) else { return }
        menu.performActionForItem(at: index)
    }

    private static func action(_ item: NSMenuItem) -> String { item.state == .on ? "\(item.title), on" : item.title }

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
