import AppKit
import FleetCore
import SwiftUI

/// How the panel grows from a widget's square, and shrinks back to it. A spring without a bounce.
private let growTime = 0.25
private let growCurve = Animation.smooth(duration: growTime)

/// The one floating panel. It shows the collector's snapshots from memory and closes on Escape and
/// on a click anywhere else.
@MainActor final class Panel {
    /// The latest snapshot. Setting it redraws an open panel.
    var snapshot: Snapshot? {
        didSet { draw() }
    }

    private let window: PanelWindow
    private let content = PanelContent()
    /// Where the click was. Nil while the panel is closed or closing.
    private var place: (point: CGPoint, screen: CGRect)?
    private var machine: String?
    private var clicks: Any?
    private let menu: PanelMenu

    /// Tests pass a window of their own, which stays off screen.
    init(menu: PanelMenu, window: PanelWindow = PanelWindow()) {
        self.menu = menu
        self.window = window
        window.contentView = NSHostingView(
            rootView: PanelView(content: content) { [weak self] in self?.enlarge($0) } perform: { [weak self] in self?.perform(action: $0) })
        window.onEscape = { [weak self] in self?.close() }
        window.contextMenu = menu.menu
        menu.onLeave = { [weak self] in self?.close() }
        // Never drawn: the name VoiceOver gives the panel.
        window.title = "Fleet Widget"
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.animationBehavior = .none
    }

    /// Opens at the pointer, which is on the widget that was clicked. An open panel starts again there.
    func open(machine: String?) {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? .main else { return }
        self.machine = machine
        place = (pointer, screen.visibleFrame)
        window.orderOut(nil)
        content.isOpen = false
        draw()
    }

    /// Before the first snapshot there is nothing to show, and the panel opens when that arrives.
    private func draw() {
        guard let place, let snapshot else { return }
        // The snapshot is an old one then, and the widget names the mistake. Closing hands the keyboard back.
        guard snapshot.problem == nil else { return close() }
        content.machines = snapshot.machines(startingWith: machine)
        content.layout = PanelLayout(machines: content.machines, room: place.screen.height)
        content.actions = menu.actions
        let panel = content.layout.frame(near: place.point, in: place.screen)
        let square = CGRect(origin: place.point, size: .zero).insetBy(dx: -PanelLayout.square / 2, dy: -PanelLayout.square / 2)
        // The window holds both ends of the movement, and room for the soft shadow of the glass.
        let frame = panel.union(square).insetBy(dx: -24, dy: -24)
        content.corner = CGPoint(x: panel.minX - frame.minX, y: frame.maxY - panel.maxY)
        content.start = CGPoint(x: square.minX - frame.minX, y: frame.maxY - square.maxY)
        window.setFrame(frame, display: true)
        guard !window.isVisible else { return }

        window.makeKeyAndOrderFront(nil)
        clicks = clicks ?? window.watchClicksElsewhere { [weak self] in self?.close() }
        // After the square was drawn once, or there is nothing to grow from.
        DispatchQueue.main.async { [self] in
            guard self.place != nil else { return }
            withAnimation(growCurve) { content.isOpen = true }
        }
    }

    private func enlarge(_ machine: Machine) {
        self.machine = machine.name
        withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : growCurve) { draw() }
    }

    private func perform(action: String) {
        menu.perform(action: action)
        draw()
    }

    private func close() {
        guard place != nil else { return }
        place = nil
        clicks.map(NSEvent.removeMonitor)
        clicks = nil
        withAnimation(growCurve) {
            content.isOpen = false
        } completion: { [self] in
            // A click on a widget may have opened it again.
            guard place == nil else { return }
            window.orderOut(nil)
            // A click on a widget makes this app the active one. This hands the keyboard back.
            if NSApp.isActive { NSApp.hide(nil) }
        }
    }
}

/// A window without a title bar refuses the keyboard, and Escape needs it.
class PanelWindow: NSPanel {
    convenience init() {
        self.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    }

    var onEscape = {}
    /// Opens on a right-click or Control-click anywhere on the panel. Its shortcuts work while the panel has
    /// the keyboard, because the app has no menu bar.
    var contextMenu: NSMenu?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        super.performKeyEquivalent(with: event) || contextMenu?.performKeyEquivalent(with: event) == true
    }
    /// Before SwiftUI gets the click: it keeps some of them from a view's own menu.
    override func sendEvent(_ event: NSEvent) {
        let opensMenu = event.type == .rightMouseDown || event.type == .leftMouseDown && event.modifierFlags.contains(.control)
        guard opensMenu, let contextMenu, let contentView else { return super.sendEvent(event) }
        open(contextMenu, at: event, in: contentView)
    }
    func open(_ menu: NSMenu, at click: NSEvent, in view: NSView) { NSMenu.popUpContextMenu(menu, with: click, for: view) }
    /// Reports clicks in other apps only, so a click on the panel keeps it open.
    func watchClicksElsewhere(_ report: @escaping @MainActor () -> Void) -> Any? {
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { _ in
            MainActor.assumeIsolated { report() }
        }
    }
}

/// What the panel draws. Points count from the window's top left corner.
@Observable @MainActor private final class PanelContent {
    var machines: [Machine] = []
    var layout = PanelLayout(machines: [])
    /// The menu's entries, as actions for VoiceOver.
    var actions: [String] = []
    var isOpen = false
    /// The panel's corner, and that of the square it grows from.
    var corner = CGPoint.zero
    var start = CGPoint.zero
}

private struct PanelView: View {
    let content: PanelContent
    let enlarge: (Machine) -> Void
    let perform: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // With Reduce Motion the cards stay in their places and only fade.
        let start = content.isOpen || reduceMotion ? nil : CGPoint(x: content.start.x - content.corner.x, y: content.start.y - content.corner.y)
        PanelCards(machines: content.machines, layout: content.layout, start: start, shown: content.isOpen ? 1 : 0, enlarge: enlarge, actions: content.actions, perform: perform) { Glass() }
            .offset(x: content.corner.x, y: content.corner.y)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The widget's own cards: the first machine large, the others as squares. A click on a square makes
/// that machine the large one.
struct PanelCards<Backing: View>: View {
    let machines: [Machine]
    let layout: PanelLayout
    /// While set, every card is a square in this place.
    var start: CGPoint?
    var shown = 1.0
    var enlarge: (Machine) -> Void = { _ in }
    /// What VoiceOver offers on every card.
    var actions: [String] = []
    var perform: (String) -> Void = { _ in }
    var scrolls = true
    @ViewBuilder let glass: () -> Backing

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(zip(machines, layout.cards).enumerated()), id: \.element.0.name) { index, card in
                let (machine, place) = card
                GrowingCard(
                    machine: machine,
                    frame: start.map { CGRect(origin: $0, size: CGSize(width: PanelLayout.square, height: PanelLayout.square)) } ?? place,
                    // The first card is there at once and the others come out from behind it.
                    shown: index == 0 ? shown * 3 : shown,
                    listHeight: layout.listHeight(of: machine),
                    scrolls: scrolls,
                    glass: glass)
                    // Not on the whole panel: that stretches the squares' buttons over it for VoiceOver.
                    .accessibilityActions {
                        ForEach(actions, id: \.self) { action in Button(action) { perform(action) } }
                    }
                    .overlay {
                        if index > 0 {
                            Button { enlarge(machine) } label: { Color.clear.contentShape(.rect) }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Show \(machine.name) large")
                                .frame(width: place.width, height: place.height)
                                .position(x: place.midX, y: place.midY)
                        }
                    }
                    .zIndex(index == 0 ? 1 : 0)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
    }
}

/// A card at any size between the square and the large one. The glass really changes size, and the two
/// drawings of the card fade into each other.
private struct GrowingCard<Backing: View>: View, @MainActor Animatable {
    let machine: Machine
    var frame: CGRect
    var shown: Double
    let listHeight: CGFloat
    let scrolls: Bool
    @ViewBuilder let glass: () -> Backing

    var animatableData: AnimatablePair<CGRect.AnimatableData, Double> {
        get { AnimatablePair(frame.animatableData, shown) }
        set {
            frame.animatableData = newValue.first
            shown = newValue.second
        }
    }

    var body: some View {
        // The drawings change over early, while the card is small, so that they hardly show together.
        let growth = 3 * (frame.width - PanelLayout.square) / (PanelLayout.large.width - PanelLayout.square)
        ZStack(alignment: .topLeading) {
            if growth < 1 {
                MachineCard(machine: machine, lit: false)
                    .frame(width: PanelLayout.square, height: PanelLayout.square)
                    .scaleEffect(frame.width / PanelLayout.square, anchor: .topLeading)
                    .opacity(max(1 - growth, 0))
            }
            if growth > 0 {
                VStack(spacing: 0) {
                    MachineCard(machine: machine, size: .large, lit: false)
                        .frame(width: PanelLayout.large.width, height: PanelLayout.large.height)
                    MachineDetails(machine: machine, listHeight: listHeight, scrolls: scrolls)
                }
                    .scaleEffect(frame.width / PanelLayout.large.width, anchor: .topLeading)
                    .opacity(min(growth, 1))
            }
        }
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .clipShape(.rect(cornerRadius: 28, style: .continuous))
        .background { CardGlass() }
        .background { glass() }
        .opacity(min(shown, 1))
        .position(x: frame.midX, y: frame.midY)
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
