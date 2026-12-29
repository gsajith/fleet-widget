import FleetCore
import SwiftUI
import WidgetKit

/// Everything inside the widget: the machines side by side, or a message while there is no snapshot.
struct FleetView: View {
    let snapshot: Snapshot?

    var body: some View {
        if let snapshot {
            HStack(spacing: 24) {
                // A medium widget has room for two cards.
                ForEach(snapshot.machines.prefix(2), id: \.name) { MachineCard(machine: $0) }
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "laptopcomputer").font(.title2).foregroundStyle(.secondary)
                Text("No readings yet").font(.headline)
                Text("Open Fleet Widget to start.").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
        }
    }
}

/// One machine: symbol and online dot, name and running agents, then RAM and VRAM as columns. VRAM
/// is a second column and not a second row, so cards with and without it line up.
struct MachineCard: View {
    let machine: Machine
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Image(systemName: machine.kind == .laptop ? "laptopcomputer" : "desktopcomputer")
                    .font(.system(size: 26, weight: .light))
                    .frame(height: 28) // the symbols differ in height, the names must line up
                Spacer()
                status.frame(width: 9, height: 9)
            }
            Spacer(minLength: 4)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(machine.name).font(.headline)
                Spacer(minLength: 4)
                if let agents = machine.agents {
                    AgentIcon().foregroundStyle(.secondary)
                    Text("\(agents)").font(.callout).fontWeight(.semibold).monospacedDigit()
                }
            }
            .lineLimit(1)
            HStack(spacing: 12) {
                if let ram = machine.ram { column("RAM", ram) }
                if let vram = machine.vram { column("VRAM", vram) }
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(machine.sentence)
    }

    /// A filled dot while online and a ring while offline. The shape has to tell them apart, because
    /// the clear and tinted appearances of macOS draw everything in one color.
    @ViewBuilder private var status: some View {
        if machine.online {
            Circle().fill(.green)
        } else {
            Circle().strokeBorder(.secondary, lineWidth: 1.5)
        }
    }

    /// The quiet lines use the smallest text size of macOS, 10 pt.
    private func column(_ label: String, _ memory: Memory) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text("\(memory.percent)%").font(.title3).fontWeight(.semibold).monospacedDigit()
            Text("of \(memory.installedGB) GB").font(.caption).foregroundStyle(.secondary)
            bar(Double(memory.percent) / 100).padding(.top, 5)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func bar(_ fraction: Double) -> some View {
        // The track is stronger on glass, where the full-color one is hard to see.
        Capsule().fill(.primary.opacity(renderingMode == .fullColor ? 0.1 : 0.25))
            .overlay(alignment: .leading) {
                GeometryReader { Capsule().fill(.primary).frame(width: $0.size.width * fraction) }
            }
            .clipShape(.capsule)
            .frame(height: 4)
    }
}

/// A robot head: antenna, rounded face and two eyes. No system symbol that an app may use reads as an
/// agent at this size.
struct AgentIcon: View {
    var body: some View {
        Path { path in
            path.addRoundedRect(in: CGRect(x: 5.5, y: 0, width: 1, height: 2.5), cornerSize: CGSize(width: 0.5, height: 0.5))
            path.addRoundedRect(in: CGRect(x: 0, y: 2.5, width: 12, height: 8.5), cornerSize: CGSize(width: 2.8, height: 2.8))
            path.addRoundedRect(in: CGRect(x: 1, y: 3.5, width: 10, height: 6.5), cornerSize: CGSize(width: 1.8, height: 1.8))
            path.addRoundedRect(in: CGRect(x: 3.3, y: 5.4, width: 1.5, height: 2.6), cornerSize: CGSize(width: 0.75, height: 0.75))
            path.addRoundedRect(in: CGRect(x: 7.2, y: 5.4, width: 1.5, height: 2.6), cornerSize: CGSize(width: 0.75, height: 0.75))
        }
        // Even-odd filling leaves the face open and the eyes filled.
        .fill(style: FillStyle(eoFill: true))
        .frame(width: 12, height: 11)
        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
    }
}
