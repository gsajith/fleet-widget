import AppKit
import FleetCore
import OSLog
import Testing

/// `App/main.swift` has the app's own.
let log = Logger(subsystem: "dev.fleetwidget.tests", category: "panel")

/// Clicks in the app's real panel, which is never shown. The menu it opens is caught, not drawn.
@MainActor @Suite(.serialized) struct PanelMenuTests {
    private let item = FakeLoginItem()
    private let menu: PanelMenu
    private let panel: Panel

    init() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSMenu.catchPopUps
        let defaults = UserDefaults(suiteName: "PanelMenuTests-\(UUID().uuidString)")!
        menu = PanelMenu(openAtLogin: OpenAtLogin(item: item, defaults: defaults))
        panel = Panel(menu: menu)
    }

    /// The menu that a click on the panel opens, with its entries up to date.
    private func click(_ type: NSEvent.EventType = .rightMouseDown, _ keys: NSEvent.ModifierFlags = []) throws -> NSMenu? {
        let event = try #require(
            NSEvent.mouseEvent(
                with: type, location: .zero, modifierFlags: keys, timestamp: 0, windowNumber: panel.window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        NSMenu.caught = nil
        panel.window.sendEvent(event)
        // As macOS does before it draws the menu.
        if let caught = NSMenu.caught { caught.delegate?.menuNeedsUpdate?(caught) }
        return NSMenu.caught
    }

    @Test func aRightClickOffersOpenAtLoginAndQuit() throws {
        let menu = try #require(try click())
        #expect(menu.items.map(\.title) == ["Open at login", "", "Quit Fleet Widget"])
        #expect(menu.items[2].action == #selector(NSApplication.terminate))
    }

    @Test func aControlClickOpensItAndAPlainClickDoesNot() throws {
        #expect(try click(.leftMouseDown, .control) === menu.menu)
        #expect(try click(.leftMouseDown) == nil)
    }

    @Test func theCheckmarkFollowsTheSystem() throws {
        #expect(try click()?.items[0].state == .off)
        menu.menu.performActionForItem(at: 0)
        #expect(item.status == .on)
        #expect(try click()?.items[0].state == .on)
    }

    @Test func theEntryAsksForApprovalWhenMacOSWantsIt() throws {
        item.status = .needsApproval
        let entry = try click()?.items[0]
        #expect(entry?.title == "Allow Open at login in System Settings…")
        #expect(entry?.state == .off)
    }

    /// VoiceOver's list of actions has no checkmark, so the name says it.
    @Test func voiceOverGetsTheSameEntriesAsActions() {
        #expect(menu.actions == ["Open at login", "Quit Fleet Widget"])
        item.status = .on
        #expect(menu.actions == ["Open at login, on", "Quit Fleet Widget"])
        menu.perform(action: "Open at login, on")
        #expect(item.status == .off)
    }
}

extension NSMenu {
    @MainActor fileprivate static var caught: NSMenu?

    /// Swaps macOS's own call for one that keeps the menu.
    fileprivate static let catchPopUps: Void = method_exchangeImplementations(
        class_getClassMethod(NSMenu.self, #selector(popUpContextMenu(_:with:for:)))!,
        class_getClassMethod(NSMenu.self, #selector(catchPopUp(_:with:for:)))!)

    @MainActor @objc private class func catchPopUp(_ menu: NSMenu, with event: NSEvent, for view: NSView) { caught = menu }
}
