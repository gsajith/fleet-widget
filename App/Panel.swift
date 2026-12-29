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
    private let cards = NSHostingView(rootView: PanelContent(machines: [], enlarge: { _ in }))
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
        let layout = PanelLayout(machines: machines.count)
        cards.rootView = PanelContent(machines: machines) { [weak self] in
            self?.machine = $0.name
            self?.draw()
        }
        window.setFrame(layout.frame(near: place.point, in: place.screen).insetBy(dx: -PanelContent.shadowRoom, dy: -PanelContent.shadowRoom), display: true)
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
    let enlarge: (Machine) -> Void

    var body: some View {
        PanelCards(machines: machines, enlarge: enlarge) { Glass() }.padding(Self.shadowRoom)
    }
}

/// The widget's own cards: the first machine large, the others as squares. A click on a square makes
/// that machine the large one.
struct PanelCards<Backing: View>: View {
    let machines: [Machine]
    var enlarge: (Machine) -> Void = { _ in }
    @ViewBuilder let glass: () -> Backing

    var body: some View {
        HStack(alignment: .top, spacing: PanelLayout.gap) {
            if let first = machines.first {
                MachineCard(machine: first, size: .large)
                    .frame(width: PanelLayout.large.width, height: PanelLayout.large.height)
                    .background { glass() }
            }
            ForEach(Array(stride(from: 1, to: machines.count, by: 2)), id: \.self) { top in
                VStack(spacing: PanelLayout.gap) {
                    ForEach(machines[top..<min(top + 2, machines.count)], id: \.name) { machine in
                        Button { enlarge(machine) } label: {
                            MachineCard(machine: machine)
                                .frame(width: PanelLayout.square, height: PanelLayout.square)
                                .background { glass() }
                                .contentShape(.rect(cornerRadius: 28, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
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
