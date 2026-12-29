import FleetCore
import SwiftUI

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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Image(systemName: machine.kind == .laptop ? "laptopcomputer" : "desktopcomputer")
                    .font(.system(size: 26, weight: .light))
                    .frame(height: 28) // the symbols differ in height, the names must line up
                Spacer()
                Circle().fill(machine.online ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
                    .frame(width: 9, height: 9)
            }
            Spacer(minLength: 4)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(machine.name).font(.headline)
                Spacer(minLength: 4)
                if let agents = machine.agents {
                    Image(systemName: "terminal").font(.caption).foregroundStyle(.secondary)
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
        Capsule().fill(.quaternary)
            .overlay(alignment: .leading) {
                GeometryReader { Capsule().fill(.primary).frame(width: $0.size.width * fraction) }
            }
            .clipShape(.capsule)
            .frame(height: 4)
    }
}
