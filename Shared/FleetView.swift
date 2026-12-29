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

/// One machine: symbol, online dot, name, RAM and running agents.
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
            Text(machine.name).font(.headline).lineLimit(1)
            Spacer(minLength: 4)
            VStack(spacing: 5) {
                if let ram = machine.ram {
                    row("RAM", total: "\(ram.installedGB) GB", "\(ram.percent)%")
                    bar(Double(ram.percent) / 100)
                }
                if let agents = machine.agents {
                    row("Agents", "\(agents)")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(machine.sentence)
    }

    /// The total is the quieter text beside the label, in the smallest size macOS uses (10 pt).
    private func row(_ label: String, total: String? = nil, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(label).foregroundStyle(.secondary)
            if let total {
                Text(total).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(value).fontWeight(.semibold).monospacedDigit()
        }
        .font(.callout)
    }

    private func bar(_ fraction: Double) -> some View {
        Capsule().fill(.quaternary)
            .overlay(alignment: .leading) {
                GeometryReader { Capsule().fill(.primary).frame(width: $0.size.width * fraction) }
            }
            .clipShape(.capsule)
            .frame(height: 5)
    }
}
