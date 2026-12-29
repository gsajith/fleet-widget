import FleetCore
import SwiftUI
import WidgetKit

/// Everything inside the widget: one machine, or a message when there is nothing to show of it.
/// The card reaches the widget's edges, so the widget must not add margins.
struct FleetView: View {
    let reading: Reading
    var age = Age.fresh

    var body: some View {
        switch reading {
        case .machine(let machine): MachineCard(machine: machine, age: age)
        case .removed(let name): message(name, "Removed from your machines.", stamp: previewStamp)
        case .problem(let text): message("Check config.json", text, stamp: previewStamp)
        case .none: message("No readings yet", "Open Fleet Widget to start.")
        }
    }

    /// No readings yet gets no stamp: the preview's check wants the made-up machines to have arrived.
    private func message(_ title: String, _ detail: String, stamp: String? = nil) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.headline).lineLimit(2)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { CardGlass() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stamped("\(title). \(detail)", stamp))
    }
}

/// The preview's check reads the stamp here, to tell this build's drawing from an older one.
private func stamped(_ label: String, _ stamp: String?) -> String {
    label + (stamp.map { ", preview \($0)" } ?? "")
}

/// One machine on its own piece of glass: picture, name and running agents, installed sizes, then RAM
/// and VRAM as columns. Every row has a fixed height and the picture takes the rest, so widgets
/// side by side line up whatever they hold.
struct MachineCard: View {
    let machine: Machine
    var size = CardSize.square
    var age = Age.fresh
    /// The panel draws the light itself, on glass that changes size.
    var lit = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            picture.frame(maxWidth: .infinity, maxHeight: .infinity).grey(away)
            HStack(spacing: 6) {
                Text(machine.name).font(size.name).fontWeight(.semibold).tracking(-0.25).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                if let agents = machine.agents {
                    HStack(spacing: 4) {
                        AgentIcon().scaleEffect(size.icon).frame(width: 13 * size.icon, height: 11.5 * size.icon)
                        Text("\(agents)").font(size.count).fontWeight(.semibold).monospacedDigit()
                    }
                    .fixedSize()
                }
            }
            .foregroundStyle(strong)
            .frame(height: size.nameHeight)
            .grey(away)
            .padding(.top, size.pictureGap)
            detail.font(size.label).fontWeight(.medium).foregroundStyle(quiet)
                .frame(height: size.labelHeight)
                .padding(.top, size.nameGap)
            HStack(spacing: size.columnGap) {
                if let ram = machine.ram { column("RAM", ram) }
                if let vram = machine.vram { column("VRAM", vram) }
            }
            .frame(height: size.figureHeight + size.lineGap + size.lineHeight)
            .grey(away)
            .padding(.top, size.figureGap)
        }
        .lineLimit(1)
        .padding(size.margin)
        .overlay(alignment: .topLeading) { status.padding(size.margin) }
        .overlay(alignment: .topTrailing) {
            if let running = machine.hermes {
                // Level with the dot in the other corner. On the large card the panel's gear has the corner itself.
                HermesIcon(running: running).scaleEffect(size.icon).frame(width: 15 * size.icon, height: size.dot)
                    .foregroundStyle(strong).grey(away).padding(size.margin).padding(.trailing, size.gear)
            }
        }
        .overlay(alignment: .topTrailing) {
            // Only the square: the panel's large card keeps this corner free. Below the wing where there is one.
            if size == .square, let previewSuffix {
                Text(previewSuffix).font(.caption2).foregroundStyle(quiet).padding(.horizontal, size.margin)
                    .padding(.top, machine.hermes == nil ? 8 : 26)
            }
        }
        .background { if lit { CardGlass() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stamped(machine.sentence(age), previewStamp))
    }

    /// The clear and tinted appearances of macOS draw everything in one color, which would turn the
    /// drawing into a solid shape. They get the system symbol.
    @ViewBuilder private var picture: some View {
        if renderingMode == .fullColor {
            MachineDrawing(kind: machine.kind).padding(.vertical, size.pictureInset)
        } else {
            Image(systemName: machine.kind == .laptop ? "laptopcomputer" : "desktopcomputer")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(strong)
        }
    }

    /// The quiet line under the name: the installed sizes, how old the numbers are, or when an offline
    /// machine was last seen.
    private var detail: Text {
        if let seen = machine.seen() { return Text(seen) }
        return switch age {
        case .fresh: Text(machine.sizes ?? "")
        // Counts on by itself.
        case .old(let since): Text("Updated \(Text(.currentDate, format: .reference(to: since, maxFieldCount: 1)))")
        case .lost(let since): Text("Last seen \(Age.time(since))")
        }
    }

    /// Offline, or lost because the app stopped.
    private var away: Bool { if case .lost = age { true } else { !machine.online } }

    /// A filled dot while online and a ring while offline. The shape has to tell them apart, because
    /// the clear and tinted appearances of macOS draw everything in one color.
    private var status: some View {
        ZStack {
            if !away {
                Circle().fill(.white.opacity(0.9))
                Circle().fill(Color(red: 0.36, green: 0.8, blue: 0.52)).padding(1.25)
            } else {
                Circle().strokeBorder(quiet, lineWidth: 1.25)
            }
        }
        .frame(width: size.dot, height: size.dot)
    }

    private func column(_ label: String, _ memory: Memory) -> some View {
        VStack(alignment: .leading, spacing: size.lineGap) {
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(label).font(size.label).fontWeight(.medium).foregroundStyle(quiet)
                Spacer(minLength: 0)
                Text("\(memory.percent)%").font(size.figure).fontWeight(.semibold).monospacedDigit().foregroundStyle(strong)
                    .minimumScaleFactor(0.85)
            }
            .frame(height: size.figureHeight)
            Sparkline(points: memory.history ?? [], color: strong, size: size)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Full white on dark glass, where `.primary` looks grey. The clear and tinted appearances color
    /// the text themselves.
    private var strong: Color {
        renderingMode != .fullColor ? .primary : scheme == .dark ? .white : .black.opacity(0.88)
    }

    private var quiet: Color { strong.opacity(scheme == .dark ? 0.74 : 0.7) }
}

/// The measures of a card: the widget's square, or the large card of the panel.
enum CardSize {
    case square, large

    private func pick<Value>(_ square: Value, _ large: Value) -> Value { self == .square ? square : large }

    var name: Font { pick(.title3, .system(size: 24)) }
    var count: Font { pick(.callout, .system(size: 22)) }
    var figure: Font { pick(.callout, .system(size: 15)) }
    var label: Font { pick(.caption, .system(size: 14)) }
    var icon: CGFloat { pick(1, 1.6) }
    var margin: CGFloat { pick(14, 20) }
    var dot: CGFloat { pick(7, 10) }
    /// The room beside the margin that the panel's gear and its click area take on the large card.
    var gear: CGFloat { pick(0, 26) }
    /// The square's picture reaches a little into the space above and below.
    var pictureInset: CGFloat { pick(-3, 18) }
    var pictureGap: CGFloat { pick(10, 14) }
    var nameHeight: CGFloat { pick(18, 28) }
    var nameGap: CGFloat { pick(2, 3) }
    var labelHeight: CGFloat { pick(12, 18) }
    var figureGap: CGFloat { pick(8, 16) }
    var figureHeight: CGFloat { pick(14, 18) }
    var lineGap: CGFloat { pick(2, 7) }
    var lineHeight: CGFloat { pick(11, 18) }
    var lineWidth: CGFloat { pick(1.1, 1.6) }
    var lineDot: CGFloat { pick(4.5, 6) }
    var columnGap: CGFloat { pick(8, 20) }
}

extension View {
    /// What a machine that is away still shows, without color and faded as one picture so that nothing shows through. The line
    /// that says when it was last seen keeps its color.
    @ViewBuilder fileprivate func grey(_ away: Bool) -> some View {
        if away { compositingGroup().saturation(0).opacity(0.5) } else { self }
    }
}

/// The light on a card's glass: faint from the top, with a fine rim that is brightest along the top
/// and bottom edges.
struct CardGlass: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var renderingMode
    /// The corner radius of the widget itself.
    private let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)

    var body: some View {
        // The clear and tinted appearances of macOS bring their own glass.
        if renderingMode == .fullColor {
            glass
        }
    }

    private var glass: some View {
        ZStack {
            shape.fill(light([(0, 0.2), (0.35, 0.1), (0.7, 0.05), (1, 0.08)]))
            shape.strokeBorder(.black.opacity(scheme == .dark ? 0.16 : 0.06), lineWidth: 0.5)
            // A wide faint line under the fine bright one makes the edge glow.
            shape.inset(by: 0.5).strokeBorder(light([(0, 0.22), (0.12, 0.08), (0.5, 0), (0.9, 0.05), (1, 0.16)]), lineWidth: 2)
            shape.inset(by: 0.5).strokeBorder(
                light([(0, 0.95), (0.1, 0.55), (0.3, 0.2), (0.7, 0.14), (0.92, 0.38), (1, 0.75)]), lineWidth: 0.5)
        }
    }

    /// White from top to bottom, as pairs of place and opacity.
    private func light(_ stops: [(Double, Double)]) -> LinearGradient {
        LinearGradient(
            stops: stops.map { .init(color: .white.opacity($0.1), location: $0.0) }, startPoint: .top, endPoint: .bottom)
    }
}

/// A line through the points that ends in a dot. Its width is an hour, so a shorter history starts
/// further right, and minutes without a sample leave a gap. It fills its height, but a change of under
/// 6 points of a hundred stays small. Without any points it is flat.
private struct Sparkline: View {
    let points: [Double?]
    let color: Color
    let size: CardSize

    init(points: [Double?], color: Color, size: CardSize) {
        self.points = points.isEmpty ? Array(repeating: 0, count: Memory.historyMinutes) : points
        self.color = color
        self.size = size
    }

    var body: some View {
        GeometryReader { box in
            let stretches = stretches(in: box.size)
            Path { path in
                for places in stretches {
                    path.move(to: places[0])
                    for (from, to) in zip(places, places.dropFirst()) {
                        path.addQuadCurve(to: CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), control: from)
                    }
                    path.addLine(to: places[places.count - 1])
                }
            }
            .stroke(
                .linearGradient(colors: [color.opacity(0.35), color], startPoint: .leading, endPoint: .trailing),
                style: StrokeStyle(lineWidth: size.lineWidth, lineCap: .round, lineJoin: .round))
            if let end = stretches.last?.last {
                Circle().fill(color).frame(width: size.lineDot, height: size.lineDot).position(end)
            }
        }
        .frame(height: size.lineHeight)
    }

    /// The places of the points, split where minutes are missing.
    private func stretches(in box: CGSize) -> [[CGPoint]] {
        let known = points.compactMap { $0 }
        let low = known.min() ?? 0, span = max((known.max() ?? 0) - low, 0.06)
        let missing = Memory.historyMinutes - points.count
        let places = points.enumerated().map { index, point in
            point.map {
                CGPoint(
                    x: (box.width - size.lineDot / 2 - 0.25) * Double(missing + index) / Double(Memory.historyMinutes - 1),
                    y: 2 + (box.height - 4) * (1 - ($0 - low) / span))
            }
        }
        return places.split(separator: nil).map { $0.compactMap { $0 } }
    }
}

/// A robot head: antenna, rounded face and two eyes. No system symbol that an app may use reads as an
/// agent at this size.
struct AgentIcon: View {
    var body: some View {
        Path { path in
            path.addRoundedRect(in: CGRect(x: 5.75, y: 0, width: 1.5, height: 3), cornerSize: CGSize(width: 0.75, height: 0.75))
            path.addRoundedRect(in: CGRect(x: 0, y: 2.5, width: 13, height: 9), cornerSize: CGSize(width: 3.2, height: 3.2))
            path.addRoundedRect(in: CGRect(x: 1.4, y: 3.9, width: 10.2, height: 6.2), cornerSize: CGSize(width: 1.9, height: 1.9))
            path.addRoundedRect(in: CGRect(x: 3.6, y: 5.6, width: 1.7, height: 2.8), cornerSize: CGSize(width: 0.85, height: 0.85))
            path.addRoundedRect(in: CGRect(x: 7.7, y: 5.6, width: 1.7, height: 2.8), cornerSize: CGSize(width: 0.85, height: 0.85))
        }
        // Even-odd filling leaves the face open and the eyes filled.
        .fill(style: FillStyle(eoFill: true))
        .frame(width: 13, height: 11.5)
    }
}
