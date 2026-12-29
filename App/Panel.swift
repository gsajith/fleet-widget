import AppKit
import FleetCore
import SwiftUI

/// The one floating panel. It shows the collector's snapshots from memory and closes on Escape and
/// on a click anywhere else.
@MainActor final class Panel: NSObject, NSWindowDelegate {
    /// The latest snapshot. Setting it redraws an open panel.
    var snapshot: Snapshot? {
        didSet { draw() }
    }

    private let window = PanelWindow(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let cards = NSHostingView(rootView: PanelContent(machines: [], columns: 1))
    /// Where the click was. Nil while the panel is closed.
    private var place: (point: CGPoint, screen: CGRect)?
    private var machine: String?
    private var clicks: Any?

    override init() {
        super.init()
        window.delegate = self
        window.contentView = cards
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
    }

    /// Opens at the pointer, which is on the widget that was clicked. An open panel moves there.
    func open(machine: String?) {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? .main else { return }
        self.machine = machine
        place = (pointer, screen.visibleFrame)
        draw()
    }

    /// Before the first snapshot there is nothing to show, and the panel opens when that arrives.
    private func draw() {
        guard let place, let snapshot else { return }
        let machines = snapshot.machines(startingWith: machine)
        let layout = PanelLayout(cards: machines.count, in: place.screen)
        cards.rootView = PanelContent(machines: machines, columns: layout.columns)
        window.setFrame(layout.frame(near: place.point).insetBy(dx: -PanelContent.shadowRoom, dy: -PanelContent.shadowRoom), display: true)
        guard !window.isVisible else { return }
        window.animationBehavior = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .none : .utilityWindow
        window.makeKeyAndOrderFront(nil)
        // Reports clicks in other apps only, so a click on the panel keeps it open.
        clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.window.close() }
        }
    }

    func windowWillClose(_ notification: Notification) {
        place = nil
        clicks.map(NSEvent.removeMonitor)
        clicks = nil
        // A click on a widget makes this app the active one. This hands the keyboard back.
        if NSApp.isActive { NSApp.hide(nil) }
    }
}

/// A window without a title bar refuses the keyboard, and Escape needs it.
private final class PanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
}

private struct PanelContent: View {
    /// The glass casts a soft shadow, which the window's edge would cut off.
    static let shadowRoom: CGFloat = 24
    let machines: [Machine]
    let columns: Int

    var body: some View {
        PanelCards(machines: machines, columns: columns) { Glass() }.padding(Self.shadowRoom)
    }
}

/// The widget's own card in its large size, one for each machine.
struct PanelCards<Backing: View>: View {
    let machines: [Machine]
    let columns: Int
    @ViewBuilder let glass: () -> Backing

    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.fixed(PanelLayout.card.width), spacing: PanelLayout.gap), count: columns),
            alignment: .leading, spacing: PanelLayout.gap
        ) {
            ForEach(machines, id: \.name) { machine in
                MachineCard(machine: machine, size: .large)
                    .frame(width: PanelLayout.card.width, height: PanelLayout.card.height)
                    .background { glass() }
            }
        }
    }
}

private struct Glass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSGlassEffectView {
        let glass = NSGlassEffectView()
        glass.cornerRadius = 28
        return glass
    }

    func updateNSView(_ glass: NSGlassEffectView, context: Context) {}
}
