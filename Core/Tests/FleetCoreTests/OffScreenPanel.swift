import AppKit
import FleetCore
import OSLog

/// `App/main.swift` has the app's own.
let log = Logger(subsystem: "dev.fleetwidget.tests", category: "panel")

/// The app's real panel in a window beside every screen. It never gets the keyboard, and a test
/// clicks and types in it.
@MainActor final class OffScreenPanel {
    let window = OffScreenWindow()
    let panel: Panel

    init() {
        // No Dock icon, and macOS never makes this process the active app.
        NSApplication.shared.setActivationPolicy(.prohibited)
        // SwiftUI builds what VoiceOver reads only after a screen reader set this.
        NSApp.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true as NSNumber, with: "AXEnhancedUserInterface")
        let login = OpenAtLogin(item: NoLoginItem(), defaults: UserDefaults(suiteName: "OffScreenPanel")!)
        panel = Panel(gear: GearMenu(openAtLogin: login), window: window)
    }

    /// What VoiceOver reads on the panel, each with its place in the window.
    var elements: [(label: String, frame: CGRect)] {
        // SwiftUI's elements answer these calls without adopting NSAccessibilityProtocol.
        func walk(_ element: AnyObject) -> [(label: String, frame: CGRect)] {
            var found: [(label: String, frame: CGRect)] = []
            if let label = element.accessibilityLabel?(), let frame = element.accessibilityFrame?() {
                found.append((label, window.convertFromScreen(frame)))
            }
            return found + (element.accessibilityChildren?() ?? []).flatMap { walk($0 as AnyObject) }
        }
        return walk(window.contentView!)
    }

    func frame(of label: String) -> CGRect? { elements.first { $0.label.hasPrefix(label) }?.frame }

    /// Waits for the panel to get there, because it moves. False after 5 seconds.
    func reaches(_ state: () -> Bool) async throws -> Bool {
        for _ in 0..<250 {
            if state() { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return state()
    }

    func click(_ frame: CGRect) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(
                NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: frame.midX, y: frame.midY), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
    }

    /// Goes through the system's key bindings. `sendEvent` drops Escape while the window is not the key one.
    func pressEscape() {
        window.interpretKeyEvents([
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                isARepeat: false, keyCode: 53)!
        ])
    }
}

final class OffScreenWindow: PanelWindow {
    var clickElsewhere: (@MainActor () -> Void)?

    override func setFrame(_ frame: NSRect, display: Bool) {
        let left = NSScreen.screens.map(\.frame.minX).min() ?? 0
        super.setFrame(CGRect(origin: CGPoint(x: left - frame.width - 100, y: frame.minY), size: frame.size), display: display)
    }

    /// The keyboard stays with the app the user types in. A click would take it too.
    override var canBecomeKey: Bool { false }
    override func makeKeyAndOrderFront(_ sender: Any?) { orderFrontRegardless() }

    /// Nothing, where a window plays the alert sound for a key that nobody handles.
    override func noResponder(for eventSelector: Selector) {}

    /// The user's own clicks must not close it.
    override func watchClicksElsewhere(_ report: @escaping @MainActor () -> Void) -> Any? {
        clickElsewhere = report
        return nil
    }
}

private struct NoLoginItem: LoginItem {
    var status: LoginItemStatus { .off }
    func register() throws {}
    func unregister() throws {}
}
