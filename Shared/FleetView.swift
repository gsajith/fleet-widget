import FleetCore
import SwiftUI
import WidgetKit

/// Everything inside the widget: one machine, or a message when there is nothing to show of it.
/// The card reaches the widget's edges, so the widget must not add margins.
struct FleetView: View {
    let reading: Reading

    var body: some View {
        switch reading {
        case .machine(let machine): MachineCard(machine: machine)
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
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            picture.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 6) {
                Text(machine.name).font(.title3).fontWeight(.semibold).tracking(-0.25).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                if let agents = machine.agents {
                    HStack(spacing: 4) {
                        AgentIcon()
                        Text("\(agents)").font(.callout).fontWeight(.semibold).monospacedDigit()
                    }
                    .fixedSize()
                }
            }
            .foregroundStyle(figures)
            .frame(height: 18)
            .padding(.top, 10)
            Text(machine.seen() ?? machine.sizes ?? "").font(.caption).fontWeight(.medium).foregroundStyle(quiet)
                .frame(height: 12)
                .padding(.top, 2)
            HStack(spacing: 8) {
                if let ram = machine.ram { column("RAM", ram) }
                if let vram = machine.vram { column("VRAM", vram) }
            }
            .frame(height: 27)
            .padding(.top, 8)
        }
        .lineLimit(1)
        .padding(14)
        .overlay(alignment: .topLeading) { status.padding(14) }
        .background { CardGlass() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stamped(machine.sentence, previewStamp))
    }

    /// The clear and tinted appearances of macOS draw everything in one color, which would turn the
    /// drawing into a solid shape. They get the system symbol.
    @ViewBuilder private var picture: some View {
        if renderingMode == .fullColor {
            // Reaches a little into the space above and below.
            MachineDrawing(kind: machine.kind).padding(.vertical, -3)
                .grayscale(machine.online ? 0 : 1)
                .opacity(machine.online ? 1 : 0.5)
        } else {
            Image(systemName: machine.kind == .laptop ? "laptopcomputer" : "desktopcomputer")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(figures)
        }
    }

    /// A filled dot while online and a ring while offline. The shape has to tell them apart, because
    /// the clear and tinted appearances of macOS draw everything in one color.
    private var status: some View {
        ZStack {
            if machine.online {
                Circle().fill(.white.opacity(0.9))
                Circle().fill(Color(red: 0.36, green: 0.8, blue: 0.52)).padding(1.25)
            } else {
                Circle().strokeBorder(quiet, lineWidth: 1.25)
            }
        }
        .frame(width: 7, height: 7)
    }

    private func column(_ label: String, _ memory: Memory) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(label).font(.caption).fontWeight(.medium).foregroundStyle(quiet)
                Spacer(minLength: 0)
                Text("\(memory.percent)%").font(.callout).fontWeight(.semibold).monospacedDigit().foregroundStyle(figures)
                    .minimumScaleFactor(0.85)
            }
            .frame(height: 14)
            Sparkline(points: memory.history ?? [], color: figures)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Full white on dark glass, where `.primary` looks grey. The clear and tinted appearances color
    /// the text themselves.
    private var strong: Color {
        renderingMode != .fullColor ? .primary : scheme == .dark ? .white : .black.opacity(0.88)
    }

    /// An offline machine is grey, its last figures included.
    private var figures: Color { machine.online ? strong : quiet }

    private var quiet: Color { strong.opacity(scheme == .dark ? 0.74 : 0.7) }
}

/// The light on a card's glass: faint from the top, with a fine rim that is brightest along the top
/// and bottom edges.
private struct CardGlass: View {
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

/// A line through the points that ends in a dot. It fills its height, but a change of under 6
/// points of a hundred stays small. Fewer than two points draw a flat line.
private struct Sparkline: View {
    let points: [Double]
    let color: Color

    init(points: [Double], color: Color) {
        self.points = points.count > 1 ? points : [0, 0]
        self.color = color
    }

    var body: some View {
        GeometryReader { box in
            let places = places(in: box.size)
            Path { path in
                path.move(to: places[0])
                for (from, to) in zip(places, places.dropFirst()) {
                    path.addQuadCurve(to: CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), control: from)
                }
                path.addLine(to: places[places.count - 1])
            }
            .stroke(
                .linearGradient(colors: [color.opacity(0.35), color], startPoint: .leading, endPoint: .trailing),
                style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
            Circle().fill(color).frame(width: 4.5, height: 4.5).position(places[places.count - 1])
        }
        .frame(height: 11)
    }

    private func places(in size: CGSize) -> [CGPoint] {
        let low = points.min()!, span = max(points.max()! - low, 0.06)
        return points.indices.map { index in
            CGPoint(
                x: (size.width - 2.5) * Double(index) / Double(points.count - 1),
                y: 2 + (size.height - 4) * (1 - (points[index] - low) / span))
        }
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
